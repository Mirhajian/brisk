use std::collections::HashSet;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::latest_events::LatestEventValue;
use matrix_sdk::media::{MediaFormat, MediaRequestParameters};
use matrix_sdk::notification_settings::RoomNotificationMode;
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::AnySyncMessageLikeEvent;
use matrix_sdk::ruma::events::InitialStateEvent;
use matrix_sdk::ruma::events::StateEventType;
use matrix_sdk::ruma::events::fully_read::FullyReadEventContent;
use matrix_sdk::ruma::events::receipt::{ReceiptThread, ReceiptType};
use matrix_sdk::ruma::events::room::MediaSource;
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::{MessageType, Relation};
use matrix_sdk::ruma::events::room::power_levels::RoomPowerLevels;
use matrix_sdk::ruma::events::tag::{TagInfo, TagName, Tags};
use matrix_sdk::ruma::{OwnedRoomOrAliasId, OwnedServerName, OwnedUserId, RoomId, UInt, UserId};
use matrix_sdk::{Room, RoomMemberships};

use crate::admin::is_admin_room;
use crate::engine;

use super::matrix_api::{RoomMemberDto, RoomSummaryDto, normalize_user_id};

fn format_preview_from_msgtype(msgtype: &MessageType) -> String {
    match msgtype {
        MessageType::Text(t) => t.body.replace('\n', " ").trim().to_string(),
        MessageType::Notice(n) => n.body.replace('\n', " ").trim().to_string(),
        MessageType::Emote(e) => e.body.replace('\n', " ").trim().to_string(),
        MessageType::Image(i) => {
            if i.body.trim().is_empty() || i.body == i.filename() {
                "📷 Photo".to_string()
            } else {
                format!("📷 {}", i.body.replace('\n', " ").trim())
            }
        }
        MessageType::Video(_) => "🎬 Video".to_string(),
        MessageType::Audio(_) => "🎤 Voice message".to_string(),
        MessageType::File(f) => format!("📎 {}", f.filename()),
        MessageType::Location(l) => {
            let label = l.body.replace('\n', " ").trim().to_string();
            if label.is_empty() {
                "📍 Location".to_string()
            } else {
                format!("📍 {label}")
            }
        }
        _ => msgtype.body().replace('\n', " ").trim().to_string(),
    }
}

struct PreviewCandidate {
    event_id: String,
    relates_to_event_id: Option<String>,
    is_replacement: bool,
    preview: String,
    timestamp_ms: i64,
    sender_id: String,
    is_encrypted_fallback: bool,
}

fn map_encryption_state(state: Result<matrix_sdk::EncryptionState, matrix_sdk::Error>) -> (&'static str, bool) {
    match state {
        Ok(matrix_sdk::EncryptionState::Encrypted) => ("encrypted", true),
        Ok(matrix_sdk::EncryptionState::NotEncrypted) => ("not_encrypted", false),
        Ok(matrix_sdk::EncryptionState::Unknown) | Err(_) => ("unknown", false),
    }
}

fn resolve_preview_from_candidates(
    candidates: &[PreviewCandidate],
    is_direct: bool,
    my_user_id: &str,
    mut latest_ts: Option<i64>,
) -> (String, Option<i64>) {
    // Collect the newest replacement per (target_event_id, sender_id) so we
    // honor same-sender edits (BUG-050) while strictly rejecting cross-sender
    // edit spoofing (BUG-014). Candidates are ordered newest-first.
    let mut verified_edits: std::collections::HashMap<(&str, &str), &str> =
        std::collections::HashMap::new();
    for candidate in candidates {
        if candidate.is_replacement {
            if let Some(target_id) = candidate.relates_to_event_id.as_deref() {
                if !candidate.preview.is_empty() {
                    verified_edits
                        .entry((target_id, candidate.sender_id.as_str()))
                        .or_insert(candidate.preview.as_str());
                }
            }
        }
    }

    let mut saw_encrypted = false;
    for candidate in candidates {
        if candidate.is_encrypted_fallback {
            latest_ts = Some(
                latest_ts.map_or(candidate.timestamp_ms, |old| old.max(candidate.timestamp_ms)),
            );
            saw_encrypted = true;
            continue;
        }
        // Never let m.replace events become or overwrite the chat-list preview
        // unless matched by (target_event_id, original_sender_id) below.
        if candidate.is_replacement {
            continue;
        }
        let body = verified_edits
            .get(&(candidate.event_id.as_str(), candidate.sender_id.as_str()))
            .copied()
            .unwrap_or(candidate.preview.as_str());
        if body.is_empty() {
            continue;
        }
        latest_ts =
            Some(latest_ts.map_or(candidate.timestamp_ms, |old| old.max(candidate.timestamp_ms)));
        let formatted = if !is_direct {
            if candidate.sender_id == my_user_id {
                format!("You: {body}")
            } else {
                let short = candidate
                    .sender_id
                    .split(':')
                    .next()
                    .unwrap_or(&candidate.sender_id)
                    .trim_start_matches('@');
                format!("{short}: {body}")
            }
        } else {
            body.to_string()
        };
        return (formatted, latest_ts);
    }

    if saw_encrypted {
        return ("Encrypted message".to_string(), latest_ts);
    }

    (String::new(), latest_ts)
}

fn resolve_direct_peer_user_id(
    is_direct: bool,
    my_user_id: &str,
    member_ids: &[String],
    direct_target_ids: &[String],
) -> Option<String> {
    if !is_direct {
        return None;
    }
    member_ids
        .iter()
        .find(|id| !id.is_empty() && id.as_str() != my_user_id)
        .or_else(|| {
            direct_target_ids
                .iter()
                .find(|id| id.starts_with('@') && id.as_str() != my_user_id)
        })
        .cloned()
}

fn preview_candidate_from_raw(
    raw: &matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent>,
) -> Option<PreviewCandidate> {
    let deserialized = raw.deserialize().ok()?;
    let matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(ml) = deserialized else {
        return None;
    };
    match ml {
        AnySyncMessageLikeEvent::RoomMessage(msg) => {
            let orig = msg.as_original()?;
            let (is_replacement, relates_to_event_id, preview) = match &orig.content.relates_to {
                Some(Relation::Replacement(rep)) => {
                    let replacement_text =
                        format_preview_from_msgtype(&rep.new_content.msgtype);
                    (true, Some(rep.event_id.to_string()), replacement_text)
                }
                _ => (false, None, format_preview_from_msgtype(&orig.content.msgtype)),
            };
            Some(PreviewCandidate {
                event_id: orig.event_id.to_string(),
                relates_to_event_id,
                is_replacement,
                preview,
                timestamp_ms: orig.origin_server_ts.0.into(),
                sender_id: orig.sender.to_string(),
                is_encrypted_fallback: false,
            })
        }
        AnySyncMessageLikeEvent::Sticker(sticker) => {
            let orig = sticker.as_original()?;
            let label = orig.content.body.replace('\n', " ").trim().to_string();
            let preview = if label.is_empty() {
                "Sticker".to_string()
            } else {
                label
            };
            Some(PreviewCandidate {
                event_id: orig.event_id.to_string(),
                relates_to_event_id: None,
                is_replacement: false,
                preview,
                timestamp_ms: orig.origin_server_ts.0.into(),
                sender_id: orig.sender.to_string(),
                is_encrypted_fallback: false,
            })
        }
        AnySyncMessageLikeEvent::RoomEncrypted(enc) => {
            let orig = enc.as_original()?;
            Some(PreviewCandidate {
                event_id: orig.event_id.to_string(),
                relates_to_event_id: None,
                is_replacement: false,
                preview: String::new(),
                timestamp_ms: orig.origin_server_ts.0.into(),
                sender_id: orig.sender.to_string(),
                is_encrypted_fallback: true,
            })
        }
        _ => None,
    }
}

async fn resolve_last_preview(
    room: &Room,
    is_direct: bool,
    is_invite: bool,
    my_user_id: &str,
) -> (String, Option<i64>) {
    if is_invite {
        return (
            if is_direct {
                "Wants to chat with you".to_string()
            } else {
                "Group invitation pending".to_string()
            },
            room.latest_event().timestamp().map(|t| t.0.into()),
        );
    }

    let latest_ev = room.latest_event();
    let latest_ts: Option<i64> = latest_ev.timestamp().map(|t| t.0.into());

    // Fast path: skip room.messages(limit=8) only when latest_event() already
    // yields a decrypted non-replacement RoomMessage, still routing through
    // resolve_preview_from_candidates (BUG-014).
    if let LatestEventValue::Remote(ev) = latest_ev {
        if let Some(candidate) = preview_candidate_from_raw(ev.raw()) {
            if !candidate.is_encrypted_fallback
                && !candidate.is_replacement
                && !candidate.preview.is_empty()
            {
                return resolve_preview_from_candidates(
                    &[candidate],
                    is_direct,
                    my_user_id,
                    latest_ts,
                );
            }
        }
    }

    // Fallback (BUG-050): paginate backward up to 3 slices (24 events each,
    // max 72 events) so rooms whose last 8+ events are edits/state/reactions
    // still resolve a verified preview safely via BUG-014 same-sender check.
    let mut from_token: Option<String> = None;
    let mut candidates = Vec::new();
    for _page in 0..3 {
        let mut opts = MessagesOptions::backward();
        opts.limit = UInt::from(24u32);
        opts.from = from_token.clone();
        let Ok(resp) = room.messages(opts).await else {
            break;
        };
        if resp.chunk.is_empty() {
            break;
        }
        for ev in resp.chunk {
            if let Some(candidate) = preview_candidate_from_raw(ev.raw()) {
                candidates.push(candidate);
            }
        }
        let (preview, ts) =
            resolve_preview_from_candidates(&candidates, is_direct, my_user_id, latest_ts);
        if !preview.is_empty() {
            return (preview, ts);
        }
        let Some(next) = resp.end else {
            break;
        };
        if from_token.as_deref() == Some(next.as_str()) {
            break;
        }
        from_token = Some(next);
    }

    (String::new(), latest_ts)
}

pub(crate) fn extract_pin_from_tags(tags: Option<&Tags>) -> (bool, Option<f64>) {
    let Some(map) = tags else {
        return (false, None);
    };
    match map.get(&TagName::Favorite) {
        Some(info) => (true, info.order),
        None => (false, None),
    }
}

pub(crate) fn extract_archived_from_tags(tags: Option<&Tags>) -> bool {
    tags.is_some_and(|map| map.contains_key(&TagName::LowPriority))
}

pub(crate) fn can_user_pin_messages(
    is_invite: bool,
    power_levels: &RoomPowerLevels,
    user_id: &UserId,
) -> bool {
    !is_invite && power_levels.user_can_send_state(user_id, StateEventType::RoomPinnedEvents)
}

pub(crate) fn can_user_redact_others(
    is_invite: bool,
    power_levels: &RoomPowerLevels,
    user_id: &UserId,
) -> bool {
    !is_invite && power_levels.user_can_redact_event_of_other(user_id)
}

pub(crate) fn select_own_last_read_event_id(
    receipt_candidates: &[(String, Option<i64>)],
    fully_read_event_id: Option<&str>,
) -> Option<String> {
    let best_receipt = receipt_candidates
        .iter()
        .filter(|(id, _)| !id.trim().is_empty())
        .max_by(|a, b| match (a.1, b.1) {
            (Some(at), Some(bt)) => at.cmp(&bt),
            (Some(_), None) => std::cmp::Ordering::Greater,
            (None, Some(_)) => std::cmp::Ordering::Less,
            (None, None) => std::cmp::Ordering::Equal,
        })
        .map(|(id, _)| id.clone());
    if best_receipt.is_some() {
        return best_receipt;
    }
    fully_read_event_id
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
}

async fn resolve_own_last_read_event_id(room: &Room, my_user_id: &str) -> Option<String> {
    let uid = my_user_id.parse::<OwnedUserId>().ok()?;
    let mut candidates: Vec<(String, Option<i64>)> = Vec::new();
    for receipt_type in [ReceiptType::Read, ReceiptType::ReadPrivate] {
        for thread in [ReceiptThread::Unthreaded, ReceiptThread::Main] {
            if let Ok(Some((ev_id, receipt))) =
                room.load_user_receipt(receipt_type.clone(), &thread, &uid).await
            {
                let ts_ms = receipt.ts.map(|t| i64::from(t.0));
                candidates.push((ev_id.to_string(), ts_ms));
            }
        }
    }
    let fully_read = room
        .account_data_static::<FullyReadEventContent>()
        .await
        .ok()
        .flatten()
        .and_then(|raw| raw.deserialize().ok())
        .map(|ev| ev.content.event_id.to_string());
    select_own_last_read_event_id(&candidates, fully_read.as_deref())
}

async fn summarize_room(
    room: &Room,
    server_name: &str,
    my_user_id: &str,
    is_invite: bool,
) -> RoomSummaryDto {
    let display_name = room
        .display_name()
        .await
        .map(|d| d.to_string())
        .unwrap_or_else(|_| room.room_id().to_string());

    let canonical_alias = room.canonical_alias().map(|a| a.to_string());
    let topic = room.topic();
    let is_direct = room.is_direct().await.unwrap_or(false);
    let (encryption_state, is_encrypted) =
        map_encryption_state(room.latest_encryption_state().await);
    let room_id_str = room.room_id().to_string();
    let raw_unread_count = room.unread_notification_counts().notification_count;
    let unread_count = if is_invite {
        1
    } else {
        engine::effective_unread_count(my_user_id, &room_id_str, raw_unread_count)
    };
    let member_count = room.joined_members_count();

    let mut avatar_url = room.avatar_url().map(|u| u.to_string());
    let member_ids: Vec<String> = if !is_invite && member_count <= 20 {
        match room.members(RoomMemberships::JOIN).await {
            Ok(list) => {
                if is_direct && avatar_url.is_none() {
                    for m in &list {
                        if m.user_id().as_str() != my_user_id {
                            avatar_url = m.avatar_url().map(|u| u.to_string());
                            break;
                        }
                    }
                }
                list.into_iter().map(|m| m.user_id().to_string()).collect()
            }
            Err(_) => Vec::new(),
        }
    } else {
        Vec::new()
    };

    let admin_flag = is_admin_room(
        &display_name,
        canonical_alias.as_deref(),
        server_name,
        &member_ids,
    );

    let direct_targets: Vec<String> = if is_direct {
        room.direct_targets()
            .into_iter()
            .map(|t| t.as_str().to_string())
            .collect()
    } else {
        Vec::new()
    };
    let direct_peer_user_id =
        resolve_direct_peer_user_id(is_direct, my_user_id, &member_ids, &direct_targets);

    let (last_message, last_timestamp_ms) =
        resolve_last_preview(room, is_direct, is_invite, my_user_id).await;
    let pinned_event_ids: Vec<String> = room
        .pinned_event_ids()
        .unwrap_or_default()
        .into_iter()
        .map(|e| e.to_string())
        .collect();

    let tags = room.tags().await.ok().flatten();
    let (is_pinned, pin_order) = extract_pin_from_tags(tags.as_ref());
    let is_archived = !is_invite && extract_archived_from_tags(tags.as_ref());
    let is_marked_unread = !is_invite && room.is_marked_unread();

    let (can_pin_messages, can_redact_others) = if is_invite {
        (false, false)
    } else if let Ok(uid) = my_user_id.parse::<OwnedUserId>() {
        let power_levels = room.power_levels_or_default().await;
        (
            can_user_pin_messages(false, &power_levels, &uid),
            can_user_redact_others(false, &power_levels, &uid),
        )
    } else {
        (false, false)
    };

    let own_last_read_event_id = if is_invite {
        None
    } else {
        resolve_own_last_read_event_id(room, my_user_id).await
    };

    RoomSummaryDto {
        id: room_id_str,
        display_name,
        last_message,
        unread_count: if is_invite { 1 } else { unread_count },
        is_direct,
        is_encrypted,
        encryption_state: encryption_state.to_string(),
        is_admin_room: admin_flag,
        is_pinned,
        pin_order,
        is_invite,
        member_count,
        last_timestamp_ms,
        canonical_alias,
        topic,
        pinned_event_ids,
        avatar_url,
        direct_peer_user_id,
        can_pin_messages,
        can_redact_others,
        own_last_read_event_id,
        is_marked_unread,
        is_archived,
    }
}

pub(crate) async fn set_room_pinned(
    room_id: String,
    pinned: bool,
    order: Option<f64>,
) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    if pinned {
        let mut info = TagInfo::new();
        info.order = order.map(|o| o.clamp(0.0, 1.0));
        room.set_tag(TagName::Favorite, info)
            .await
            .context("failed to set m.favourite tag")?;
    } else {
        room.remove_tag(TagName::Favorite)
            .await
            .context("failed to remove m.favourite tag")?;
    }
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn set_room_marked_unread(room_id: String, unread: bool) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    room.set_unread_flag(unread)
        .await
        .context("failed to update m.marked_unread flag")?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn set_room_archived(room_id: String, archived: bool) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    if archived {
        room.set_tag(TagName::LowPriority, TagInfo::new())
            .await
            .context("failed to set m.lowpriority tag")?;
    } else {
        room.remove_tag(TagName::LowPriority)
            .await
            .context("failed to remove m.lowpriority tag")?;
    }
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn load_rooms() -> Result<Vec<RoomSummaryDto>> {
    let (client, server_name, active_uid, epoch) = engine::current_client_with_account()?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let invited = client.invited_rooms();
    let joined = client.joined_rooms();

    let mut room_map: std::collections::HashMap<String, (Room, bool)> =
        std::collections::HashMap::with_capacity(invited.len() + joined.len());
    let mut present_ids: HashSet<String> = HashSet::with_capacity(invited.len() + joined.len());
    for room in invited {
        let id = room.room_id().to_string();
        present_ids.insert(id.clone());
        room_map.insert(id, (room, true));
    }
    for room in joined {
        let id = room.room_id().to_string();
        present_ids.insert(id.clone());
        room_map.insert(id, (room, false));
    }

    let Some(to_refresh) = engine::plan_room_cache_refresh(&active_uid, epoch, &present_ids) else {
        return Ok(Vec::new());
    };

    let mut updated = Vec::with_capacity(to_refresh.len());
    for id in to_refresh {
        if let Some((room, is_invite)) = room_map.get(&id) {
            updated.push(summarize_room(room, &server_name, &my_user_id, *is_invite).await);
        }
    }

    Ok(engine::commit_room_cache_refresh(&active_uid, epoch, &present_ids, updated)
        .unwrap_or_default())
}

pub(crate) async fn create_dm(user_id: String) -> Result<String> {
    let (client, server_name) = engine::current_client()?;
    let target = normalize_user_id(&user_id, &server_name)?;
    if let Some(existing) = client.get_dm_room(&target) {
        let id = existing.room_id().to_string();
        engine::mark_room_dirty(&id);
        return Ok(id);
    }
    let room = client
        .create_dm(&target)
        .await
        .context("failed to create DM")?;
    let id = room.room_id().to_string();
    engine::mark_room_dirty(&id);
    Ok(id)
}

pub(crate) async fn create_group(
    name: String,
    topic: Option<String>,
    encrypted: bool,
    invite_users: Vec<String>,
) -> Result<String> {
    let (client, server_name) = engine::current_client()?;
    let trimmed_name = name.trim();
    if trimmed_name.is_empty() {
        return Err(anyhow!("Group name cannot be empty"));
    }

    let mut req = CreateRoomRequest::new();
    req.name = Some(trimmed_name.to_string());
    req.topic = topic.map(|t| t.trim().to_string()).filter(|t| !t.is_empty());
    req.preset = Some(RoomPreset::PrivateChat);

    let mut invites = Vec::new();
    for raw in invite_users {
        if !raw.trim().is_empty() {
            invites.push(normalize_user_id(&raw, &server_name)?);
        }
    }
    req.invite = invites;

    if encrypted {
        req.initial_state = vec![
            InitialStateEvent::with_empty_state_key(
                RoomEncryptionEventContent::with_recommended_defaults(),
            )
            .to_raw_any(),
        ];
    }

    let room = client
        .create_room(req)
        .await
        .context("failed to create group")?;
    let id = room.room_id().to_string();
    engine::mark_room_dirty(&id);
    Ok(id)
}

pub(crate) async fn join_room(room_id_or_alias: String) -> Result<String> {
    let (client, server_name) = engine::current_client()?;
    let raw = room_id_or_alias.trim();
    if raw.is_empty() {
        return Err(anyhow!("Room ID or alias cannot be empty"));
    }
    let parsed: OwnedRoomOrAliasId = raw
        .parse()
        .context("Invalid room ID or alias (expected #name:server or !id:server)")?;
    let mut servers: Vec<OwnedServerName> = Vec::new();
    if let Ok(via) = server_name.parse::<OwnedServerName>() {
        servers.push(via);
    }
    let room = client
        .join_room_by_id_or_alias(&parsed, &servers)
        .await
        .context("failed to join room")?;
    let id = room.room_id().to_string();
    engine::mark_room_dirty(&id);
    Ok(id)
}

pub(crate) async fn accept_invite(room_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("invite not found: {room_id}"))?;
    room.join().await.context("failed to accept invite")?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn decline_invite(room_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("invite not found: {room_id}"))?;
    room.leave().await.context("failed to decline invite")?;
    engine::remove_cached_room(&room_id);
    Ok(())
}

pub(crate) async fn load_room_members(room_id: String) -> Result<Vec<RoomMemberDto>> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let members = room
        .members(RoomMemberships::JOIN)
        .await
        .context("failed to load room members")?;

    let mut out: Vec<RoomMemberDto> = members
        .into_iter()
        .map(|m| {
            let pl = m.power_level();
            let role = match pl {
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Infinite => "Creator",
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Int(i) => {
                    let v: i64 = i.into();
                    if v >= 100 {
                        "Admin"
                    } else if v >= 50 {
                        "Mod"
                    } else {
                        "Member"
                    }
                }
                _ => "Member",
            };
            let pl_num: i64 = match pl {
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Infinite => 1000,
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Int(i) => i.into(),
                _ => 0,
            };
            let user_id = m.user_id().to_string();
            let display_name = m
                .display_name()
                .map(|s| s.to_string())
                .unwrap_or_else(|| user_id.clone());
            let avatar_url = m.avatar_url().map(|u| u.to_string());
            RoomMemberDto {
                user_id,
                display_name,
                power_level: pl_num,
                role: role.to_string(),
                avatar_url,
            }
        })
        .collect();

    out.sort_by(|a, b| b.power_level.cmp(&a.power_level).then(a.display_name.cmp(&b.display_name)));
    Ok(out)
}


pub(crate) async fn download_avatar_bytes(mxc_url: String, room_id: Option<String>) -> Result<Vec<u8>> {
    let (client, _) = engine::current_client()?;
    let mxc_uri: matrix_sdk::ruma::OwnedMxcUri = mxc_url.clone().into();
    let source = MediaSource::Plain(mxc_uri);
    let bytes = client
        .media()
        .get_media_content(
            &MediaRequestParameters {
                source,
                format: MediaFormat::File,
            },
            true,
        )
        .await
        .context("failed to download avatar")?;
    if let Ok(store_path) = engine::current_store_path() {
        crate::cache::record_media_entry(
            &store_path,
            &mxc_url,
            if mxc_url.starts_with("mxc://") {
                Some(mxc_url.clone())
            } else {
                None
            },
            room_id.as_deref(),
            Some("avatar"),
            bytes.len() as u64,
        );
    }
    Ok(bytes)
}

pub(crate) fn parse_room_notification_mode(mode: &str) -> Result<RoomNotificationMode> {
    match mode.trim().to_ascii_lowercase().as_str() {
        "all" | "all_messages" => Ok(RoomNotificationMode::AllMessages),
        "mentions_only" | "mentions" | "mentions_and_keywords" => {
            Ok(RoomNotificationMode::MentionsAndKeywordsOnly)
        }
        "muted" | "mute" => Ok(RoomNotificationMode::Mute),
        other => Err(anyhow!("Unsupported notification mode: '{other}'")),
    }
}

pub(crate) async fn set_room_notification_mode(room_id: String, mode: String) -> Result<()> {
    let rid: matrix_sdk::ruma::OwnedRoomId = room_id
        .trim()
        .parse()
        .context("invalid room_id")?;
    let parsed_mode = parse_room_notification_mode(&mode)?;
    let (client, _) = engine::current_client()?;
    client
        .notification_settings()
        .await
        .set_room_notification_mode(&rid, parsed_mode)
        .await
        .context("failed to update room notification mode")?;
    engine::mark_room_dirty(rid.as_str());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bug014_chat_list_preview_skips_spoofed_replacement() {
        let candidates = vec![
            PreviewCandidate {
                event_id: "$edit1".to_string(),
                relates_to_event_id: Some("$orig1".to_string()),
                is_replacement: true,
                preview: "mallory poisoned preview".to_string(),
                timestamp_ms: 3000,
                sender_id: "@mallory:example.com".to_string(),
                is_encrypted_fallback: false,
            },
            PreviewCandidate {
                event_id: "$orig1".to_string(),
                relates_to_event_id: None,
                is_replacement: false,
                preview: "Meeting at 5pm".to_string(),
                timestamp_ms: 2000,
                sender_id: "@alice:example.com".to_string(),
                is_encrypted_fallback: false,
            },
        ];

        let (preview_group, ts_group) =
            resolve_preview_from_candidates(&candidates, false, "@me:example.com", None);
        assert_eq!(preview_group, "alice: Meeting at 5pm");
        assert_eq!(ts_group, Some(2000));

        let (preview_dm, ts_dm) =
            resolve_preview_from_candidates(&candidates, true, "@me:example.com", None);
        assert_eq!(preview_dm, "Meeting at 5pm");
        assert_eq!(ts_dm, Some(2000));
    }

    #[test]
    fn bug014_chat_list_preview_fails_closed_when_all_candidates_are_replacements() {
        let candidates: Vec<PreviewCandidate> = (0..8)
            .map(|i| PreviewCandidate {
                event_id: format!("$edit{i}"),
                relates_to_event_id: Some("$missing".to_string()),
                is_replacement: true,
                preview: format!("spoofed #{i}"),
                timestamp_ms: 2000 + i,
                sender_id: "@mallory:example.com".to_string(),
                is_encrypted_fallback: false,
            })
            .collect();

        let (preview, ts) =
            resolve_preview_from_candidates(&candidates, false, "@me:example.com", Some(1500));
        assert_eq!(preview, "");
        assert_eq!(ts, Some(1500));
    }

    #[test]
    fn bug014_chat_list_preview_encrypted_room_ignores_spoofed_replacement() {
        let candidates = vec![
            PreviewCandidate {
                event_id: "$edit1".to_string(),
                relates_to_event_id: Some("$enc1".to_string()),
                is_replacement: true,
                preview: "spoofed encrypted edit".to_string(),
                timestamp_ms: 4000,
                sender_id: "@mallory:example.com".to_string(),
                is_encrypted_fallback: false,
            },
            PreviewCandidate {
                event_id: "$enc1".to_string(),
                relates_to_event_id: None,
                is_replacement: false,
                preview: String::new(),
                timestamp_ms: 3500,
                sender_id: "@alice:example.com".to_string(),
                is_encrypted_fallback: true,
            },
        ];

        let (preview, ts) =
            resolve_preview_from_candidates(&candidates, true, "@me:example.com", None);
        assert_eq!(preview, "Encrypted message");
        assert_eq!(ts, Some(3500));
    }

    #[test]
    fn bug050_preview_survives_more_than_8_edits_and_applies_same_sender_edit() {
        let mut candidates: Vec<PreviewCandidate> = (0..10)
            .rev()
            .map(|i| PreviewCandidate {
                event_id: format!("$edit{i}"),
                relates_to_event_id: Some("$orig1".to_string()),
                is_replacement: true,
                preview: format!("Edited v{i}"),
                timestamp_ms: 3000 + i,
                sender_id: "@alice:example.com".to_string(),
                is_encrypted_fallback: false,
            })
            .collect();
        candidates.push(PreviewCandidate {
            event_id: "$orig1".to_string(),
            relates_to_event_id: None,
            is_replacement: false,
            preview: "Original text".to_string(),
            timestamp_ms: 2000,
            sender_id: "@alice:example.com".to_string(),
            is_encrypted_fallback: false,
        });
        let (preview, ts) =
            resolve_preview_from_candidates(&candidates, true, "@me:example.com", None);
        assert_eq!(preview, "Edited v9");
        assert_eq!(ts, Some(2000));
    }

    #[test]
    fn encryption_state_maps_unknown_distinct_from_encrypted() {
        assert_eq!(
            map_encryption_state(Ok(matrix_sdk::EncryptionState::Encrypted)),
            ("encrypted", true)
        );
        assert_eq!(
            map_encryption_state(Ok(matrix_sdk::EncryptionState::NotEncrypted)),
            ("not_encrypted", false)
        );
        assert_eq!(
            map_encryption_state(Ok(matrix_sdk::EncryptionState::Unknown)),
            ("unknown", false)
        );
    }

    #[test]
    fn direct_peer_user_id_prefers_member_and_falls_back_to_direct_target() {
        let members = vec![
            "@me:example.com".to_string(),
            "@alice:example.com".to_string(),
        ];
        assert_eq!(
            resolve_direct_peer_user_id(true, "@me:example.com", &members, &[]),
            Some("@alice:example.com".to_string())
        );
        assert_eq!(
            resolve_direct_peer_user_id(false, "@me:example.com", &members, &[]),
            None
        );
        let targets = vec!["@bob:example.com".to_string()];
        assert_eq!(
            resolve_direct_peer_user_id(true, "@me:example.com", &[], &targets),
            Some("@bob:example.com".to_string())
        );
        let non_matrix = vec!["bob@example.com".to_string()];
        assert_eq!(
            resolve_direct_peer_user_id(true, "@me:example.com", &[], &non_matrix),
            None
        );
    }

    #[test]
    fn decrypted_latest_event_preview_still_rejects_m_replace() {
        let spoof_raw: matrix_sdk::ruma::serde::Raw<
            matrix_sdk::ruma::events::AnySyncTimelineEvent,
        > = serde_json::from_value(serde_json::json!({
            "type": "m.room.message",
            "event_id": "$edit1",
            "sender": "@mallory:example.com",
            "origin_server_ts": 5000,
            "content": {
                "msgtype": "m.text",
                "body": "* spoofed preview",
                "m.new_content": { "msgtype": "m.text", "body": "spoofed preview" },
                "m.relates_to": { "rel_type": "m.replace", "event_id": "$orig1" }
            }
        }))
        .unwrap();
        let cand = preview_candidate_from_raw(&spoof_raw).unwrap();
        assert!(cand.is_replacement);
        assert_eq!(cand.relates_to_event_id.as_deref(), Some("$orig1"));
        assert_eq!(cand.preview, "spoofed preview");

        let legit_raw: matrix_sdk::ruma::serde::Raw<
            matrix_sdk::ruma::events::AnySyncTimelineEvent,
        > = serde_json::from_value(serde_json::json!({
            "type": "m.room.message",
            "event_id": "$msg1",
            "sender": "@alice:example.com",
            "origin_server_ts": 4500,
            "content": {
                "msgtype": "m.text",
                "body": "Hello cleanly"
            }
        }))
        .unwrap();
        let legit = preview_candidate_from_raw(&legit_raw).unwrap();
        assert!(!legit.is_replacement);
        let (preview, ts) = resolve_preview_from_candidates(&[legit], true, "@me:example.com", None);
        assert_eq!(preview, "Hello cleanly");
        assert_eq!(ts, Some(4500));
    }

    #[test]
    fn extract_pin_from_tags_reads_favorite_and_order() {
        let mut tags = Tags::new();
        let mut fav = TagInfo::new();
        fav.order = Some(0.25);
        tags.insert(TagName::Favorite, fav);
        assert_eq!(extract_pin_from_tags(Some(&tags)), (true, Some(0.25)));
        assert_eq!(extract_pin_from_tags(None), (false, None));
    }

    #[test]
    fn extract_pin_from_tags_ignores_low_priority() {
        let mut tags = Tags::new();
        tags.insert(TagName::LowPriority, TagInfo::new());
        assert_eq!(extract_pin_from_tags(Some(&tags)), (false, None));
    }

    #[test]
    fn stage_d_14a_extract_archived_from_tags_detects_low_priority_only() {
        assert!(!extract_archived_from_tags(None));

        let empty = Tags::new();
        assert!(!extract_archived_from_tags(Some(&empty)));

        let mut fav_only = Tags::new();
        fav_only.insert(TagName::Favorite, TagInfo::new());
        assert!(!extract_archived_from_tags(Some(&fav_only)));

        let mut archived = Tags::new();
        archived.insert(TagName::LowPriority, TagInfo::new());
        assert!(extract_archived_from_tags(Some(&archived)));

        // Both tags present: archived and pinned remain independently readable.
        let mut both = Tags::new();
        both.insert(TagName::Favorite, TagInfo::new());
        both.insert(TagName::LowPriority, TagInfo::new());
        assert!(extract_archived_from_tags(Some(&both)));
        assert!(extract_pin_from_tags(Some(&both)).0);
    }

    #[test]
    fn f7_select_own_last_read_prefers_latest_ts_and_falls_back_to_fully_read() {
        let candidates = vec![
            ("$ev1".to_string(), Some(1000)),
            ("$ev2".to_string(), Some(2500)),
            ("$ev3".to_string(), None),
        ];
        assert_eq!(
            select_own_last_read_event_id(&candidates, Some("$fully")),
            Some("$ev2".to_string())
        );
        assert_eq!(
            select_own_last_read_event_id(&[], Some("$fully")),
            Some("$fully".to_string())
        );
        assert_eq!(select_own_last_read_event_id(&[], None), None);
    }

    #[test]
    fn f13_can_user_pin_messages_respects_power_levels_and_invite() {
        use matrix_sdk::ruma::events::room::power_levels::{
            RoomPowerLevelsEventContent, RoomPowerLevelsSource,
        };
        use matrix_sdk::ruma::room_version_rules::AuthorizationRules;
        use matrix_sdk::ruma::Int;

        let admin: OwnedUserId = "@admin:example.com".parse().unwrap();
        let mod_user: OwnedUserId = "@mod:example.com".parse().unwrap();
        let member: OwnedUserId = "@member:example.com".parse().unwrap();

        let mut content = RoomPowerLevelsEventContent::new(&AuthorizationRules::V11);
        content.users.insert(admin.clone(), Int::from(100));
        content.users.insert(mod_user.clone(), Int::from(50));
        content.users.insert(member.clone(), Int::from(0));
        // Default state_default is 50 -> admin & mod can pin, member cannot.
        let pl = RoomPowerLevels::new(
            RoomPowerLevelsSource::Original(content.clone()),
            &AuthorizationRules::V11,
            [admin.clone()],
        );

        assert!(can_user_pin_messages(false, &pl, &admin));
        assert!(can_user_pin_messages(false, &pl, &mod_user));
        assert!(!can_user_pin_messages(false, &pl, &member));
        assert!(!can_user_pin_messages(true, &pl, &admin), "invite room must not allow pinning");

        // Explicit events["m.room.pinned_events"] = 0 allows regular members to pin.
        content
            .events
            .insert(matrix_sdk::ruma::events::TimelineEventType::RoomPinnedEvents, Int::from(0));
        let pl_open = RoomPowerLevels::new(
            RoomPowerLevelsSource::Original(content),
            &AuthorizationRules::V11,
            [admin.clone()],
        );
        assert!(can_user_pin_messages(false, &pl_open, &member));
    }

    #[test]
    fn bug_a2_20_can_user_redact_others_respects_power_levels_and_invite() {
        use matrix_sdk::ruma::events::room::power_levels::{
            RoomPowerLevelsEventContent, RoomPowerLevelsSource,
        };
        use matrix_sdk::ruma::room_version_rules::AuthorizationRules;
        use matrix_sdk::ruma::Int;

        let admin: OwnedUserId = "@admin:example.com".parse().unwrap();
        let mod_user: OwnedUserId = "@mod:example.com".parse().unwrap();
        let member: OwnedUserId = "@member:example.com".parse().unwrap();

        let mut content = RoomPowerLevelsEventContent::new(&AuthorizationRules::V11);
        content.users.insert(admin.clone(), Int::from(100));
        content.users.insert(mod_user.clone(), Int::from(50));
        content.users.insert(member.clone(), Int::from(0));
        // Default redact level is 50 -> admin & mod can redact others, regular PL 0 member cannot.
        let pl = RoomPowerLevels::new(
            RoomPowerLevelsSource::Original(content.clone()),
            &AuthorizationRules::V11,
            [admin.clone()],
        );

        assert!(can_user_redact_others(false, &pl, &admin));
        assert!(can_user_redact_others(false, &pl, &mod_user));
        assert!(!can_user_redact_others(false, &pl, &member));
        assert!(
            !can_user_redact_others(true, &pl, &admin),
            "invite room must not allow redacting others"
        );

        // Raised redact threshold (75) excludes PL 50 moderators.
        content.redact = Int::from(75);
        let pl_strict = RoomPowerLevels::new(
            RoomPowerLevelsSource::Original(content),
            &AuthorizationRules::V11,
            [admin.clone()],
        );
        assert!(can_user_redact_others(false, &pl_strict, &admin));
        assert!(!can_user_redact_others(false, &pl_strict, &mod_user));
    }

    #[test]
    fn notification_mode_mapping_handles_all_mentions_muted_and_rejects_invalid() {
        assert_eq!(
            parse_room_notification_mode("all").unwrap(),
            RoomNotificationMode::AllMessages
        );
        assert_eq!(
            parse_room_notification_mode("ALL_MESSAGES").unwrap(),
            RoomNotificationMode::AllMessages
        );
        assert_eq!(
            parse_room_notification_mode("mentions_only").unwrap(),
            RoomNotificationMode::MentionsAndKeywordsOnly
        );
        assert_eq!(
            parse_room_notification_mode("muted").unwrap(),
            RoomNotificationMode::Mute
        );
        assert_eq!(
            parse_room_notification_mode("mute").unwrap(),
            RoomNotificationMode::Mute
        );
        assert!(parse_room_notification_mode("").is_err());
        assert!(parse_room_notification_mode("unknown_mode").is_err());
    }
}
