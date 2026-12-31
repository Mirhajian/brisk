use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::Room;
use matrix_sdk::ruma::events::StateEventContentChange;
use matrix_sdk::ruma::events::poll::start::PollKind;
use matrix_sdk::ruma::{OwnedRoomId, RoomId};
use matrix_sdk_ui::timeline::{
    AnyOtherStateEventContentChange, EventSendState, EventTimelineItem, MembershipChange,
    MsgLikeKind, PollState, ReactionsByKeyBySender, RoomPinnedEventsChange, Timeline,
    TimelineBuilder, TimelineDetails, TimelineItemContent, TimelineReadReceiptTracking,
};

use crate::engine;

use super::call_events::{
    SynthesizedCall, correlate_call_timeline_events, format_call_summary_body,
};
use super::matrix_api::{ChatMessageDto, ReactionCountDto};
use super::timeline::{
    ExtractedMsgFields, MemberProfileInfo, MemberReadWatermark,
    apply_per_user_read_receipts_in_order, classify_pinned_events_change, extract_msg_fields_full,
    extract_sticker_fields, format_pin_notice_body, load_member_receipts_and_profiles,
    resolve_member_display_name, serialize_poll_json,
};

static USE_SDK_TIMELINE: AtomicBool = AtomicBool::new(true);

pub fn set_use_sdk_timeline(enabled: bool) {
    USE_SDK_TIMELINE.store(enabled, Ordering::SeqCst);
}

pub fn get_use_sdk_timeline() -> bool {
    USE_SDK_TIMELINE.load(Ordering::SeqCst)
}

pub(crate) const SDK_AUTO_BACKFILL_BATCH_LIMIT: u32 = 80;
pub(crate) const MAX_TIMELINE_WINDOW_LIMIT: u32 = 50_000;

pub(crate) fn clamp_pagination_limit(limit: u32) -> u16 {
    limit.clamp(1, u16::MAX as u32) as u16
}

pub(crate) fn normalize_timeline_limit(limit: u32) -> usize {
    limit.clamp(1, MAX_TIMELINE_WINDOW_LIMIT) as usize
}

pub(crate) fn sender_display_fallback(sender_id: &str) -> String {
    sender_id
        .split(':')
        .next()
        .unwrap_or(sender_id)
        .trim_start_matches('@')
        .to_string()
}

pub(crate) fn resolve_sdk_sender_display_name(
    sender_id: &str,
    member_profiles: &HashMap<String, MemberProfileInfo>,
    sdk_profile_display_name: Option<&str>,
) -> String {
    if let Some(name) = member_profiles
        .get(sender_id)
        .map(|p| p.display_name.trim())
        .filter(|s| !s.is_empty())
    {
        return name.to_string();
    }
    if let Some(name) = sdk_profile_display_name
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        return name.to_string();
    }
    resolve_member_display_name(sender_id, member_profiles)
}

pub(crate) fn resolve_forwarded_sender_display_name(
    raw_sender: Option<String>,
    member_profiles: &HashMap<String, MemberProfileInfo>,
) -> Option<String> {
    raw_sender.map(|s| {
        let trimmed = s.trim();
        if trimmed.starts_with('@') && trimmed.contains(':') {
            resolve_member_display_name(trimmed, member_profiles)
        } else {
            trimmed.to_string()
        }
    })
}

pub(crate) fn extract_forwarded_meta_from_json(raw_json: &str) -> (Option<String>, Option<String>) {
    serde_json::from_str::<serde_json::Value>(raw_json)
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
        .unwrap_or((None, None))
}

/// Defense-in-depth check matching BUG-014: an edit event's sender must match
/// the original event's sender.
pub(crate) fn is_edit_sender_allowed(original_sender: &str, edit_raw_json: &str) -> bool {
    let Ok(val) = serde_json::from_str::<serde_json::Value>(edit_raw_json) else {
        return false;
    };
    val.get("sender")
        .and_then(|v| v.as_str())
        .is_some_and(|edit_sender| edit_sender == original_sender)
}

fn extract_original_body_from_json(raw_json: &str) -> Option<String> {
    let val = serde_json::from_str::<serde_json::Value>(raw_json).ok()?;
    val.get("content")?
        .get("body")
        .and_then(|v| v.as_str())
        .map(|s| s.to_string())
}

fn serialize_sdk_poll_state(poll_state: &PollState, my_user_id: &str) -> (String, String) {
    let results = poll_state.results();
    let kind_str = match results.kind {
        PollKind::Disclosed => "disclosed",
        _ => "undisclosed",
    };
    let options: Vec<(String, String, Vec<String>)> = results
        .answers
        .into_iter()
        .map(|ans| {
            let mut voters: Vec<String> = results
                .votes
                .get(&ans.id)
                .map(|list| list.iter().map(|u| u.to_string()).collect())
                .unwrap_or_default();
            voters.sort();
            voters.dedup();
            (ans.id, ans.text, voters)
        })
        .collect();
    let end_ts_ms = results.end_time.map(|t| i64::from(t.0));
    let json = serialize_poll_json(
        &results.question,
        kind_str,
        results.max_selections,
        end_ts_ms,
        &options,
        my_user_id,
    );
    (results.question, json)
}

fn map_reactions_by_key(
    reactions: &ReactionsByKeyBySender,
    my_user_id: &str,
) -> Vec<ReactionCountDto> {
    let mut list: Vec<ReactionCountDto> = reactions
        .iter()
        .map(|(key, by_sender)| {
            let mut senders: Vec<String> = by_sender.keys().map(|u| u.to_string()).collect();
            senders.sort();
            senders.dedup();
            ReactionCountDto {
                key: key.clone(),
                count: senders.len() as u32,
                reacted_by_me: senders.iter().any(|u| u == my_user_id),
                senders,
            }
        })
        .collect();
    list.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.key.cmp(&b.key)));
    list
}

/// Resolves `(delivery_status, is_local_echo, send_error)` from an SDK
/// `EventTimelineItem`'s identity and `EventSendState`.
///
/// Never defaults an unsent or failed local echo to `"sent"`.
pub(crate) fn resolve_sdk_delivery_state(
    has_event_id: bool,
    send_state: Option<&EventSendState>,
    is_own: bool,
    is_read_by_other: bool,
) -> (Option<String>, bool, Option<String>) {
    match send_state {
        Some(EventSendState::NotSentYet { .. }) => (Some("sending".to_string()), true, None),
        Some(EventSendState::SendingFailed { error, .. }) => (
            Some("failed".to_string()),
            true,
            Some(error.to_string()),
        ),
        Some(EventSendState::Sent { .. }) => {
            let status = if is_own && is_read_by_other {
                "read"
            } else {
                "sent"
            };
            (Some(status.to_string()), false, None)
        }
        None => {
            if !has_event_id {
                (Some("sending".to_string()), true, None)
            } else {
                let status = if is_own && is_read_by_other {
                    "read"
                } else {
                    "sent"
                };
                (Some(status.to_string()), false, None)
            }
        }
    }
}

/// Maps an SDK `RoomMembershipChange` into a concise `(system_event_kind, body)`
/// lifecycle notice pair for `"member_joined"` and `"member_left"`.
pub(crate) fn classify_sdk_membership_change(
    change: Option<MembershipChange>,
    member_user_id: &str,
    event_display_name: Option<&str>,
    member_profiles: &HashMap<String, MemberProfileInfo>,
) -> Option<(&'static str, String)> {
    let kind = match change? {
        MembershipChange::Joined | MembershipChange::InvitationAccepted => "member_joined",
        MembershipChange::Left | MembershipChange::Kicked => "member_left",
        _ => return None,
    };
    let label = event_display_name
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
        .unwrap_or_else(|| resolve_member_display_name(member_user_id, member_profiles));
    Some((kind, label))
}

/// Maps non-pin SDK `AnyOtherStateEventContentChange` room lifecycle events into
/// `(system_event_kind, body)`:
/// - `"room_renamed"` (body = new room name)
/// - `"room_avatar_changed"` (body = empty)
/// - `"room_encryption_enabled"` (body = empty)
pub(crate) fn classify_sdk_other_state_lifecycle(
    content: &AnyOtherStateEventContentChange,
) -> Option<(&'static str, String)> {
    match content {
        AnyOtherStateEventContentChange::RoomName(StateEventContentChange::Original {
            content,
            ..
        }) => Some(("room_renamed", content.name.trim().to_string())),
        AnyOtherStateEventContentChange::RoomAvatar(StateEventContentChange::Original { .. }) => {
            Some(("room_avatar_changed", String::new()))
        }
        AnyOtherStateEventContentChange::RoomEncryption(StateEventContentChange::Original {
            ..
        }) => Some(("room_encryption_enabled", String::new())),
        _ => None,
    }
}

fn map_event_timeline_item(
    item: &EventTimelineItem,
    room_id: &str,
    my_user_id: &str,
    member_profiles: &HashMap<String, MemberProfileInfo>,
    correlated_calls: &HashMap<String, SynthesizedCall>,
) -> Option<ChatMessageDto> {
    let has_event_id = item.event_id().is_some();
    let event_id = item
        .event_id()
        .map(|id| id.to_string())
        .or_else(|| item.transaction_id().map(|t| t.to_string()))?;

    let sender_id = item.sender().to_string();
    let is_own = item.is_own() || sender_id == my_user_id;
    let sdk_profile_display_name = match item.sender_profile() {
        TimelineDetails::Ready(profile) => profile.display_name.as_deref(),
        _ => None,
    };

    match item.content() {
        TimelineItemContent::MsgLike(content) => {
            let sender_name = resolve_sdk_sender_display_name(
                &sender_id,
                member_profiles,
                sdk_profile_display_name,
            );
            let reply_to_event_id = content.in_reply_to.as_ref().map(|r| r.event_id.to_string());
            let (raw_forwarded_sender, forwarded_from_room) = item
                .original_json()
                .map(|raw| extract_forwarded_meta_from_json(raw.json().get()))
                .unwrap_or((None, None));
            let forwarded_from_sender =
                resolve_forwarded_sender_display_name(raw_forwarded_sender, member_profiles);

            let raw_json_str = item.original_json().map(|raw| raw.json().get());
            let mut is_edited = false;
            let mut poll_json: Option<String> = None;
            let mut fields = match &content.kind {
                MsgLikeKind::Message(msg) => {
                    is_edited = msg.is_edited();
                    extract_msg_fields_full(msg.msgtype(), raw_json_str)
                }
                MsgLikeKind::Sticker(sticker) => {
                    extract_sticker_fields(sticker.content(), raw_json_str)
                }
                MsgLikeKind::Poll(poll_state) => {
                    is_edited = poll_state.is_edit();
                    let (question, json) = serialize_sdk_poll_state(poll_state, my_user_id);
                    poll_json = Some(json);
                    ExtractedMsgFields::plain(question, false)
                }
                MsgLikeKind::UnableToDecrypt(_) => ExtractedMsgFields::plain(
                    "Encrypted message (key unavailable on this device)".to_string(),
                    true,
                ),
                MsgLikeKind::Redacted => return None,
                _ => return None,
            };

            // Defense-in-depth BUG-014 verification against latest_edit_json when present.
            if is_edited {
                if let Some(edit_raw) = item.latest_edit_json() {
                    if !is_edit_sender_allowed(&sender_id, edit_raw.json().get()) {
                        if let Some(orig_body) = item
                            .original_json()
                            .and_then(|raw| extract_original_body_from_json(raw.json().get()))
                        {
                            fields.body = orig_body;
                        }
                        is_edited = false;
                    }
                }
            }

            let is_read_by_other = has_event_id
                && is_own
                && item.read_receipts().keys().any(|u| u.as_str() != my_user_id);
            let (delivery_status, is_local_echo, send_error) = resolve_sdk_delivery_state(
                has_event_id,
                item.send_state(),
                is_own,
                is_read_by_other,
            );

            Some(ChatMessageDto {
                id: event_id,
                room_id: room_id.to_string(),
                sender_id,
                sender_name,
                body: fields.body,
                timestamp_ms: item.timestamp().0.into(),
                is_own,
                is_read_by_other,
                is_notice: fields.is_notice,
                is_edited,
                reply_to_event_id,
                media_kind: fields.media_kind,
                media_filename: fields.media_filename,
                media_source_json: fields.media_source_json,
                reactions: map_reactions_by_key(item.reactions(), my_user_id),
                forwarded_from_sender,
                forwarded_from_room,
                read_receipts: Vec::new(),
                call_id: None,
                call_kind: None,
                call_video: None,
                call_duration_ms: None,
                system_event_kind: None,
                system_target_event_id: None,
                delivery_status,
                is_local_echo,
                send_error,
                media_width: fields.media_width,
                media_height: fields.media_height,
                media_blurhash: fields.media_blurhash,
                media_duration_ms: fields.media_duration_ms,
                is_voice_message: fields.is_voice_message.then_some(true),
                voice_waveform: fields.voice_waveform,
                formatted_body: fields.formatted_body,
                poll_json,
                is_silent: fields.is_silent.then_some(true),
                location_geo_uri: fields.location_geo_uri,
                contact_card_json: fields.contact_card_json,
            })
        }
        TimelineItemContent::CallInvite => {
            let call = correlated_calls.get(&event_id)?;
            let sender_name = resolve_sdk_sender_display_name(
                &sender_id,
                member_profiles,
                sdk_profile_display_name,
            );
            let body = format_call_summary_body(call);
            let is_read_by_other = has_event_id
                && is_own
                && item.read_receipts().keys().any(|u| u.as_str() != my_user_id);
            let (delivery_status, is_local_echo, send_error) = resolve_sdk_delivery_state(
                has_event_id,
                item.send_state(),
                is_own,
                is_read_by_other,
            );
            Some(ChatMessageDto {
                id: event_id,
                room_id: room_id.to_string(),
                sender_id,
                sender_name,
                body,
                timestamp_ms: item.timestamp().0.into(),
                is_own,
                is_read_by_other,
                is_notice: false,
                is_edited: false,
                reply_to_event_id: None,
                media_kind: None,
                media_filename: None,
                media_source_json: None,
                reactions: map_reactions_by_key(item.reactions(), my_user_id),
                forwarded_from_sender: None,
                forwarded_from_room: None,
                read_receipts: Vec::new(),
                call_id: Some(call.call_id.clone()),
                call_kind: Some(call.call_kind.clone()),
                call_video: Some(call.call_video),
                call_duration_ms: call.call_duration_ms,
                system_event_kind: None,
                system_target_event_id: None,
                delivery_status,
                is_local_echo,
                send_error,
                media_width: None,
                media_height: None,
                media_blurhash: None,
                media_duration_ms: None,
                is_voice_message: None,
                voice_waveform: None,
                formatted_body: None,
                poll_json: None,
                is_silent: None,
                location_geo_uri: None,
                contact_card_json: None,
            })
        }
        TimelineItemContent::MembershipChange(mc) => {
            let (kind, body) = classify_sdk_membership_change(
                mc.change(),
                mc.user_id().as_str(),
                mc.display_name().as_deref(),
                member_profiles,
            )?;
            let sender_name = resolve_sdk_sender_display_name(
                &sender_id,
                member_profiles,
                sdk_profile_display_name,
            );
            let (delivery_status, is_local_echo, send_error) =
                resolve_sdk_delivery_state(has_event_id, item.send_state(), is_own, false);
            Some(ChatMessageDto {
                id: event_id,
                room_id: room_id.to_string(),
                sender_id,
                sender_name,
                body,
                timestamp_ms: item.timestamp().0.into(),
                is_own,
                is_read_by_other: false,
                is_notice: true,
                is_edited: false,
                reply_to_event_id: None,
                media_kind: None,
                media_filename: None,
                media_source_json: None,
                reactions: Vec::new(),
                forwarded_from_sender: None,
                forwarded_from_room: None,
                read_receipts: Vec::new(),
                call_id: None,
                call_kind: None,
                call_video: None,
                call_duration_ms: None,
                system_event_kind: Some(kind.to_string()),
                system_target_event_id: None,
                delivery_status,
                is_local_echo,
                send_error,
                media_width: None,
                media_height: None,
                media_blurhash: None,
                media_duration_ms: None,
                is_voice_message: None,
                voice_waveform: None,
                formatted_body: None,
                poll_json: None,
                is_silent: None,
                location_geo_uri: None,
                contact_card_json: None,
            })
        }
        TimelineItemContent::OtherState(other) => {
            let sender_name = resolve_sdk_sender_display_name(
                &sender_id,
                member_profiles,
                sdk_profile_display_name,
            );
            let (kind, body, target_id) = match other.content() {
                AnyOtherStateEventContentChange::RoomPinnedEvents(change) => {
                    let (k, target) = match change {
                        StateEventContentChange::Original {
                            content,
                            prev_content,
                        } => {
                            let current_pinned: Vec<String> =
                                content.pinned.iter().map(|e| e.to_string()).collect();
                            let prev_pinned: Option<Vec<String>> = prev_content
                                .as_ref()
                                .and_then(|pc| pc.pinned.as_ref())
                                .map(|list| list.iter().map(|e| e.to_string()).collect());
                            classify_pinned_events_change(&current_pinned, prev_pinned.as_deref())
                        }
                        StateEventContentChange::Redacted(_) => {
                            let k = match RoomPinnedEventsChange::from(change) {
                                RoomPinnedEventsChange::Added => "pinned_added",
                                RoomPinnedEventsChange::Removed => "pinned_removed",
                                RoomPinnedEventsChange::Changed => "pinned_changed",
                            };
                            (k, None)
                        }
                    };
                    let b = format_pin_notice_body(&sender_name, k);
                    (k, b, target)
                }
                other_content => {
                    let (k, b) = classify_sdk_other_state_lifecycle(other_content)?;
                    (k, b, None)
                }
            };
            let (delivery_status, is_local_echo, send_error) =
                resolve_sdk_delivery_state(has_event_id, item.send_state(), is_own, false);
            Some(ChatMessageDto {
                id: event_id,
                room_id: room_id.to_string(),
                sender_id,
                sender_name,
                body,
                timestamp_ms: item.timestamp().0.into(),
                is_own,
                is_read_by_other: false,
                is_notice: true,
                is_edited: false,
                reply_to_event_id: None,
                media_kind: None,
                media_filename: None,
                media_source_json: None,
                reactions: Vec::new(),
                forwarded_from_sender: None,
                forwarded_from_room: None,
                read_receipts: Vec::new(),
                call_id: None,
                call_kind: None,
                call_video: None,
                call_duration_ms: None,
                system_event_kind: Some(kind.to_string()),
                system_target_event_id: target_id,
                delivery_status,
                is_local_echo,
                send_error,
                media_width: None,
                media_height: None,
                media_blurhash: None,
                media_duration_ms: None,
                is_voice_message: None,
                voice_waveform: None,
                formatted_body: None,
                poll_json: None,
                is_silent: None,
                location_geo_uri: None,
                contact_card_json: None,
            })
        }
        _ => None,
    }
}

async fn get_or_build_timeline(
    room: &Room,
    room_id: &str,
    user_id: &str,
    epoch: u64,
) -> Result<Arc<Timeline>> {
    if let Some(existing) = engine::cached_timeline(user_id, epoch, room_id) {
        return Ok(existing);
    }
    let timeline = TimelineBuilder::new(room)
        .track_read_marker_and_receipts(TimelineReadReceiptTracking::AllEvents)
        .build()
        .await
        .context("failed to build matrix-sdk-ui Timeline")?;
    let timeline = Arc::new(timeline);
    let _ = engine::insert_timeline(user_id, epoch, room_id, timeline.clone());
    Ok(timeline)
}

/// Preserves the canonical Matrix DAG / sync order emitted by `matrix-sdk-ui`'s
/// `Timeline` instead of re-sorting by `origin_server_ts` (which breaks causal
/// ordering under federated clock skew), trimming oldest entries from the front
/// when the slice exceeds `target_limit`.
pub(crate) fn finalize_sdk_timeline_messages(
    mut msgs: Vec<ChatMessageDto>,
    target_limit: usize,
) -> Vec<ChatMessageDto> {
    if msgs.len() > target_limit {
        let excess = msgs.len() - target_limit;
        msgs.drain(0..excess);
    }
    msgs
}

pub(crate) async fn load_sdk_timeline_messages(
    room_id: String,
    limit: u32,
) -> Result<Vec<ChatMessageDto>> {
    let (client, _, user_id, epoch) = engine::current_client_with_account()?;
    let owned_id: OwnedRoomId = room_id.parse().context("invalid room_id")?;
    let room = client
        .get_room(&owned_id)
        .ok_or_else(|| anyhow!("room not found: {owned_id}"))?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let target_limit = normalize_timeline_limit(limit);

    let timeline = get_or_build_timeline(&room, &room_id, &user_id, epoch).await?;

    // Backfill at most 2 bounded pages when the live event cache has fewer items than requested.
    let mut items = timeline.items().await;
    let mut backfills = 0usize;
    loop {
        let event_count = items.iter().filter(|it| it.as_event().is_some()).count();
        if event_count >= target_limit || backfills >= 2 {
            break;
        }
        let remaining = target_limit.saturating_sub(event_count);
        let batch = clamp_pagination_limit((remaining as u32).min(SDK_AUTO_BACKFILL_BATCH_LIMIT));
        match timeline.paginate_backwards(batch).await {
            Ok(reached_start) => {
                items = timeline.items().await;
                if reached_start {
                    break;
                }
            }
            Err(_) => break,
        }
        backfills += 1;
    }

    let (member_profiles, mut member_watermarks) =
        load_member_receipts_and_profiles(&room, &my_user_id).await;

    // Gather raw cached room events (zero network) for call answer/hangup/reject correlation.
    let mut call_raw_jsons: Vec<String> = Vec::new();
    let client = room.client();
    if let Some(event_cache) = client.event_cache() {
        if let Ok((room_event_cache, _drop_handles)) = event_cache.room(room.room_id()).await {
            if let Ok(cached_events) = room_event_cache.events().await {
                for ev in cached_events {
                    let raw_str = ev.raw().json().get();
                    if raw_str.contains("m.call.") {
                        call_raw_jsons.push(raw_str.to_string());
                    }
                }
            }
        }
    }
    for item in items.iter() {
        if let Some(event_item) = item.as_event() {
            if matches!(event_item.content(), TimelineItemContent::CallInvite) {
                if let Some(orig) = event_item.original_json() {
                    call_raw_jsons.push(orig.json().get().to_string());
                }
            }
        }
    }
    let now_ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    let call_raw_refs: Vec<&str> = call_raw_jsons.iter().map(String::as_str).collect();
    let correlated_calls = correlate_call_timeline_events(&call_raw_refs, &my_user_id, now_ms);

    let mut msgs: Vec<ChatMessageDto> = Vec::new();
    let mut ordered_event_ids: Vec<String> = Vec::new();
    let mut seen_order_ids: HashSet<String> = HashSet::new();
    let mut seen_ids: HashSet<String> = HashSet::new();
    let mut exact_event_receipts: HashMap<String, HashMap<String, Option<i64>>> = HashMap::new();
    for item in items.iter() {
        let Some(event_item) = item.as_event() else {
            continue;
        };
        if let Some(ev_id) = event_item.event_id() {
            let ev_id_str = ev_id.to_string();
            if seen_order_ids.insert(ev_id_str.clone()) {
                ordered_event_ids.push(ev_id_str.clone());
            }
            for (uid, receipt) in event_item.read_receipts() {
                let uid_str = uid.to_string();
                if uid_str == my_user_id {
                    continue;
                }
                let ts_opt = receipt.ts.map(|t| i64::from(t.0));
                exact_event_receipts
                    .entry(ev_id_str.clone())
                    .or_default()
                    .entry(uid_str.clone())
                    .and_modify(|existing| {
                        if ts_opt.is_some() {
                            *existing = ts_opt;
                        }
                    })
                    .or_insert(ts_opt);
                let profile = member_profiles.get(&uid_str);
                member_watermarks.push(MemberReadWatermark {
                    user_id: uid_str.clone(),
                    display_name: profile
                        .map(|p| p.display_name.clone())
                        .unwrap_or_else(|| sender_display_fallback(&uid_str)),
                    avatar_url: profile.and_then(|p| p.avatar_url.clone()),
                    event_id: ev_id_str.clone(),
                    timestamp_ms: ts_opt,
                });
            }
        }
        let Some(dto) = map_event_timeline_item(
            event_item,
            &room_id,
            &my_user_id,
            &member_profiles,
            &correlated_calls,
        ) else {
            continue;
        };
        if seen_ids.insert(dto.id.clone()) {
            msgs.push(dto);
        }
    }

    msgs = finalize_sdk_timeline_messages(msgs, target_limit);

    apply_per_user_read_receipts_in_order(
        &mut msgs,
        &ordered_event_ids,
        &member_watermarks,
        &exact_event_receipts,
        &member_profiles,
    );

    let _ = crate::search_index::index_chat_messages_for_client(
        &client,
        &user_id,
        &room_id,
        &msgs,
    )
    .await;

    Ok(msgs)
}

pub(crate) async fn latest_cached_event_id(room_id: &str) -> Option<String> {
    let (_, _, user_id, epoch) = engine::current_client_with_account().ok()?;
    let timeline = engine::cached_timeline(&user_id, epoch, room_id)?;
    let items = timeline.items().await;
    items
        .iter()
        .rev()
        .filter_map(|item| item.as_event().and_then(|ev| ev.event_id()))
        .map(|id| id.to_string())
        .next()
}

pub(crate) async fn paginate_sdk_timeline_backwards(room_id: String, limit: u32) -> Result<bool> {
    let (client, _, user_id, epoch) = engine::current_client_with_account()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let timeline = get_or_build_timeline(&room, &room_id, &user_id, epoch).await?;
    timeline
        .paginate_backwards(clamp_pagination_limit(limit))
        .await
        .context("failed to paginate SDK timeline backwards")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sdk_timeline_toggle_defaults_true_and_flips() {
        let original = get_use_sdk_timeline();
        // Default must be true before any toggle call.
        assert!(original);

        set_use_sdk_timeline(false);
        assert!(!get_use_sdk_timeline());

        set_use_sdk_timeline(true);
        assert!(get_use_sdk_timeline());
    }

    #[test]
    fn clamp_pagination_limit_bounds_u16() {
        assert_eq!(clamp_pagination_limit(0), 1);
        assert_eq!(clamp_pagination_limit(80), 80);
        assert_eq!(clamp_pagination_limit(u32::MAX), u16::MAX);
    }

    #[test]
    fn extract_forwarded_meta_reads_brisk_extension() {
        let json = r#"{
            "content": {
                "msgtype": "m.text",
                "body": "hello",
                "io.github.mirhajian.brisk.forwarded": {
                    "from_sender": "@alice:example.com",
                    "from_room": "General"
                }
            }
        }"#;
        let (sender, room) = extract_forwarded_meta_from_json(json);
        assert_eq!(sender.as_deref(), Some("@alice:example.com"));
        assert_eq!(room.as_deref(), Some("General"));

        let plain = r#"{"content":{"msgtype":"m.text","body":"plain"}}"#;
        assert_eq!(extract_forwarded_meta_from_json(plain), (None, None));
    }

    #[test]
    fn edit_sender_allowed_rejects_cross_sender_spoof() {
        let alice_edit = r#"{"sender":"@alice:example.com","content":{"body":"legit"}}"#;
        let mallory_edit = r#"{"sender":"@mallory:example.com","content":{"body":"spoof"}}"#;

        assert!(is_edit_sender_allowed("@alice:example.com", alice_edit));
        assert!(!is_edit_sender_allowed("@alice:example.com", mallory_edit));
        assert!(!is_edit_sender_allowed("@alice:example.com", "not-json"));
    }

    #[test]
    fn sender_display_fallback_strips_sigil_and_domain() {
        assert_eq!(sender_display_fallback("@bob:matrix.org"), "bob");
        assert_eq!(sender_display_fallback("plain"), "plain");
    }

    fn sample_dto(id: &str, timestamp_ms: i64, reply_to: Option<&str>) -> ChatMessageDto {
        ChatMessageDto {
            id: id.to_string(),
            room_id: "!room:example.org".to_string(),
            sender_id: "@alice:example.org".to_string(),
            sender_name: "alice".to_string(),
            body: format!("body-{id}"),
            timestamp_ms,
            is_own: false,
            is_read_by_other: false,
            is_notice: false,
            is_edited: false,
            reply_to_event_id: reply_to.map(str::to_string),
            media_kind: None,
            media_filename: None,
            media_source_json: None,
            reactions: Vec::new(),
            forwarded_from_sender: None,
            forwarded_from_room: None,
            read_receipts: Vec::new(),
            call_id: None,
            call_kind: None,
            call_video: None,
            call_duration_ms: None,
            system_event_kind: None,
            system_target_event_id: None,
            delivery_status: Some("sent".to_string()),
            is_local_echo: false,
            send_error: None,
            media_width: None,
            media_height: None,
            media_blurhash: None,
            media_duration_ms: None,
            is_voice_message: None,
            voice_waveform: None,
            formatted_body: None,
            poll_json: None,
            is_silent: None,
            location_geo_uri: None,
            contact_card_json: None,
        }
    }

    #[test]
    fn bug_a2_01_resolve_sdk_delivery_state_maps_local_echoes_and_remote_events() {
        // Pending local echo (event_id: None, send_state: NotSentYet) -> "sending", is_local_echo: true
        let pending = EventSendState::NotSentYet { progress: None };
        let (status, is_local, err) =
            resolve_sdk_delivery_state(false, Some(&pending), true, false);
        assert_eq!(status.as_deref(), Some("sending"));
        assert!(is_local);
        assert!(err.is_none());

        // Failed local echo (permanent) -> "failed", is_local_echo: true, send_error present
        let failed_perm = EventSendState::SendingFailed {
            error: Arc::new(matrix_sdk::Error::Io(std::io::Error::other("forbidden"))),
            is_recoverable: false,
        };
        let (status, is_local, err) =
            resolve_sdk_delivery_state(false, Some(&failed_perm), true, false);
        assert_eq!(status.as_deref(), Some("failed"));
        assert!(is_local);
        assert!(err.as_deref().unwrap_or_default().contains("forbidden"));

        // Failed local echo (recoverable / offline) -> "failed", is_local_echo: true
        let failed_rec = EventSendState::SendingFailed {
            error: Arc::new(matrix_sdk::Error::Io(std::io::Error::other("offline"))),
            is_recoverable: true,
        };
        let (status, is_local, err) =
            resolve_sdk_delivery_state(false, Some(&failed_rec), true, false);
        assert_eq!(status.as_deref(), Some("failed"));
        assert!(is_local);
        assert!(err.as_deref().unwrap_or_default().contains("offline"));

        // Sent local echo with real $event_id -> "sent", is_local_echo: false
        let sent_ev: matrix_sdk::ruma::OwnedEventId = "$confirmed1:example.org".try_into().unwrap();
        let sent = EventSendState::Sent { event_id: sent_ev };
        let (status, is_local, err) =
            resolve_sdk_delivery_state(true, Some(&sent), true, false);
        assert_eq!(status.as_deref(), Some("sent"));
        assert!(!is_local);
        assert!(err.is_none());

        // Remote confirmed event (own, read by other) -> "read", is_local_echo: false
        let (status, is_local, err) = resolve_sdk_delivery_state(true, None, true, true);
        assert_eq!(status.as_deref(), Some("read"));
        assert!(!is_local);
        assert!(err.is_none());

        // Defensive fallback: missing event_id even without send_state must never report "sent"
        let (status, is_local, err) = resolve_sdk_delivery_state(false, None, true, false);
        assert_eq!(status.as_deref(), Some("sending"));
        assert!(is_local);
        assert!(err.is_none());
    }

    #[test]
    fn bug_a2_11_preserves_canonical_sdk_dag_order_under_clock_skew() {
        // SDK Timeline delivers events in canonical Matrix DAG / sync order:
        // parent ($parent, ts=2000) -> reply ($reply, ts=1000 due to federated clock skew)
        // -> call invite ($call, ts=1500) -> follow-up ($followup, ts=1800).
        let mut call_dto = sample_dto("$call", 1500, None);
        call_dto.call_id = Some("call-1".to_string());
        call_dto.call_kind = Some("missed".to_string());

        let input = vec![
            sample_dto("$parent", 2000, None),
            sample_dto("$reply", 1000, Some("$parent")),
            call_dto,
            sample_dto("$followup", 1800, None),
        ];

        let preserved = finalize_sdk_timeline_messages(input.clone(), 50);
        let ids: Vec<&str> = preserved.iter().map(|m| m.id.as_str()).collect();
        assert_eq!(
            ids,
            vec!["$parent", "$reply", "$call", "$followup"],
            "SDK DAG order must not be re-sorted by origin_server_ts"
        );

        let trimmed = finalize_sdk_timeline_messages(input, 2);
        let trimmed_ids: Vec<&str> = trimmed.iter().map(|m| m.id.as_str()).collect();
        assert_eq!(
            trimmed_ids,
            vec!["$call", "$followup"],
            "Trimming to target_limit must drop oldest DAG items from the front"
        );
    }

    #[test]
    fn bug_a2_02_timeline_limit_and_finalize_allow_beyond_500() {
        assert_eq!(normalize_timeline_limit(0), 1);
        assert_eq!(normalize_timeline_limit(120), 120);
        assert_eq!(normalize_timeline_limit(650), 650);
        assert_eq!(normalize_timeline_limit(2_000), 2_000);
        assert_eq!(
            normalize_timeline_limit(u32::MAX),
            MAX_TIMELINE_WINDOW_LIMIT as usize
        );

        let msgs: Vec<ChatMessageDto> = (1..=650)
            .map(|i| sample_dto(&format!("$ev_{i}"), 1_000 + i as i64, None))
            .collect();
        let target = normalize_timeline_limit(650);
        let preserved = finalize_sdk_timeline_messages(msgs, target);
        assert_eq!(preserved.len(), 650);
        assert_eq!(preserved.first().unwrap().id, "$ev_1");
        assert_eq!(preserved.last().unwrap().id, "$ev_650");
    }

    #[test]
    fn bug_a2_23_resolves_member_display_name_instead_of_localpart() {
        let mut profiles = HashMap::new();
        profiles.insert(
            "@sara:example.org".to_string(),
            MemberProfileInfo {
                user_id: "@sara:example.org".to_string(),
                display_name: "Sara Ahmadi".to_string(),
                avatar_url: None,
            },
        );

        // Normal message sender present in room member profiles must resolve to display name.
        assert_eq!(
            resolve_sdk_sender_display_name("@sara:example.org", &profiles, None),
            "Sara Ahmadi"
        );

        // Member missing from member_profiles falls back to SDK profile display name.
        assert_eq!(
            resolve_sdk_sender_display_name("@ali:example.org", &profiles, Some("Ali Rezaei")),
            "Ali Rezaei"
        );

        // Neither member_profiles nor SDK profile available -> localpart fallback.
        assert_eq!(
            resolve_sdk_sender_display_name("@guest:example.org", &profiles, None),
            "guest"
        );

        // Forwarded sender stored as MXID resolves via member_profiles; plain names stay intact.
        assert_eq!(
            resolve_forwarded_sender_display_name(
                Some("@sara:example.org".to_string()),
                &profiles,
            )
            .as_deref(),
            Some("Sara Ahmadi")
        );
        assert_eq!(
            resolve_forwarded_sender_display_name(Some("Bob".to_string()), &profiles).as_deref(),
            Some("Bob")
        );
        assert_eq!(
            resolve_forwarded_sender_display_name(None, &profiles),
            None
        );
    }

    #[test]
    fn reaction_count_dto_captures_unique_sorted_senders_sdk() {
        use matrix_sdk::ruma::{MilliSecondsSinceUnixEpoch, OwnedUserId, uint};
        use matrix_sdk_ui::timeline::ReactionInfo;

        let alice: OwnedUserId = "@alice:example.org".try_into().unwrap();
        let bob: OwnedUserId = "@bob:example.org".try_into().unwrap();
        let charlie: OwnedUserId = "@charlie:example.org".try_into().unwrap();

        let mut reactions = ReactionsByKeyBySender::default();
        let thumbs = reactions.entry("👍".to_string()).or_default();
        thumbs.insert(
            charlie.clone(),
            ReactionInfo {
                timestamp: MilliSecondsSinceUnixEpoch(uint!(1000)),
                send_state: None,
            },
        );
        thumbs.insert(
            alice.clone(),
            ReactionInfo {
                timestamp: MilliSecondsSinceUnixEpoch(uint!(1001)),
                send_state: None,
            },
        );
        let fire = reactions.entry("🔥".to_string()).or_default();
        fire.insert(
            bob.clone(),
            ReactionInfo {
                timestamp: MilliSecondsSinceUnixEpoch(uint!(1002)),
                send_state: None,
            },
        );

        let mapped = map_reactions_by_key(&reactions, "@alice:example.org");
        assert_eq!(mapped.len(), 2);
        assert_eq!(mapped[0].key, "👍");
        assert_eq!(mapped[0].count, 2);
        assert!(mapped[0].reacted_by_me);
        assert_eq!(
            mapped[0].senders,
            vec!["@alice:example.org".to_string(), "@charlie:example.org".to_string()]
        );
        assert_eq!(mapped[1].key, "🔥");
        assert_eq!(mapped[1].count, 1);
        assert!(!mapped[1].reacted_by_me);
        assert_eq!(mapped[1].senders, vec!["@bob:example.org".to_string()]);
    }

    #[test]
    fn stage_d_16_sdk_room_lifecycle_notices_map_all_five_kinds() {
        use matrix_sdk::ruma::events::room::avatar::RoomAvatarEventContent;
        use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
        use matrix_sdk::ruma::events::room::name::RoomNameEventContent;
        use matrix_sdk::ruma::events::room::topic::RoomTopicEventContent;

        let mut profiles = HashMap::new();
        profiles.insert(
            "@bob:example.org".to_string(),
            MemberProfileInfo {
                user_id: "@bob:example.org".to_string(),
                display_name: "Bob".to_string(),
                avatar_url: None,
            },
        );

        // 1. member_joined (Joined & InvitationAccepted)
        assert_eq!(
            classify_sdk_membership_change(
                Some(MembershipChange::Joined),
                "@alice:example.org",
                Some("Alice"),
                &profiles,
            ),
            Some(("member_joined", "Alice".to_string()))
        );
        assert_eq!(
            classify_sdk_membership_change(
                Some(MembershipChange::InvitationAccepted),
                "@bob:example.org",
                None,
                &profiles,
            ),
            Some(("member_joined", "Bob".to_string()))
        );

        // 2. member_left (Left & Kicked)
        assert_eq!(
            classify_sdk_membership_change(
                Some(MembershipChange::Left),
                "@bob:example.org",
                None,
                &profiles,
            ),
            Some(("member_left", "Bob".to_string()))
        );
        assert_eq!(
            classify_sdk_membership_change(
                Some(MembershipChange::Kicked),
                "@carol:example.org",
                None,
                &profiles,
            ),
            Some(("member_left", "carol".to_string()))
        );

        // Non-join/leave membership changes are ignored.
        assert_eq!(
            classify_sdk_membership_change(
                Some(MembershipChange::Invited),
                "@dave:example.org",
                None,
                &profiles,
            ),
            None
        );
        assert_eq!(
            classify_sdk_membership_change(None, "@dave:example.org", None, &profiles),
            None
        );

        // 3. room_renamed
        let rename = AnyOtherStateEventContentChange::RoomName(StateEventContentChange::Original {
            content: RoomNameEventContent::new("  Core Team  ".to_string()),
            prev_content: None,
        });
        assert_eq!(
            classify_sdk_other_state_lifecycle(&rename),
            Some(("room_renamed", "Core Team".to_string()))
        );

        // 4. room_avatar_changed
        let avatar =
            AnyOtherStateEventContentChange::RoomAvatar(StateEventContentChange::Original {
                content: RoomAvatarEventContent::new(),
                prev_content: None,
            });
        assert_eq!(
            classify_sdk_other_state_lifecycle(&avatar),
            Some(("room_avatar_changed", String::new()))
        );

        // 5. room_encryption_enabled
        let encryption =
            AnyOtherStateEventContentChange::RoomEncryption(StateEventContentChange::Original {
                content: RoomEncryptionEventContent::with_recommended_defaults(),
                prev_content: None,
            });
        assert_eq!(
            classify_sdk_other_state_lifecycle(&encryption),
            Some(("room_encryption_enabled", String::new()))
        );

        // Unrelated state events (e.g., topic) remain ignored.
        let topic = AnyOtherStateEventContentChange::RoomTopic(StateEventContentChange::Original {
            content: RoomTopicEventContent::new("hello".to_string()),
            prev_content: None,
        });
        assert_eq!(classify_sdk_other_state_lifecycle(&topic), None);
    }
}
