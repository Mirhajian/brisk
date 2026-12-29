use std::collections::{HashMap, HashSet};
use std::time::Duration;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::attachment::AttachmentConfig;
use matrix_sdk::latest_events::LatestEventValue;
use matrix_sdk::media::{MediaFormat, MediaRequestParameters};
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::api::client::read_marker::set_read_marker::v3::Request as SetReadMarkerRequest;
use matrix_sdk::ruma::api::client::receipt::create_receipt::v3::ReceiptType;
use matrix_sdk::ruma::events::AnySyncMessageLikeEvent;
use matrix_sdk::ruma::events::reaction::ReactionEventContent;
use matrix_sdk::ruma::events::receipt::ReceiptThread;
use matrix_sdk::ruma::events::relation::Annotation;
use matrix_sdk::ruma::events::room::MediaSource;
use matrix_sdk::ruma::events::room::message::{MessageType, Relation, RoomMessageEventContent};
use matrix_sdk::ruma::{EventId, OwnedEventId, OwnedRoomId, RoomId, UInt};
use matrix_sdk::RoomMemberships;

use crate::engine;

use super::matrix_api::{ChatMessageDto, ReactionCountDto};

fn extract_msg_fields(
    msgtype: &MessageType,
) -> (String, bool, Option<String>, Option<String>, Option<String>) {
    match msgtype {
        MessageType::Text(t) => (t.body.clone(), false, None, None, None),
        MessageType::Notice(n) => (n.body.clone(), true, None, None, None),
        MessageType::Emote(e) => (format!("* {}", e.body), false, None, None, None),
        MessageType::Image(i) => (
            i.body.clone(),
            false,
            Some("image".to_string()),
            Some(i.filename().to_string()),
            serde_json::to_string(&i.source).ok(),
        ),
        MessageType::Video(v) => (
            v.body.clone(),
            false,
            Some("video".to_string()),
            Some(v.filename().to_string()),
            serde_json::to_string(&v.source).ok(),
        ),
        MessageType::Audio(a) => (
            a.body.clone(),
            false,
            Some("audio".to_string()),
            Some(a.filename().to_string()),
            serde_json::to_string(&a.source).ok(),
        ),
        MessageType::File(f) => (
            f.body.clone(),
            false,
            Some("file".to_string()),
            Some(f.filename().to_string()),
            serde_json::to_string(&f.source).ok(),
        ),
        _ => (msgtype.body().to_string(), false, None, None, None),
    }
}

type VerifiedEditMap = HashMap<(String, String), (i64, String)>;

fn record_edit(
    edits_map: &mut VerifiedEditMap,
    target_event_id: String,
    edit_sender_id: String,
    edit_ts: i64,
    new_body: String,
) {
    edits_map
        .entry((target_event_id, edit_sender_id))
        .and_modify(|(existing_ts, existing_body)| {
            if edit_ts >= *existing_ts {
                *existing_ts = edit_ts;
                *existing_body = new_body.clone();
            }
        })
        .or_insert((edit_ts, new_body));
}

fn apply_verified_edits(msgs: &mut [ChatMessageDto], edits_map: &VerifiedEditMap) {
    for msg in msgs.iter_mut() {
        if let Some((_, new_body)) = edits_map.get(&(msg.id.clone(), msg.sender_id.clone())) {
            msg.body = new_body.clone();
            msg.is_edited = true;
        }
    }
}

pub(crate) fn apply_read_receipts_in_order(
    msgs: &mut [ChatMessageDto],
    ordered_event_ids: &[String],
    other_read_event_ids: &HashSet<String>,
) {
    let mut pos_by_id: HashMap<&str, usize> = HashMap::with_capacity(ordered_event_ids.len());
    for (idx, ev_id) in ordered_event_ids.iter().enumerate() {
        pos_by_id.insert(ev_id.as_str(), idx);
    }
    let max_read_pos = other_read_event_ids
        .iter()
        .filter_map(|id| pos_by_id.get(id.as_str()).copied())
        .max();

    for msg in msgs.iter_mut() {
        if !msg.is_own {
            continue;
        }
        let exact = other_read_event_ids.contains(&msg.id);
        let watermark = match (pos_by_id.get(msg.id.as_str()), max_read_pos) {
            (Some(&msg_pos), Some(mr)) => msg_pos <= mr,
            _ => false,
        };
        msg.is_read_by_other = msg.is_read_by_other || exact || watermark;
    }
}

pub(crate) async fn load_messages(room_id: String, limit: u32) -> Result<Vec<ChatMessageDto>> {
    let (client, _) = engine::current_client()?;
    let owned_id: OwnedRoomId = room_id.parse().context("invalid room_id")?;
    let room = client
        .get_room(&owned_id)
        .ok_or_else(|| anyhow!("room not found: {owned_id}"))?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    let target_limit = limit.max(1).min(500) as usize;
    const MAX_PAGES: usize = 4;

    let mut msgs: Vec<ChatMessageDto> = Vec::new();
    let mut ordered_event_ids: Vec<String> = Vec::new();
    let mut seen_order_ids: HashSet<String> = HashSet::new();
    let mut seen_event_ids: HashSet<String> = HashSet::new();
    let mut reactions_map: HashMap<String, HashMap<String, HashSet<String>>> = HashMap::new();
    let mut edits_map: VerifiedEditMap = HashMap::new();
    let mut tried_key_backup = false;

    loop {
        let mut next_from: Option<String> = None;
        let mut saw_encrypted = false;

        for page in 0..MAX_PAGES {
            let mut last_err = None;
            let mut fetched = None;
            for attempt in 0..2 {
                let mut options = MessagesOptions::backward();
                options.limit = UInt::from(target_limit as u32);
                options.from = next_from.clone();
                match room.messages(options).await {
                    Ok(resp) => {
                        fetched = Some(resp);
                        break;
                    }
                    Err(e) => {
                        last_err = Some(e);
                        if attempt == 0 {
                            tokio::time::sleep(Duration::from_millis(300)).await;
                        }
                    }
                }
            }
            let Some(response) = fetched else {
                if page == 0 && !tried_key_backup {
                    return Err(
                        anyhow::Error::new(last_err.unwrap()).context("failed to load room messages")
                    );
                }
                break;
            };

            if response.chunk.is_empty() {
                break;
            }

            for event in response.chunk {
                let Ok(deserialized) = event.raw().deserialize() else {
                    continue;
                };
                let sync_ev: matrix_sdk::ruma::events::AnySyncTimelineEvent = deserialized.into();
                let raw_ev_id = sync_ev.event_id().to_string();
                if seen_order_ids.insert(raw_ev_id.clone()) {
                    ordered_event_ids.push(raw_ev_id);
                }
                let matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(ml) = sync_ev else {
                    continue;
                };

                match ml {
                    AnySyncMessageLikeEvent::RoomMessage(msg) => {
                        let Some(orig) = msg.as_original() else {
                            continue;
                        };
                        let mut reply_to: Option<String> = None;

                        if let Some(rel) = &orig.content.relates_to {
                            match rel {
                                Relation::Replacement(rep) => {
                                    let (new_body, _, _, _, _) =
                                        extract_msg_fields(&rep.new_content.msgtype);
                                    let edit_ts: i64 = orig.origin_server_ts.0.into();
                                    let target = rep.event_id.to_string();
                                    let edit_sender = orig.sender.to_string();
                                    record_edit(
                                        &mut edits_map,
                                        target,
                                        edit_sender,
                                        edit_ts,
                                        new_body,
                                    );
                                    continue;
                                }
                                Relation::Reply(reply) => {
                                    reply_to = Some(reply.in_reply_to.event_id.to_string());
                                }
                                _ => {}
                            }
                        }

                        let ev_id = orig.event_id.to_string();
                        if !seen_event_ids.insert(ev_id.clone()) {
                            continue;
                        }

                        let (body, is_notice, media_kind, media_filename, media_source_json) =
                            extract_msg_fields(&orig.content.msgtype);
                        let (forwarded_from_sender, forwarded_from_room) =
                            serde_json::from_str::<serde_json::Value>(event.raw().json().get())
                                .ok()
                                .and_then(|val| {
                                    let fwd = val.get("content")?.get("io.github.mirhajian.brisk.forwarded")?;
                                    let sender = fwd
                                        .get("from_sender")
                                        .and_then(|v| v.as_str())
                                        .map(|s| s.to_string());
                                    let room_name = fwd
                                        .get("from_room")
                                        .and_then(|v| v.as_str())
                                        .map(|s| s.to_string());
                                    Some((sender, room_name))
                                })
                                .unwrap_or((None, None));
                        let sender_id = orig.sender.to_string();
                        let sender_name = sender_id
                            .split(':')
                            .next()
                            .unwrap_or(&sender_id)
                            .trim_start_matches('@')
                            .to_string();
                        msgs.push(ChatMessageDto {
                            id: ev_id,
                            room_id: room_id.clone(),
                            is_own: sender_id == my_user_id,
                            is_read_by_other: false,
                            sender_id,
                            sender_name,
                            body,
                            timestamp_ms: orig.origin_server_ts.0.into(),
                            is_notice,
                            is_edited: false,
                            reply_to_event_id: reply_to,
                            media_kind,
                            media_filename,
                            media_source_json,
                            reactions: Vec::new(),
                            forwarded_from_sender,
                            forwarded_from_room,
                        });
                    }
                    AnySyncMessageLikeEvent::RoomEncrypted(enc) => {
                        let Some(orig) = enc.as_original() else {
                            continue;
                        };
                        saw_encrypted = true;
                        let ev_id = orig.event_id.to_string();
                        if !seen_event_ids.insert(ev_id.clone()) {
                            continue;
                        }
                        let sender_id = orig.sender.to_string();
                        let sender_name = sender_id
                            .split(':')
                            .next()
                            .unwrap_or(&sender_id)
                            .trim_start_matches('@')
                            .to_string();
                        msgs.push(ChatMessageDto {
                            id: ev_id,
                            room_id: room_id.clone(),
                            is_own: sender_id == my_user_id,
                            is_read_by_other: false,
                            sender_id,
                            sender_name,
                            body: "Encrypted message (key unavailable on this device)".to_string(),
                            timestamp_ms: orig.origin_server_ts.0.into(),
                            is_notice: true,
                            is_edited: false,
                            reply_to_event_id: None,
                            media_kind: None,
                            media_filename: None,
                            media_source_json: None,
                            reactions: Vec::new(),
                            forwarded_from_sender: None,
                            forwarded_from_room: None,
                        });
                    }
                    AnySyncMessageLikeEvent::Reaction(react) => {
                        let Some(orig) = react.as_original() else {
                            continue;
                        };
                        let target_id = orig.content.relates_to.event_id.to_string();
                        let key = orig.content.relates_to.key.clone();
                        reactions_map
                            .entry(target_id)
                            .or_default()
                            .entry(key)
                            .or_default()
                            .insert(orig.sender.to_string());
                    }
                    _ => {}
                }
            }

            if msgs.len() >= target_limit {
                break;
            }
            match response.end {
                Some(token) if !token.is_empty() && next_from.as_deref() != Some(token.as_str()) => {
                    next_from = Some(token);
                }
                _ => break,
            }
        }

        if saw_encrypted
            && !tried_key_backup
            && client.encryption().backups().are_enabled().await
        {
            tried_key_backup = true;
            if client
                .encryption()
                .backups()
                .download_room_keys_for_room(&owned_id)
                .await
                .is_ok()
            {
                msgs.clear();
                ordered_event_ids.clear();
                seen_order_ids.clear();
                seen_event_ids.clear();
                reactions_map.clear();
                edits_map.clear();
                continue;
            }
        }

        break;
    }

    msgs.sort_by(|a, b| {
        a.timestamp_ms
            .cmp(&b.timestamp_ms)
            .then_with(|| a.id.cmp(&b.id))
    });
    if msgs.len() > target_limit {
        let excess = msgs.len() - target_limit;
        msgs.drain(0..excess);
    }

    let index_by_id: HashMap<String, usize> = msgs
        .iter()
        .enumerate()
        .map(|(idx, m)| (m.id.clone(), idx))
        .collect();

    apply_verified_edits(&mut msgs, &edits_map);

    for (target_id, by_key) in reactions_map {
        if let Some(&idx) = index_by_id.get(&target_id) {
            let mut list: Vec<ReactionCountDto> = by_key
                .into_iter()
                .map(|(key, senders)| ReactionCountDto {
                    key,
                    count: senders.len() as u32,
                    reacted_by_me: senders.contains(&my_user_id),
                })
                .collect();
            list.sort_by(|a, b| b.count.cmp(&a.count).then(a.key.cmp(&b.key)));
            msgs[idx].reactions = list;
        }
    }

    // Backward pagination yielded newest -> oldest; reverse to chronological order.
    ordered_event_ids.reverse();

    let mut read_event_ids: HashSet<String> = HashSet::new();
    if let Ok(members) = room.members(RoomMemberships::JOIN).await {
        for member in members {
            if member.user_id().as_str() == my_user_id {
                continue;
            }
            if let Ok(Some((ev_id, _receipt))) = room
                .load_user_receipt(
                    matrix_sdk::ruma::events::receipt::ReceiptType::Read,
                    &ReceiptThread::Unthreaded,
                    member.user_id(),
                )
                .await
            {
                read_event_ids.insert(ev_id.to_string());
            }
        }
    }

    apply_read_receipts_in_order(&mut msgs, &ordered_event_ids, &read_event_ids);

    Ok(msgs)
}

pub(crate) async fn send_text_message(room_id: String, body: String) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let handle = room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(body).into())
        .await
        .context("failed to queue message")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) async fn send_reply_message(
    room_id: String,
    reply_to_event_id: String,
    body: String,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let target_id: OwnedEventId = reply_to_event_id.parse().context("invalid reply event_id")?;
    let reply_content = RoomMessageEventContent::text_plain(body);
    let reply_meta = matrix_sdk::ruma::events::room::message::Relation::Reply(
        matrix_sdk::ruma::events::relation::Reply::new(
            matrix_sdk::ruma::events::relation::InReplyTo::new(target_id),
        ),
    );
    let mut final_content = reply_content;
    final_content.relates_to = Some(reply_meta);
    let handle = room
        .send_queue()
        .send(final_content.into())
        .await
        .context("failed to queue reply")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) async fn edit_message(
    room_id: String,
    event_id: String,
    new_body: String,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let target_id: OwnedEventId = event_id.parse().context("invalid event_id")?;
    let replacement = RoomMessageEventContent::text_plain(new_body)
        .make_replacement(matrix_sdk::ruma::events::room::message::ReplacementMetadata::new(
            target_id, None,
        ));
    let handle = room
        .send_queue()
        .send(replacement.into())
        .await
        .context("failed to queue message edit")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) async fn delete_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.redact(target_id, None, None)
        .await
        .context("failed to delete message")?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn send_reaction(room_id: String, event_id: String, emoji: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    let mut options = MessagesOptions::backward();
    options.limit = UInt::from(150u32);
    let mut existing_reaction_ids: Vec<OwnedEventId> = Vec::new();
    if let Ok(response) = room.messages(options).await {
        for event in response.chunk {
            let Ok(deserialized) = event.raw().deserialize() else {
                continue;
            };
            let sync_ev: matrix_sdk::ruma::events::AnySyncTimelineEvent = deserialized.into();
            if let matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(
                AnySyncMessageLikeEvent::Reaction(react),
            ) = sync_ev
            {
                let Some(orig) = react.as_original() else {
                    continue;
                };
                if orig.sender.as_str() == my_user_id
                    && orig.content.relates_to.event_id.as_str() == event_id
                    && orig.content.relates_to.key == emoji
                {
                    existing_reaction_ids.push(orig.event_id.clone());
                }
            }
        }
    }

    if !existing_reaction_ids.is_empty() {
        for reaction_id in existing_reaction_ids {
            room.redact(&reaction_id, None, None)
                .await
                .context("failed to remove reaction")?;
        }
        return Ok(());
    }

    let target_id: OwnedEventId = event_id.parse().context("invalid event_id")?;
    let content = ReactionEventContent::new(Annotation::new(target_id, emoji));
    room.send(content)
        .await
        .context("failed to send reaction")?;
    Ok(())
}

pub(crate) async fn pin_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.pin_event(target_id)
        .await
        .context("failed to pin message")?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn unpin_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.unpin_event(target_id)
        .await
        .context("failed to unpin message")?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn send_typing(room_id: String, typing: bool) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    if let Some(room) = client.get_room(rid) {
        room.typing_notice(typing)
            .await
            .context("failed to send typing notice")?;
    }
    Ok(())
}

fn is_valid_matrix_event_id(raw: &str) -> bool {
    let trimmed = raw.trim();
    !trimmed.is_empty() && trimmed.starts_with('$') && trimmed.parse::<OwnedEventId>().is_ok()
}

fn extract_event_id_from_raw_json(raw_json: &str) -> Option<String> {
    let val = serde_json::from_str::<serde_json::Value>(raw_json).ok()?;
    let id = val.get("event_id").and_then(|v| v.as_str())?.trim();
    if is_valid_matrix_event_id(id) {
        Some(id.to_string())
    } else {
        None
    }
}

/// Resolves the true latest timeline event ID to mark read for a room.
///
/// Visible message timelines drop non-message events (`m.call.*`, reactions,
/// state, edits), so passing only the latest visible message ID can leave
/// trailing call/non-message events unread on the server. When recent raw
/// backward-paginated timeline event IDs (newest-first) are available, we
/// always advance to the newest raw event ID; otherwise we fall back to the
/// cached SDK timeline head, `room.latest_event()`, and finally the requested ID.
pub(crate) fn select_latest_read_target_id(
    requested_event_id: Option<&str>,
    recent_backward_event_ids: &[String],
    sdk_timeline_latest_event_id: Option<&str>,
    latest_remote_event_id: Option<&str>,
) -> Option<String> {
    if let Some(newest_raw) = recent_backward_event_ids
        .iter()
        .map(|s| s.trim())
        .find(|s| is_valid_matrix_event_id(s))
    {
        return Some(newest_raw.to_string());
    }
    if let Some(sdk_latest) = sdk_timeline_latest_event_id
        .map(str::trim)
        .filter(|s| is_valid_matrix_event_id(s))
    {
        return Some(sdk_latest.to_string());
    }
    if let Some(remote_latest) = latest_remote_event_id
        .map(str::trim)
        .filter(|s| is_valid_matrix_event_id(s))
    {
        return Some(remote_latest.to_string());
    }
    requested_event_id
        .map(str::trim)
        .filter(|s| is_valid_matrix_event_id(s))
        .map(ToOwned::to_owned)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct ReadReceiptPlan {
    pub target_event_id: String,
    pub send_public_read: bool,
    pub send_fully_read: bool,
}

pub(crate) fn build_read_receipt_plan(
    requested_event_id: Option<&str>,
    recent_backward_event_ids: &[String],
    sdk_timeline_latest_event_id: Option<&str>,
    latest_remote_event_id: Option<&str>,
) -> Option<ReadReceiptPlan> {
    let target_event_id = select_latest_read_target_id(
        requested_event_id,
        recent_backward_event_ids,
        sdk_timeline_latest_event_id,
        latest_remote_event_id,
    )?;
    Some(ReadReceiptPlan {
        target_event_id,
        send_public_read: true,
        send_fully_read: true,
    })
}

pub(crate) async fn mark_read(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let trimmed_req = event_id.trim();
    if !trimmed_req.is_empty() && !is_valid_matrix_event_id(trimmed_req) {
        return Err(anyhow!("invalid event_id"));
    }

    let Some(room) = client.get_room(rid) else {
        return Ok(());
    };

    // Fetch the newest raw timeline events (including m.call.*, reactions,
    // edits, and state events that visible message lists omit) so the read
    // receipt advances all the way to the true server head.
    let mut recent_backward_event_ids: Vec<String> = Vec::new();
    let mut options = MessagesOptions::backward();
    options.limit = UInt::from(8u32);
    if let Ok(response) = room.messages(options).await {
        for ev in response.chunk {
            if let Some(id) = extract_event_id_from_raw_json(ev.raw().json().get()) {
                recent_backward_event_ids.push(id);
            }
        }
    }

    let sdk_timeline_latest = super::sdk_timeline::latest_cached_event_id(&room_id).await;
    let latest_remote = match room.latest_event() {
        LatestEventValue::Remote(ev) => extract_event_id_from_raw_json(ev.raw().json().get()),
        _ => None,
    };

    let Some(plan) = build_read_receipt_plan(
        if trimmed_req.is_empty() {
            None
        } else {
            Some(trimmed_req)
        },
        &recent_backward_event_ids,
        sdk_timeline_latest.as_deref(),
        latest_remote.as_deref(),
    ) else {
        // Still clear MSC2867 manual unread flag if set (best-effort).
        let _ = room.set_unread_flag(false).await;
        return Ok(());
    };

    let target_id: OwnedEventId = plan
        .target_event_id
        .parse()
        .context("resolved invalid target event_id")?;

    // Send both m.read (public receipt for peer read ticks + unread count) and
    // m.fully_read (read marker for cross-device unread sync). Prefer the
    // single /read_markers request and fall back to sequential receipt calls.
    let mut req = SetReadMarkerRequest::new(rid.to_owned());
    req.fully_read = Some(target_id.clone());
    req.read_receipt = Some(target_id.clone());

    if let Err(multi_err) = client.send(req).await {
        eprintln!(
            "[BRISK_READ] set_read_marker failed for {room_id} ({multi_err}); falling back to sequential receipts"
        );
        let read_res = room
            .send_single_receipt(
                ReceiptType::Read,
                ReceiptThread::Unthreaded,
                target_id.clone(),
            )
            .await;
        let fully_read_res = room
            .send_single_receipt(ReceiptType::FullyRead, ReceiptThread::Unthreaded, target_id)
            .await;
        if let Err(ref e) = fully_read_res {
            eprintln!("[BRISK_READ] FullyRead receipt failed for {room_id}: {e}");
        }
        read_res.context("failed to send read receipt")?;
    }

    // Also clear MSC2867 manual unread flag if set (best-effort; ignore if unsupported).
    let _ = room.set_unread_flag(false).await;
    // Immediately latch local unread=0 so a pre-sync load_rooms() never resurrects
    // the stale pre-receipt notification_count from matrix-sdk-base.
    engine::mark_room_locally_read(&room_id);
    Ok(())
}

const LOCAL_MAX_UPLOAD_BYTES: u64 = 50_000_000;

fn resolve_max_upload_bytes(server_upload_limit: Option<u64>) -> u64 {
    match server_upload_limit {
        Some(limit) if limit > 0 => limit.min(LOCAL_MAX_UPLOAD_BYTES),
        _ => LOCAL_MAX_UPLOAD_BYTES,
    }
}

fn validate_media_file_size_bytes(file_len: u64, max_bytes: u64) -> Result<()> {
    if file_len > max_bytes {
        let max_mb = (max_bytes as f64 / 1_000_000.0).ceil() as u64;
        return Err(anyhow!(
            "File size ({file_len} bytes) exceeds upload limit of {max_bytes} bytes (~{max_mb} MB)"
        ));
    }
    Ok(())
}

async fn fetch_max_upload_bytes(client: &matrix_sdk::Client) -> u64 {
    if let Some(cached) = engine::cached_upload_size_limit() {
        return resolve_max_upload_bytes(Some(cached));
    }
    let auth_req =
        matrix_sdk::ruma::api::client::authenticated_media::get_media_config::v1::Request::new();
    let fetched = match client.send(auth_req).await {
        Ok(res) => res.upload_size.map(u64::from),
        Err(_) => {
            #[allow(deprecated)]
            let legacy_req =
                matrix_sdk::ruma::api::client::media::get_media_config::v3::Request::new();
            client
                .send(legacy_req)
                .await
                .ok()
                .and_then(|res| res.upload_size.map(u64::from))
        }
    };
    if let Some(limit) = fetched {
        engine::set_cached_upload_size_limit(limit);
    }
    resolve_max_upload_bytes(fetched)
}

pub(crate) async fn send_file_attachment(
    room_id: String,
    file_path: String,
    filename: String,
    mime_type: String,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;

    // Check file metadata length BEFORE reading into memory to prevent OOM on huge files.
    let file_len = std::fs::metadata(&file_path)
        .context("failed to inspect selected file size")?
        .len();
    let max_bytes = fetch_max_upload_bytes(&client).await;
    validate_media_file_size_bytes(file_len, max_bytes)?;

    let data = std::fs::read(&file_path).context("failed to read selected file")?;
    validate_media_file_size_bytes(data.len() as u64, max_bytes)?;

    let parsed_mime: mime::Mime = mime_type
        .parse()
        .unwrap_or(mime::APPLICATION_OCTET_STREAM);

    let handle = room
        .send_queue()
        .send_attachment(filename, parsed_mime, data, AttachmentConfig::new())
        .await
        .context("failed to queue attachment upload")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) async fn download_media_bytes(
    media_source_json: String,
    room_id: Option<String>,
    media_kind: Option<String>,
) -> Result<Vec<u8>> {
    let (client, _) = engine::current_client()?;
    let source: MediaSource =
        serde_json::from_str(&media_source_json).context("invalid media source JSON")?;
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
        .context("failed to download media")?;
    if let Ok(store_path) = engine::current_store_path() {
        crate::cache::record_media_entry(
            &store_path,
            &media_source_json,
            crate::cache::extract_mxc_uri_from_source_json(&media_source_json),
            room_id.as_deref(),
            media_kind.as_deref(),
            bytes.len() as u64,
        );
    }
    Ok(bytes)
}

pub(crate) async fn forward_message(
    target_room_id: String,
    body: String,
    source_sender: String,
    source_room: Option<String>,
    media_kind: Option<String>,
    media_filename: Option<String>,
    media_source_json: Option<String>,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = target_room_id
        .as_str()
        .try_into()
        .context("invalid target_room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {target_room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;

    let mut forwarded_meta = serde_json::Map::new();
    forwarded_meta.insert(
        "from_sender".to_string(),
        serde_json::Value::String(source_sender),
    );
    if let Some(src_room) = source_room.filter(|s| !s.trim().is_empty()) {
        forwarded_meta.insert("from_room".to_string(), serde_json::Value::String(src_room));
    }

    let mut content = serde_json::Map::new();
    let clean_filename = media_filename
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());

    if let Some(src_json) = media_source_json
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let source: MediaSource =
            serde_json::from_str(src_json).context("invalid media source JSON")?;
        let msgtype = match media_kind
            .as_deref()
            .map(|s| s.trim().to_ascii_lowercase())
            .as_deref()
        {
            Some("image") => "m.image",
            Some("video") => "m.video",
            Some("audio") => "m.audio",
            Some("file") => "m.file",
            _ => "m.file",
        };
        let fallback_body = if body.trim().is_empty() {
            clean_filename.unwrap_or("Attachment").to_string()
        } else {
            body
        };
        content.insert(
            "msgtype".to_string(),
            serde_json::Value::String(msgtype.to_string()),
        );
        content.insert("body".to_string(), serde_json::Value::String(fallback_body));
        if let Some(fname) = clean_filename {
            content.insert(
                "filename".to_string(),
                serde_json::Value::String(fname.to_string()),
            );
        }
        match source {
            MediaSource::Plain(uri) => {
                content.insert(
                    "url".to_string(),
                    serde_json::Value::String(uri.to_string()),
                );
            }
            MediaSource::Encrypted(file) => {
                content.insert(
                    "file".to_string(),
                    serde_json::to_value(file).context("failed to serialize encrypted media")?,
                );
            }
        }
    } else {
        content.insert(
            "msgtype".to_string(),
            serde_json::Value::String("m.text".to_string()),
        );
        content.insert("body".to_string(), serde_json::Value::String(body));
    }

    content.insert(
        "io.github.mirhajian.brisk.forwarded".to_string(),
        serde_json::Value::Object(forwarded_meta),
    );

    let raw = matrix_sdk::ruma::serde::Raw::new(&serde_json::Value::Object(content))
        .context("failed to serialize forwarded event")?
        .cast_unchecked();
    let handle = room
        .send_queue()
        .send_raw(raw, "m.room.message".to_string())
        .await
        .context("failed to queue forwarded message")?;
    engine::mark_room_dirty(&target_room_id);
    Ok(handle.transaction_id().to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_message(id: &str, sender_id: &str, body: &str, timestamp_ms: i64) -> ChatMessageDto {
        ChatMessageDto {
            id: id.to_string(),
            room_id: "!room:example.com".to_string(),
            sender_id: sender_id.to_string(),
            sender_name: sender_id
                .split(':')
                .next()
                .unwrap_or(sender_id)
                .trim_start_matches('@')
                .to_string(),
            body: body.to_string(),
            timestamp_ms,
            is_own: false,
            is_read_by_other: false,
            is_notice: false,
            is_edited: false,
            reply_to_event_id: None,
            media_kind: None,
            media_filename: None,
            media_source_json: None,
            reactions: Vec::new(),
            forwarded_from_sender: None,
            forwarded_from_room: None,
        }
    }

    #[test]
    fn bug004_receipt_on_m1_with_later_ts_leaves_m2_unread() {
        // M1@1000, M2@2000; Bob reads M1 (even if receipt.ts were 3000).
        let mut m1 = make_message("$m1", "@alice:example.com", "first", 1000);
        m1.is_own = true;
        let mut m2 = make_message("$m2", "@alice:example.com", "second", 2000);
        m2.is_own = true;
        let mut msgs = vec![m1, m2];
        let ordered = vec!["$m1".to_string(), "$m2".to_string()];
        let read: HashSet<String> = ["$m1".to_string()].into_iter().collect();

        apply_read_receipts_in_order(&mut msgs, &ordered, &read);
        assert!(msgs[0].is_read_by_other, "M1 must be read");
        assert!(!msgs[1].is_read_by_other, "M2 must stay unread");
    }

    #[test]
    fn bug004_receipt_on_m2_without_ts_marks_both_read() {
        let mut m1 = make_message("$m1", "@alice:example.com", "first", 1000);
        m1.is_own = true;
        let mut m2 = make_message("$m2", "@alice:example.com", "second", 2000);
        m2.is_own = true;
        let mut msgs = vec![m1, m2];
        let ordered = vec!["$m1".to_string(), "$m2".to_string()];
        let read: HashSet<String> = ["$m2".to_string()].into_iter().collect();

        apply_read_receipts_in_order(&mut msgs, &ordered, &read);
        assert!(msgs[0].is_read_by_other, "M1 must be read via watermark");
        assert!(msgs[1].is_read_by_other, "M2 must be read");
    }

    #[test]
    fn bug004_intermediate_non_message_event_advances_watermark_accurately() {
        let mut m1 = make_message("$m1", "@alice:example.com", "first", 1000);
        m1.is_own = true;
        let mut m2 = make_message("$m2", "@alice:example.com", "second", 2000);
        m2.is_own = true;
        let mut msgs = vec![m1, m2];
        // Non-message event ($state_evt) sits between $m1 and $m2.
        let ordered = vec![
            "$m1".to_string(),
            "$state_evt".to_string(),
            "$m2".to_string(),
        ];
        let read: HashSet<String> = ["$state_evt".to_string()].into_iter().collect();

        apply_read_receipts_in_order(&mut msgs, &ordered, &read);
        assert!(msgs[0].is_read_by_other, "M1 precedes $state_evt so it is read");
        assert!(!msgs[1].is_read_by_other, "M2 follows $state_evt so it stays unread");
    }

    #[test]
    fn bug004_out_of_slice_receipt_fails_closed() {
        let mut m1 = make_message("$m1", "@alice:example.com", "first", 1000);
        m1.is_own = true;
        let mut msgs = vec![m1];
        let ordered = vec!["$m1".to_string()];
        let read: HashSet<String> = ["$outside_slice".to_string()].into_iter().collect();

        apply_read_receipts_in_order(&mut msgs, &ordered, &read);
        assert!(!msgs[0].is_read_by_other, "unknown receipt position must fail closed");
    }

    #[test]
    fn same_sender_edit_updates_body_and_sets_is_edited() {
        let mut msgs = vec![make_message("$ev1", "@alice:example.com", "original", 1000)];
        let mut edits = VerifiedEditMap::new();

        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@alice:example.com".to_string(),
            2000,
            "updated".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(msgs[0].body, "updated");
        assert!(msgs[0].is_edited);
    }

    #[test]
    fn multiple_same_sender_edits_apply_latest_timestamp() {
        let mut msgs = vec![make_message("$ev1", "@alice:example.com", "original", 1000)];
        let mut edits = VerifiedEditMap::new();

        // Out-of-order insertion (as happens during backward pagination)
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@alice:example.com".to_string(),
            3000,
            "latest edit".to_string(),
        );
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@alice:example.com".to_string(),
            2000,
            "older edit".to_string(),
        );
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@alice:example.com".to_string(),
            4000,
            "newest edit".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(msgs[0].body, "newest edit");
        assert!(msgs[0].is_edited);
    }

    #[test]
    fn cross_sender_edit_is_ignored() {
        let mut msgs = vec![make_message(
            "$ev1",
            "@alice:example.com",
            "send to iban 1234",
            1000,
        )];
        let mut edits = VerifiedEditMap::new();

        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@mallory:example.com".to_string(),
            2000,
            "send to attacker iban 9999".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(msgs[0].body, "send to iban 1234");
        assert!(!msgs[0].is_edited);
    }

    #[test]
    fn newer_cross_sender_edit_does_not_clobber_legitimate_edit() {
        let mut msgs = vec![make_message("$ev1", "@alice:example.com", "v0", 1000)];
        let mut edits = VerifiedEditMap::new();

        // Legitimate edit by Alice followed by a newer spoofed edit by Mallory.
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@alice:example.com".to_string(),
            2000,
            "alice legit edit".to_string(),
        );
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@mallory:example.com".to_string(),
            5000,
            "mallory spoofed edit".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(msgs[0].body, "alice legit edit");
        assert!(msgs[0].is_edited);

        // Also verify reverse arrival order (Mallory arrives before Alice).
        let mut msgs_rev = vec![make_message("$ev2", "@alice:example.com", "v0", 1000)];
        let mut edits_rev = VerifiedEditMap::new();
        record_edit(
            &mut edits_rev,
            "$ev2".to_string(),
            "@mallory:example.com".to_string(),
            5000,
            "mallory spoofed edit".to_string(),
        );
        record_edit(
            &mut edits_rev,
            "$ev2".to_string(),
            "@alice:example.com".to_string(),
            2000,
            "alice legit edit".to_string(),
        );
        apply_verified_edits(&mut msgs_rev, &edits_rev);

        assert_eq!(msgs_rev[0].body, "alice legit edit");
        assert!(msgs_rev[0].is_edited);
    }

    #[test]
    fn bug014_edit_before_original_backward_pagination_rejects_spoof() {
        let mut edits = VerifiedEditMap::new();
        // Edit arrives before original message during backward pagination.
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@mallory:example.com".to_string(),
            3000,
            "spoofed".to_string(),
        );
        let mut msgs = vec![make_message("$ev1", "@alice:example.com", "original", 1000)];
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(msgs[0].body, "original");
        assert!(!msgs[0].is_edited);
    }

    #[test]
    fn bug014_edit_before_original_preserves_legit_edit_despite_spoof() {
        let mut edits = VerifiedEditMap::new();
        // Both spoof (newer) and legit edit (older) arrive before the original.
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@mallory:example.com".to_string(),
            5000,
            "spoofed".to_string(),
        );
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@alice:example.com".to_string(),
            2000,
            "alice real edit".to_string(),
        );
        let mut msgs = vec![make_message("$ev1", "@alice:example.com", "original", 1000)];
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(msgs[0].body, "alice real edit");
        assert!(msgs[0].is_edited);
    }

    #[test]
    fn bug014_forward_sync_order_rejects_spoof_and_applies_legit() {
        let mut msgs = vec![make_message("$ev1", "@alice:example.com", "original", 1000)];
        let mut edits = VerifiedEditMap::new();

        // Original already present; spoofed edit arrives first in forward sync order.
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@mallory:example.com".to_string(),
            2000,
            "spoofed".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);
        assert_eq!(msgs[0].body, "original");
        assert!(!msgs[0].is_edited);

        // Legitimate edit arrives afterward with an even later timestamp.
        record_edit(
            &mut edits,
            "$ev1".to_string(),
            "@alice:example.com".to_string(),
            3000,
            "legit forward edit".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);
        assert_eq!(msgs[0].body, "legit forward edit");
        assert!(msgs[0].is_edited);
    }

    #[test]
    fn bug014_undecrypted_encrypted_event_ignores_plaintext_spoof_edit() {
        let mut undecrypted = make_message(
            "$enc1",
            "@alice:example.com",
            "Encrypted message (key unavailable on this device)",
            1000,
        );
        undecrypted.is_notice = true;
        let mut msgs = vec![undecrypted];
        let mut edits = VerifiedEditMap::new();

        record_edit(
            &mut edits,
            "$enc1".to_string(),
            "@mallory:example.com".to_string(),
            2000,
            "forged plaintext replacement".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(
            msgs[0].body,
            "Encrypted message (key unavailable on this device)"
        );
        assert!(!msgs[0].is_edited);
    }

    #[test]
    fn bug014_decrypted_megolm_room_message_enforces_outer_sender() {
        // matrix-sdk-crypto inbound.rs:628 overwrites decrypted JSON "sender" with
        // the outer m.room.encrypted envelope sender before load_messages runs.
        let mut msgs = vec![
            make_message("$megolm1", "@alice:example.com", "secret original", 1000),
            make_message("$megolm2", "@alice:example.com", "second secret", 1500),
        ];
        let mut edits = VerifiedEditMap::new();

        // Mallory's decrypted m.replace cannot modify Alice's decrypted message.
        record_edit(
            &mut edits,
            "$megolm1".to_string(),
            "@mallory:example.com".to_string(),
            2500,
            "mallory forged secret".to_string(),
        );
        // Alice's own decrypted m.replace updates her own message.
        record_edit(
            &mut edits,
            "$megolm2".to_string(),
            "@alice:example.com".to_string(),
            2600,
            "alice updated secret".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        assert_eq!(msgs[0].body, "secret original");
        assert!(!msgs[0].is_edited);
        assert_eq!(msgs[1].body, "alice updated secret");
        assert!(msgs[1].is_edited);
    }

    #[test]
    fn bug014_reply_quote_target_not_altered_by_spoofed_edit() {
        let target = make_message("$orig", "@alice:example.com", "Meet at 5pm", 1000);
        let mut reply = make_message("$reply", "@bob:example.com", "On my way", 2000);
        reply.reply_to_event_id = Some("$orig".to_string());
        let mut msgs = vec![target, reply];
        let mut edits = VerifiedEditMap::new();

        record_edit(
            &mut edits,
            "$orig".to_string(),
            "@mallory:example.com".to_string(),
            3000,
            "Meet at midnight in alley".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        let replied_id = msgs[1].reply_to_event_id.as_deref().unwrap();
        let replied = msgs.iter().find(|m| m.id == replied_id).unwrap();
        assert_eq!(replied.body, "Meet at 5pm");
        assert!(!replied.is_edited);
    }

    #[test]
    fn bug014_reply_quote_target_reflects_legitimate_same_sender_edit() {
        let target = make_message("$orig", "@alice:example.com", "Meet at 5pm", 1000);
        let mut reply = make_message("$reply", "@bob:example.com", "On my way", 2000);
        reply.reply_to_event_id = Some("$orig".to_string());
        let mut msgs = vec![target, reply];
        let mut edits = VerifiedEditMap::new();

        record_edit(
            &mut edits,
            "$orig".to_string(),
            "@alice:example.com".to_string(),
            2500,
            "Meet at 6pm".to_string(),
        );
        record_edit(
            &mut edits,
            "$orig".to_string(),
            "@mallory:example.com".to_string(),
            9999,
            "spoofed override".to_string(),
        );
        apply_verified_edits(&mut msgs, &edits);

        let replied_id = msgs[1].reply_to_event_id.as_deref().unwrap();
        let replied = msgs.iter().find(|m| m.id == replied_id).unwrap();
        assert_eq!(replied.body, "Meet at 6pm");
        assert!(replied.is_edited);
    }

    #[test]
    fn media_upload_limit_caps_at_50mb_and_rejects_before_read() {
        assert_eq!(resolve_max_upload_bytes(None), 50_000_000);
        assert_eq!(resolve_max_upload_bytes(Some(0)), 50_000_000);
        assert_eq!(resolve_max_upload_bytes(Some(10_000_000)), 10_000_000);
        assert_eq!(resolve_max_upload_bytes(Some(200_000_000)), 50_000_000);

        assert!(validate_media_file_size_bytes(50_000_000, 50_000_000).is_ok());
        assert!(validate_media_file_size_bytes(50_000_001, 50_000_000).is_err());
        assert!(validate_media_file_size_bytes(10_000_001, 10_000_000).is_err());
    }

    #[test]
    fn e1_mark_read_advances_past_trailing_call_events_and_plans_read_and_fully_read() {
        // Direct chat where visible last message is "." ($dot_msg) followed by
        // trailing m.call.invite + m.call.hangup events ($call_invite, $call_hangup).
        // Backward pagination chunk is newest-first.
        let backward_raw = vec![
            "$call_hangup".to_string(),
            "$call_invite".to_string(),
            "$dot_msg".to_string(),
        ];

        let plan = build_read_receipt_plan(
            Some("$dot_msg"),
            &backward_raw,
            Some("$dot_msg"),
            Some("$dot_msg"),
        )
        .expect("plan should resolve");

        assert_eq!(plan.target_event_id, "$call_hangup");
        assert!(plan.send_public_read, "must send ReceiptType::Read");
        assert!(plan.send_fully_read, "must send ReceiptType::FullyRead");
    }

    #[test]
    fn e1_mark_read_resolves_call_only_room_when_requested_id_empty() {
        let backward_raw = vec!["$call_hangup".to_string(), "$call_invite".to_string()];
        let plan = build_read_receipt_plan(None, &backward_raw, None, None)
            .expect("should resolve latest call event when no visible messages exist");
        assert_eq!(plan.target_event_id, "$call_hangup");
        assert!(plan.send_public_read);
        assert!(plan.send_fully_read);
    }

    #[test]
    fn e1_mark_read_fallbacks_when_backward_fetch_empty() {
        assert_eq!(
            select_latest_read_target_id(
                Some("$dot_msg"),
                &[],
                Some("$sdk_latest_call"),
                Some("$remote_ev"),
            )
            .as_deref(),
            Some("$sdk_latest_call")
        );
        assert_eq!(
            select_latest_read_target_id(Some("$dot_msg"), &[], None, Some("$remote_ev"))
                .as_deref(),
            Some("$remote_ev")
        );
        assert_eq!(
            select_latest_read_target_id(Some("$dot_msg"), &[], None, None).as_deref(),
            Some("$dot_msg")
        );
        assert_eq!(
            select_latest_read_target_id(Some("local-123"), &[], None, None),
            None
        );
    }
}
