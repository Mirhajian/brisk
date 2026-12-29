use std::collections::HashSet;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::ruma::events::receipt::ReceiptThread;
use matrix_sdk::ruma::events::room::message::MessageType;
use matrix_sdk::ruma::{OwnedRoomId, RoomId};
use matrix_sdk::{Room, RoomMemberships};
use matrix_sdk_ui::timeline::{
    EventTimelineItem, MsgLikeKind, ReactionsByKeyBySender, Timeline, TimelineBuilder,
    TimelineItemContent,
};

use crate::engine;

use super::matrix_api::{ChatMessageDto, ReactionCountDto};

static USE_SDK_TIMELINE: AtomicBool = AtomicBool::new(true);

pub fn set_use_sdk_timeline(enabled: bool) {
    USE_SDK_TIMELINE.store(enabled, Ordering::SeqCst);
}

pub fn get_use_sdk_timeline() -> bool {
    USE_SDK_TIMELINE.load(Ordering::SeqCst)
}

pub(crate) fn clamp_pagination_limit(limit: u32) -> u16 {
    limit.clamp(1, u16::MAX as u32) as u16
}

pub(crate) fn sender_display_fallback(sender_id: &str) -> String {
    sender_id
        .split(':')
        .next()
        .unwrap_or(sender_id)
        .trim_start_matches('@')
        .to_string()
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

fn extract_msg_fields_ui(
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

fn map_reactions_by_key(
    reactions: &ReactionsByKeyBySender,
    my_user_id: &str,
) -> Vec<ReactionCountDto> {
    let mut list: Vec<ReactionCountDto> = reactions
        .iter()
        .map(|(key, by_sender)| ReactionCountDto {
            key: key.clone(),
            count: by_sender.len() as u32,
            reacted_by_me: by_sender.keys().any(|u| u.as_str() == my_user_id),
        })
        .collect();
    list.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.key.cmp(&b.key)));
    list
}

fn map_event_timeline_item(
    item: &EventTimelineItem,
    room_id: &str,
    my_user_id: &str,
) -> Option<ChatMessageDto> {
    let content = match item.content() {
        TimelineItemContent::MsgLike(m) => m,
        _ => return None,
    };

    let event_id = item
        .event_id()
        .map(|id| id.to_string())
        .or_else(|| item.transaction_id().map(|t| t.to_string()))?;

    let sender_id = item.sender().to_string();
    let sender_name = sender_display_fallback(&sender_id);
    let reply_to_event_id = content.in_reply_to.as_ref().map(|r| r.event_id.to_string());
    let (forwarded_from_sender, forwarded_from_room) = item
        .original_json()
        .map(|raw| extract_forwarded_meta_from_json(raw.json().get()))
        .unwrap_or((None, None));

    let (mut body, is_notice, mut is_edited, media_kind, media_filename, media_source_json) =
        match &content.kind {
            MsgLikeKind::Message(msg) => {
                let (b, notice, mk, mf, ms) = extract_msg_fields_ui(msg.msgtype());
                (b, notice, msg.is_edited(), mk, mf, ms)
            }
            MsgLikeKind::UnableToDecrypt(_) => (
                "Encrypted message (key unavailable on this device)".to_string(),
                true,
                false,
                None,
                None,
                None,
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
                    body = orig_body;
                }
                is_edited = false;
            }
        }
    }

    let is_own = item.is_own() || sender_id == my_user_id;
    let is_read_by_other =
        is_own && item.read_receipts().keys().any(|u| u.as_str() != my_user_id);

    Some(ChatMessageDto {
        id: event_id,
        room_id: room_id.to_string(),
        sender_id,
        sender_name,
        body,
        timestamp_ms: item.timestamp().0.into(),
        is_own,
        is_read_by_other,
        is_notice,
        is_edited,
        reply_to_event_id,
        media_kind,
        media_filename,
        media_source_json,
        reactions: map_reactions_by_key(item.reactions(), my_user_id),
        forwarded_from_sender,
        forwarded_from_room,
    })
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
        .build()
        .await
        .context("failed to build matrix-sdk-ui Timeline")?;
    let timeline = Arc::new(timeline);
    let _ = engine::insert_timeline(user_id, epoch, room_id, timeline.clone());
    Ok(timeline)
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
    let target_limit = limit.clamp(1, 500) as usize;

    let timeline = get_or_build_timeline(&room, &room_id, &user_id, epoch).await?;

    // Backfill at most 2 pages when the live event cache has fewer items than requested.
    let mut items = timeline.items().await;
    let mut backfills = 0usize;
    while items.iter().filter(|it| it.as_event().is_some()).count() < target_limit && backfills < 2 {
        match timeline
            .paginate_backwards(clamp_pagination_limit(target_limit as u32))
            .await
        {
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

    let mut msgs: Vec<ChatMessageDto> = Vec::new();
    let mut ordered_event_ids: Vec<String> = Vec::new();
    let mut seen_order_ids: HashSet<String> = HashSet::new();
    let mut seen_ids: HashSet<String> = HashSet::new();
    let mut read_event_ids: HashSet<String> = HashSet::new();
    for item in items.iter() {
        let Some(event_item) = item.as_event() else {
            continue;
        };
        if let Some(ev_id) = event_item.event_id() {
            let ev_id_str = ev_id.to_string();
            if seen_order_ids.insert(ev_id_str.clone()) {
                ordered_event_ids.push(ev_id_str.clone());
            }
            if event_item
                .read_receipts()
                .keys()
                .any(|u| u.as_str() != my_user_id)
            {
                read_event_ids.insert(ev_id_str);
            }
        }
        let Some(dto) = map_event_timeline_item(event_item, &room_id, &my_user_id) else {
            continue;
        };
        if seen_ids.insert(dto.id.clone()) {
            msgs.push(dto);
        }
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

    // Apply event-order read-receipt watermark (BUG-004: never compare receipt.ts).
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

    super::timeline::apply_read_receipts_in_order(&mut msgs, &ordered_event_ids, &read_event_ids);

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
}
