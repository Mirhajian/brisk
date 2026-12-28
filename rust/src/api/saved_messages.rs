use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::api::client::config::get_room_account_data;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::{
    AnyGlobalAccountDataEventContent, AnyInitialStateEvent, AnyRoomAccountDataEventContent,
    GlobalAccountDataEventType, InitialStateEvent, RoomAccountDataEventType, StateEventType,
};
use matrix_sdk::ruma::serde::Raw;
use matrix_sdk::ruma::{OwnedEventId, OwnedRoomId, OwnedUserId, RoomId, UInt};
use matrix_sdk::{Client, EncryptionState, Room, RoomMemberships, RoomState};
use once_cell::sync::Lazy;

use crate::engine;

use super::matrix_api::SavedMessageTagsDto;

pub const SAVED_MESSAGES_EVENT_TYPE: &str = "im.brisk.saved_messages";
pub const SAVED_TAGS_EVENT_TYPE: &str = "im.brisk.saved_tags";
pub const SAVED_TAGS_HEAD_EVENT_TYPE: &str = "im.brisk.saved_tags_head";
pub const SAVED_MESSAGES_ROOM_NAME: &str = "Saved Messages";
const SAVED_MESSAGES_SCHEMA_VERSION: u32 = 1;
const SAVED_TAGS_SCHEMA_VERSION: u32 = 2;
const SAVED_TAGS_HEAD_SCHEMA_VERSION: u32 = 1;
const MAX_SAVED_TAGS_PER_MESSAGE: usize = 20;
const MAX_SAVED_TAG_CHARS: usize = 48;
/// Soft cap for serialized v2 snapshot payload so events remain well under
/// Matrix's 65 KiB event size limit even after Megolm JSON wrapping.
const MAX_SNAPSHOT_JSON_BYTES: usize = 36_000;
/// Maximum chained `prev_snapshot_event_id` hops to walk on read.
const MAX_SNAPSHOT_CHAIN_HOPS: usize = 20;
/// Recent tail scan alongside the `im.brisk.saved_tags_head` pointer to pick
/// up any concurrent tag edit whose account-data write raced.
const RECENT_TAIL_SCAN_LIMIT: u32 = 32;
/// Safety bound for the one-time legacy fallback scan when no head pointer
/// exists yet (removes the old 400-event truncation completely).
const LEGACY_FULL_HISTORY_MAX_SCAN: usize = 20_000;

#[derive(Clone, Debug, PartialEq, Eq)]
struct TagRecord {
    tags: Vec<String>,
    updated_at_ms: i64,
    event_id: String,
}

static SAVED_TAGS_CACHE: Lazy<Mutex<HashMap<(String, String), HashMap<String, TagRecord>>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

fn get_cached_tags(user_id: &str, room_id: &str) -> Option<HashMap<String, TagRecord>> {
    SAVED_TAGS_CACHE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&(user_id.to_string(), room_id.to_string()))
        .cloned()
}

fn set_cached_tags(user_id: &str, room_id: &str, map: HashMap<String, TagRecord>) {
    SAVED_TAGS_CACHE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert((user_id.to_string(), room_id.to_string()), map);
}

static SAVED_ROOM_LOCKS: Lazy<Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

static SAVED_ROOM_CACHE: Lazy<Mutex<HashMap<String, String>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

fn get_cached_room_id(user_id: &str) -> Option<String> {
    SAVED_ROOM_CACHE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(user_id)
        .cloned()
}

fn set_cached_room_id(user_id: &str, room_id: &str) {
    SAVED_ROOM_CACHE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(user_id.to_string(), room_id.to_string());
}

pub(crate) fn clear_cached_room_id(user_id: &str) {
    SAVED_ROOM_CACHE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .remove(user_id);
    SAVED_TAGS_CACHE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .retain(|(uid, _), _| uid != user_id);
}

fn lock_for_user(user_id: &str) -> Arc<tokio::sync::Mutex<()>> {
    let mut map = SAVED_ROOM_LOCKS
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    map.entry(user_id.to_string())
        .or_insert_with(|| Arc::new(tokio::sync::Mutex::new(())))
        .clone()
}

pub(crate) fn parse_saved_messages_room_id(json: &str) -> Option<String> {
    let val: serde_json::Value = serde_json::from_str(json).ok()?;
    let room_id = val.get("room_id")?.as_str()?.trim();
    if room_id.starts_with('!') && room_id.len() > 1 && room_id.parse::<OwnedRoomId>().is_ok() {
        Some(room_id.to_string())
    } else {
        None
    }
}

pub(crate) fn build_saved_messages_account_data_json(room_id: &str) -> String {
    serde_json::json!({
        "room_id": room_id,
        "version": SAVED_MESSAGES_SCHEMA_VERSION,
    })
    .to_string()
}

async fn read_account_data_room_id(client: &Client, prefer_network: bool) -> Option<String> {
    let ev_type = GlobalAccountDataEventType::from(SAVED_MESSAGES_EVENT_TYPE.to_owned());
    if prefer_network {
        if let Ok(Some(raw)) = client.account().fetch_account_data(ev_type.clone()).await {
            if let Some(id) = parse_saved_messages_room_id(raw.json().get()) {
                return Some(id);
            }
        }
    }
    if let Ok(Some(raw)) = client.account().account_data_raw(ev_type).await {
        return parse_saved_messages_room_id(raw.json().get());
    }
    None
}

async fn persist_account_data_room_id(client: &Client, room_id: &str) -> Result<()> {
    let ev_type = GlobalAccountDataEventType::from(SAVED_MESSAGES_EVENT_TYPE.to_owned());
    let raw_val = serde_json::value::RawValue::from_string(
        build_saved_messages_account_data_json(room_id),
    )
    .context("failed to serialize saved messages account data")?;
    let raw: Raw<AnyGlobalAccountDataEventContent> = Raw::from_json(raw_val);
    client
        .account()
        .set_account_data_raw(ev_type, raw)
        .await
        .context("failed to save saved messages room ID to account data")?;
    Ok(())
}

async fn is_room_encrypted(room: &Room) -> bool {
    if matches!(room.encryption_state(), EncryptionState::Encrypted) {
        return true;
    }
    matches!(
        room.get_state_event(StateEventType::RoomEncryption, "")
            .await,
        Ok(Some(_))
    )
}

async fn is_room_self_only(room: &Room, my_user_id: &OwnedUserId) -> bool {
    if room.joined_members_count() > 1 || room.invited_members_count() > 0 {
        return false;
    }
    let memberships = RoomMemberships::JOIN | RoomMemberships::INVITE;
    match room.members(memberships).await {
        Ok(members) => {
            if members.is_empty() || members.len() > 1 {
                return false;
            }
            members[0].user_id() == my_user_id
        }
        Err(_) => room.joined_members_count() == 1 && room.invited_members_count() == 0,
    }
}

async fn is_valid_saved_room(room: &Room, my_user_id: &OwnedUserId) -> bool {
    if room.state() != RoomState::Joined {
        return false;
    }
    if !is_room_encrypted(room).await {
        return false;
    }
    is_room_self_only(room, my_user_id).await
}

async fn is_remote_saved_room_valid(
    client: &Client,
    room_id: &RoomId,
    my_user_id: &OwnedUserId,
) -> Option<bool> {
    use matrix_sdk::ruma::api::client::membership::joined_members;
    use matrix_sdk::ruma::api::client::state::get_state_event_for_key;

    let members_req = joined_members::v3::Request::new(room_id.to_owned());
    let members_res = match client.send(members_req).await {
        Ok(r) => r,
        Err(err) => {
            if super::matrix_api::is_unsupported_or_forbidden_error(&err) {
                return Some(false);
            }
            return None;
        }
    };
    if members_res.joined.len() != 1 || !members_res.joined.contains_key(my_user_id) {
        return Some(false);
    }

    let enc_req = get_state_event_for_key::v3::Request::new(
        room_id.to_owned(),
        StateEventType::RoomEncryption,
        String::new(),
    );
    match client.send(enc_req).await {
        Ok(_) => Some(true),
        Err(err) => {
            if super::matrix_api::is_not_found_error(&err) {
                Some(false)
            } else {
                None
            }
        }
    }
}

async fn scan_existing_saved_room(client: &Client, my_user_id: &OwnedUserId) -> Option<String> {
    let marker_type = StateEventType::from(SAVED_MESSAGES_EVENT_TYPE.to_owned());
    let mut marked: Vec<String> = Vec::new();
    let mut named: Vec<String> = Vec::new();

    for room in client.joined_rooms() {
        if !is_valid_saved_room(&room, my_user_id).await {
            continue;
        }
        let has_marker = matches!(
            room.get_state_event(marker_type.clone(), "").await,
            Ok(Some(_))
        );
        if has_marker {
            marked.push(room.room_id().to_string());
        } else if room.name().as_deref() == Some(SAVED_MESSAGES_ROOM_NAME) {
            named.push(room.room_id().to_string());
        }
    }

    marked.sort();
    if let Some(best) = marked.into_iter().next() {
        return Some(best);
    }
    named.sort();
    named.into_iter().next()
}

async fn resolve_existing_saved_room(
    client: &Client,
    my_user_id: &OwnedUserId,
    prefer_network: bool,
) -> Option<String> {
    let candidates = [
        get_cached_room_id(my_user_id.as_str()),
        read_account_data_room_id(client, prefer_network).await,
    ];
    for rid_str in candidates.into_iter().flatten() {
        if let Ok(owned_id) = rid_str.parse::<OwnedRoomId>() {
            if let Some(room) = client.get_room(&owned_id) {
                if room.state() != RoomState::Joined {
                    continue;
                }
                if is_valid_saved_room(&room, my_user_id).await {
                    set_cached_room_id(my_user_id.as_str(), &rid_str);
                    return Some(rid_str);
                }
                // Immediately after create_room (before first /sync), local room
                // state may still report EncryptionState::Unknown or 0 members.
                // Confirm remotely before ever treating the room as invalid.
                let enc = room.encryption_state();
                if prefer_network && enc != EncryptionState::NotEncrypted {
                    match is_remote_saved_room_valid(client, &owned_id, my_user_id).await {
                        Some(true) | None => {
                            set_cached_room_id(my_user_id.as_str(), &rid_str);
                            return Some(rid_str);
                        }
                        Some(false) => {}
                    }
                } else if !prefer_network && enc != EncryptionState::NotEncrypted {
                    return Some(rid_str);
                }
            } else if prefer_network {
                // Fresh login before first /sync completed: verify on server so we
                // never create a duplicate Saved Messages room.
                match is_remote_saved_room_valid(client, &owned_id, my_user_id).await {
                    Some(true) | None => {
                        set_cached_room_id(my_user_id.as_str(), &rid_str);
                        return Some(rid_str);
                    }
                    Some(false) => {}
                }
            } else {
                return Some(rid_str);
            }
        }
    }

    if let Some(found) = scan_existing_saved_room(client, my_user_id).await {
        if prefer_network {
            let _ = persist_account_data_room_id(client, &found).await;
        }
        set_cached_room_id(my_user_id.as_str(), &found);
        return Some(found);
    }

    None
}

fn build_saved_messages_marker_initial_state() -> Result<Raw<AnyInitialStateEvent>> {
    let raw_val = serde_json::value::RawValue::from_string(
        serde_json::json!({
            "type": SAVED_MESSAGES_EVENT_TYPE,
            "state_key": "",
            "content": {},
        })
        .to_string(),
    )
    .context("failed to build saved messages marker state event")?;
    Ok(Raw::from_json(raw_val))
}

async fn create_saved_messages_room(client: &Client) -> Result<String> {
    let mut req = CreateRoomRequest::new();
    req.name = Some(SAVED_MESSAGES_ROOM_NAME.to_string());
    req.preset = Some(RoomPreset::PrivateChat);
    req.is_direct = false;
    req.invite = Vec::new();
    req.initial_state = vec![
        InitialStateEvent::with_empty_state_key(
            RoomEncryptionEventContent::with_recommended_defaults(),
        )
        .to_raw_any(),
        build_saved_messages_marker_initial_state()?,
    ];

    let room = client
        .create_room(req)
        .await
        .context("failed to create encrypted Saved Messages room")?;
    let id = room.room_id().to_string();
    persist_account_data_room_id(client, &id).await?;
    if let Some(uid) = client.user_id() {
        set_cached_room_id(uid.as_str(), &id);
    }
    engine::mark_room_dirty(&id);
    Ok(id)
}

pub(crate) async fn get_saved_messages_room_id_for_client(
    client: &Client,
) -> Result<Option<String>> {
    let my_user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Not authenticated"))?
        .to_owned();
    Ok(resolve_existing_saved_room(client, &my_user_id, false).await)
}

pub(crate) async fn ensure_saved_messages_room_for_client(client: &Client) -> Result<String> {
    let my_user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Not authenticated"))?
        .to_owned();
    let user_lock = lock_for_user(my_user_id.as_str());
    let _guard = user_lock.lock().await;

    if let Some(existing) = resolve_existing_saved_room(client, &my_user_id, true).await {
        engine::mark_room_dirty(&existing);
        return Ok(existing);
    }

    create_saved_messages_room(client).await
}

pub(crate) async fn get_saved_messages_room_id() -> Result<Option<String>> {
    let (client, _) = engine::current_client()?;
    get_saved_messages_room_id_for_client(&client).await
}

pub(crate) async fn ensure_saved_messages_room() -> Result<String> {
    let (client, _) = engine::current_client()?;
    ensure_saved_messages_room_for_client(&client).await
}

pub(crate) fn normalize_saved_tag(raw: &str) -> Option<String> {
    let mut cleaned = raw.trim();
    while let Some(rest) = cleaned.strip_prefix('#') {
        cleaned = rest.trim_start();
    }
    if cleaned.is_empty() {
        return None;
    }
    let lowered: String = cleaned
        .to_lowercase()
        .chars()
        .take(MAX_SAVED_TAG_CHARS)
        .collect();
    let final_tag = lowered.trim().to_string();
    if final_tag.is_empty() {
        None
    } else {
        Some(final_tag)
    }
}

pub(crate) fn normalize_saved_tags(tags: &[String]) -> Vec<String> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for raw in tags {
        if out.len() >= MAX_SAVED_TAGS_PER_MESSAGE {
            break;
        }
        if let Some(tag) = normalize_saved_tag(raw) {
            if seen.insert(tag.clone()) {
                out.push(tag);
            }
        }
    }
    out
}

pub(crate) fn parse_saved_tags_head_event_id(json: &str) -> Option<String> {
    let val: serde_json::Value = serde_json::from_str(json).ok()?;
    let content = val.get("content").unwrap_or(&val);
    let event_id = content.get("event_id")?.as_str()?.trim();
    if event_id.starts_with('$') && event_id.len() > 1 && event_id.parse::<OwnedEventId>().is_ok() {
        Some(event_id.to_string())
    } else {
        None
    }
}

pub(crate) fn build_saved_tags_head_json(event_id: &str) -> String {
    serde_json::json!({
        "version": SAVED_TAGS_HEAD_SCHEMA_VERSION,
        "event_id": event_id,
    })
    .to_string()
}

#[cfg(test)]
pub(crate) fn build_saved_tags_payload(
    target_event_id: &str,
    tags: &[String],
    updated_at_ms: i64,
) -> serde_json::Value {
    serde_json::json!({
        "version": 1u32,
        "target_event_id": target_event_id,
        "tags": tags,
        "updated_at_ms": updated_at_ms,
    })
}

fn build_saved_tags_snapshot_payload(
    target_event_id: &str,
    tags: &[String],
    updated_at_ms: i64,
    all_records: &HashMap<String, TagRecord>,
    prev_snapshot_event_id: Option<&str>,
) -> serde_json::Value {
    // Sort newest-first so if a massive vault ever exceeds MAX_SNAPSHOT_JSON_BYTES,
    // the newest entries live in the head and older ones remain reachable via
    // `prev_snapshot_event_id`.
    let mut ordered: Vec<(&String, &TagRecord)> = all_records.iter().collect();
    ordered.sort_by(|(id_a, rec_a), (id_b, rec_b)| {
        rec_b
            .updated_at_ms
            .cmp(&rec_a.updated_at_ms)
            .then_with(|| id_b.cmp(id_a))
    });

    let mut snapshot = serde_json::Map::new();
    let mut approx_bytes = 256usize;
    let mut truncated = false;

    for (msg_id, rec) in ordered {
        let entry_val = serde_json::json!({
            "tags": rec.tags,
            "updated_at_ms": rec.updated_at_ms,
        });
        let entry_bytes = msg_id.len() + entry_val.to_string().len() + 8;
        if !snapshot.is_empty() && approx_bytes + entry_bytes > MAX_SNAPSHOT_JSON_BYTES {
            truncated = true;
            break;
        }
        approx_bytes += entry_bytes;
        snapshot.insert(msg_id.clone(), entry_val);
    }

    let mut obj = serde_json::Map::new();
    obj.insert(
        "version".to_string(),
        serde_json::json!(SAVED_TAGS_SCHEMA_VERSION),
    );
    obj.insert(
        "target_event_id".to_string(),
        serde_json::json!(target_event_id),
    );
    obj.insert("tags".to_string(), serde_json::json!(tags));
    obj.insert(
        "updated_at_ms".to_string(),
        serde_json::json!(updated_at_ms),
    );
    obj.insert(
        "snapshot".to_string(),
        serde_json::Value::Object(snapshot),
    );
    if truncated {
        if let Some(prev) = prev_snapshot_event_id {
            if prev.starts_with('$') && prev.len() > 1 {
                obj.insert(
                    "prev_snapshot_event_id".to_string(),
                    serde_json::json!(prev),
                );
            }
        }
    }
    serde_json::Value::Object(obj)
}

#[derive(Clone, Debug)]
struct RawSavedTagEvent {
    event_id: String,
    sender_id: String,
    origin_server_ts: i64,
    event_type: String,
    content: serde_json::Value,
}

fn upsert_tag_record(
    map: &mut HashMap<String, TagRecord>,
    target_id: &str,
    tags: Vec<String>,
    updated_at_ms: i64,
    event_id: &str,
) {
    if !target_id.starts_with('$') || target_id.len() <= 1 {
        return;
    }
    let candidate_key = (updated_at_ms, event_id);
    match map.get(target_id) {
        Some(existing) if (existing.updated_at_ms, existing.event_id.as_str()) >= candidate_key => {}
        _ => {
            map.insert(
                target_id.to_string(),
                TagRecord {
                    tags,
                    updated_at_ms,
                    event_id: event_id.to_string(),
                },
            );
        }
    }
}

fn merge_raw_saved_tag_event(
    map: &mut HashMap<String, TagRecord>,
    ev: &RawSavedTagEvent,
    own_user_id: &str,
) {
    if ev.event_type != SAVED_TAGS_EVENT_TYPE || ev.sender_id != own_user_id {
        return;
    }

    // 1. Merge v2 embedded snapshot entries first (if present).
    if let Some(snap_obj) = ev.content.get("snapshot").and_then(|v| v.as_object()) {
        for (target_id, entry) in snap_obj {
            let Some(raw_tags_arr) = entry.get("tags").and_then(|v| v.as_array()) else {
                continue;
            };
            let raw_tags: Vec<String> = raw_tags_arr
                .iter()
                .filter_map(|v| v.as_str().map(ToOwned::to_owned))
                .collect();
            let ts = entry
                .get("updated_at_ms")
                .and_then(|v| v.as_i64())
                .unwrap_or(ev.origin_server_ts);
            let normalized = normalize_saved_tags(&raw_tags);
            upsert_tag_record(map, target_id.trim(), normalized, ts, &ev.event_id);
        }
    }

    // 2. Merge single-message delta fields (supports both v1 and v2 events).
    if let Some(target_id) = ev
        .content
        .get("target_event_id")
        .and_then(|v| v.as_str())
        .map(str::trim)
    {
        if let Some(raw_tags_arr) = ev.content.get("tags").and_then(|v| v.as_array()) {
            let raw_tags: Vec<String> = raw_tags_arr
                .iter()
                .filter_map(|v| v.as_str().map(ToOwned::to_owned))
                .collect();
            let ts = ev
                .content
                .get("updated_at_ms")
                .and_then(|v| v.as_i64())
                .unwrap_or(ev.origin_server_ts);
            // Preserve empty vectors as explicit removal tombstones so client
            // hashtag extraction does not resurrect removed inline tags.
            let normalized = normalize_saved_tags(&raw_tags);
            upsert_tag_record(map, target_id, normalized, ts, &ev.event_id);
        }
    }
}

fn tag_map_to_dtos(map: &HashMap<String, TagRecord>) -> Vec<SavedMessageTagsDto> {
    let mut out: Vec<SavedMessageTagsDto> = map
        .iter()
        .map(|(event_id, rec)| SavedMessageTagsDto {
            event_id: event_id.clone(),
            tags: rec.tags.clone(),
        })
        .collect();
    out.sort_by(|a, b| a.event_id.cmp(&b.event_id));
    out
}

#[cfg(test)]
fn resolve_saved_tags_map(
    events: &[RawSavedTagEvent],
    own_user_id: &str,
) -> Vec<SavedMessageTagsDto> {
    let mut map: HashMap<String, TagRecord> = HashMap::new();
    for ev in events {
        merge_raw_saved_tag_event(&mut map, ev, own_user_id);
    }
    tag_map_to_dtos(&map)
}

fn parse_raw_saved_tag_event(json_str: &str) -> Option<RawSavedTagEvent> {
    let val: serde_json::Value = serde_json::from_str(json_str).ok()?;
    let ev_type = val.get("type")?.as_str()?;
    if ev_type != SAVED_TAGS_EVENT_TYPE {
        return None;
    }
    let event_id = val.get("event_id")?.as_str()?.to_string();
    let sender_id = val.get("sender")?.as_str()?.to_string();
    let origin_server_ts = val
        .get("origin_server_ts")
        .and_then(|v| v.as_i64())
        .unwrap_or(0);
    let content = val
        .get("content")
        .cloned()
        .unwrap_or(serde_json::Value::Null);
    Some(RawSavedTagEvent {
        event_id,
        sender_id,
        origin_server_ts,
        event_type: ev_type.to_string(),
        content,
    })
}

async fn read_saved_tags_head_event_id(
    client: &Client,
    room: &Room,
    my_user_id: &OwnedUserId,
) -> Option<String> {
    let ev_type = RoomAccountDataEventType::from(SAVED_TAGS_HEAD_EVENT_TYPE.to_owned());
    // Prefer fresh server value so a second device immediately picks up a newer head.
    let req = get_room_account_data::v3::Request::new(
        my_user_id.clone(),
        room.room_id().to_owned(),
        ev_type.clone(),
    );
    if let Ok(resp) = client.send(req).await {
        if let Some(id) = parse_saved_tags_head_event_id(resp.account_data.json().get()) {
            return Some(id);
        }
    }
    if let Ok(Some(raw)) = room.account_data(ev_type).await {
        return parse_saved_tags_head_event_id(raw.json().get());
    }
    None
}

async fn persist_saved_tags_head_event_id(room: &Room, event_id: &str) -> Result<()> {
    let ev_type = RoomAccountDataEventType::from(SAVED_TAGS_HEAD_EVENT_TYPE.to_owned());
    let raw_val =
        serde_json::value::RawValue::from_string(build_saved_tags_head_json(event_id))
            .context("failed to serialize saved tags head pointer")?;
    let raw: Raw<AnyRoomAccountDataEventContent> = Raw::from_json(raw_val);
    room.set_account_data_raw(ev_type, raw)
        .await
        .context("failed to save saved tags head pointer")?;
    Ok(())
}

async fn load_saved_tags_map_inner(
    client: &Client,
    room: &Room,
    my_user_id: &OwnedUserId,
) -> Result<(HashMap<String, TagRecord>, Option<String>)> {
    let mut map: HashMap<String, TagRecord> = HashMap::new();
    let head_id = read_saved_tags_head_event_id(client, room, my_user_id).await;

    if let Some(ref start_head) = head_id {
        // Fast O(1) path: fetch the head snapshot event (plus any chained
        // previous snapshots) and scan only the latest tail events to catch
        // any concurrent edit whose account-data pointer write raced.
        let mut cursor: Option<String> = Some(start_head.clone());
        let mut visited: HashSet<String> = HashSet::new();
        for _ in 0..MAX_SNAPSHOT_CHAIN_HOPS {
            let Some(cid) = cursor.take() else {
                break;
            };
            if !visited.insert(cid.clone()) {
                break;
            }
            let Ok(owned_ev_id) = cid.parse::<OwnedEventId>() else {
                break;
            };
            let Ok(tl_ev) = room.load_or_fetch_event(&owned_ev_id, None).await else {
                break;
            };
            if let Some(parsed) = parse_raw_saved_tag_event(tl_ev.raw().json().get()) {
                let prev = parsed
                    .content
                    .get("prev_snapshot_event_id")
                    .and_then(|v| v.as_str())
                    .map(ToOwned::to_owned);
                merge_raw_saved_tag_event(&mut map, &parsed, my_user_id.as_str());
                cursor = prev;
            }
        }

        // Scan only recent tail events for concurrent edits.
        let mut opts = MessagesOptions::backward();
        opts.limit = UInt::from(RECENT_TAIL_SCAN_LIMIT);
        if let Ok(resp) = room.messages(opts).await {
            for ev in resp.chunk {
                if let Some(parsed) = parse_raw_saved_tag_event(ev.raw().json().get()) {
                    merge_raw_saved_tag_event(&mut map, &parsed, my_user_id.as_str());
                }
            }
        }
    } else {
        // Legacy fallback when no `im.brisk.saved_tags_head` pointer exists yet:
        // walk backward across the room history (bounded at 20,000 events instead
        // of 400) so older v1 tags are never silently dropped.
        let mut from_token: Option<String> = None;
        let mut scanned = 0usize;
        while scanned < LEGACY_FULL_HISTORY_MAX_SCAN {
            let remaining = (LEGACY_FULL_HISTORY_MAX_SCAN - scanned).min(100) as u32;
            if remaining == 0 {
                break;
            }
            let mut opts = MessagesOptions::backward();
            opts.limit = UInt::from(remaining);
            opts.from = from_token.clone();
            let resp = room
                .messages(opts)
                .await
                .context("failed to load room events for saved message tags")?;
            if resp.chunk.is_empty() {
                break;
            }
            scanned += resp.chunk.len();
            for ev in resp.chunk {
                if let Some(parsed) = parse_raw_saved_tag_event(ev.raw().json().get()) {
                    merge_raw_saved_tag_event(&mut map, &parsed, my_user_id.as_str());
                }
            }
            let Some(next) = resp.end else {
                break;
            };
            if from_token.as_deref() == Some(next.as_str()) {
                break;
            }
            from_token = Some(next);
        }
    }

    set_cached_tags(
        my_user_id.as_str(),
        room.room_id().as_str(),
        map.clone(),
    );
    Ok((map, head_id))
}

pub(crate) async fn set_saved_message_tags(
    room_id: String,
    target_event_id: String,
    tags: Vec<String>,
) -> Result<Vec<String>> {
    let (client, _) = engine::current_client()?;
    let my_user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Not authenticated"))?
        .to_owned();
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let _target: OwnedEventId = target_event_id
        .parse()
        .context("invalid target_event_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;

    // Fail closed: tag names must NEVER be sent unencrypted in plaintext.
    if !is_room_encrypted(&room).await {
        return Err(anyhow!(
            "Refusing to send saved message tags to an unencrypted room"
        ));
    }
    if room.joined_members_count() > 1 || room.invited_members_count() > 0 {
        return Err(anyhow!(
            "Saved message tags are only supported in a self-only Saved Messages room"
        ));
    }
    if let Ok(members) = room.members(RoomMemberships::JOIN | RoomMemberships::INVITE).await {
        if members.iter().any(|m| m.user_id() != &my_user_id) {
            return Err(anyhow!(
                "Saved message tags are only supported in a self-only Saved Messages room"
            ));
        }
    }

    // Load the latest merged snapshot first so updating one message's tags
    // never drops older tags from earlier history or another device.
    let (mut current_map, prev_head) = match get_cached_tags(my_user_id.as_str(), &room_id) {
        Some(cached) => {
            let head = read_saved_tags_head_event_id(&client, &room, &my_user_id).await;
            if let Some(ref h) = head {
                if !cached.values().any(|r| r.event_id == *h) {
                    load_saved_tags_map_inner(&client, &room, &my_user_id).await?
                } else {
                    (cached, head)
                }
            } else {
                (cached, None)
            }
        }
        None => load_saved_tags_map_inner(&client, &room, &my_user_id).await?,
    };

    let normalized = normalize_saved_tags(&tags);
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64;
    let prev_ts = current_map
        .get(&target_event_id)
        .map(|r| r.updated_at_ms)
        .unwrap_or(0);
    let monotonic_ts = now_ms.max(prev_ts + 1);

    current_map.insert(
        target_event_id.clone(),
        TagRecord {
            tags: normalized.clone(),
            updated_at_ms: monotonic_ts,
            event_id: String::new(),
        },
    );

    let payload = build_saved_tags_snapshot_payload(
        &target_event_id,
        &normalized,
        monotonic_ts,
        &current_map,
        prev_head.as_deref(),
    );
    let resp = room
        .send_raw(SAVED_TAGS_EVENT_TYPE, payload)
        .await
        .context("failed to send encrypted saved message tags event")?;
    let new_ev_id = resp.response.event_id.to_string();

    if let Some(rec) = current_map.get_mut(&target_event_id) {
        rec.event_id = new_ev_id.clone();
    }
    set_cached_tags(my_user_id.as_str(), &room_id, current_map);

    // Store ONLY the opaque event_id pointer in room account data — zero tag
    // names, zero target message IDs, zero counts leak to the server.
    let _ = persist_saved_tags_head_event_id(&room, &new_ev_id).await;

    if client.encryption().backups().are_enabled().await {
        let _ = tokio::time::timeout(
            std::time::Duration::from_secs(5),
            client.encryption().backups().wait_for_steady_state(),
        )
        .await;
    }
    engine::mark_room_dirty(&room_id);
    Ok(normalized)
}

pub(crate) async fn load_saved_message_tags(room_id: String) -> Result<Vec<SavedMessageTagsDto>> {
    let (client, _) = engine::current_client()?;
    let my_user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Not authenticated"))?
        .to_owned();
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let Some(room) = client.get_room(rid) else {
        return Ok(Vec::new());
    };

    let (map, _) = load_saved_tags_map_inner(&client, &room, &my_user_id).await?;
    Ok(tag_map_to_dtos(&map))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn account_data_json_roundtrips_valid_room_id() {
        let json = build_saved_messages_account_data_json("!saved123:example.org");
        assert_eq!(
            parse_saved_messages_room_id(&json).as_deref(),
            Some("!saved123:example.org")
        );
        // Room v12 / Conduit / Tuwunel opaque room IDs have no `:server_name`.
        let opaque = build_saved_messages_account_data_json("!fpI35J66OLGf7yurgDKBC7Ak");
        assert_eq!(
            parse_saved_messages_room_id(&opaque).as_deref(),
            Some("!fpI35J66OLGf7yurgDKBC7Ak")
        );
    }

    #[test]
    fn parse_saved_messages_room_id_rejects_malformed_values() {
        assert_eq!(parse_saved_messages_room_id("{}"), None);
        assert_eq!(parse_saved_messages_room_id(r#"{"room_id":""}"#), None);
        assert_eq!(parse_saved_messages_room_id(r#"{"room_id":"not-a-room"}"#), None);
        assert_eq!(parse_saved_messages_room_id("not-json"), None);
    }

    #[test]
    fn marker_initial_state_event_contains_expected_fields() {
        let raw = build_saved_messages_marker_initial_state().unwrap();
        let val: serde_json::Value = serde_json::from_str(raw.json().get()).unwrap();
        assert_eq!(val["type"], SAVED_MESSAGES_EVENT_TYPE);
        assert_eq!(val["state_key"], "");
        assert!(val["content"].is_object());
    }

    #[test]
    fn normalize_saved_tags_strips_hashes_lowercases_dedupes_and_caps() {
        let raw = vec![
            "  #Design ".to_string(),
            "design".to_string(),
            "##  کار ".to_string(),
            "   ".to_string(),
            "#".to_string(),
            "Work".to_string(),
        ];
        let normalized = normalize_saved_tags(&raw);
        assert_eq!(normalized, vec!["design", "کار", "work"]);

        let long_tag = format!("#{}", "a".repeat(80));
        let capped = normalize_saved_tags(&[long_tag]);
        assert_eq!(capped[0].chars().count(), MAX_SAVED_TAG_CHARS);

        let too_many: Vec<String> = (0..30).map(|i| format!("tag{i}")).collect();
        assert_eq!(
            normalize_saved_tags(&too_many).len(),
            MAX_SAVED_TAGS_PER_MESSAGE
        );
    }

    #[test]
    fn resolve_saved_tags_lww_rejects_other_sender_and_keeps_tombstone() {
        let me = "@alice:example.org";
        let events = vec![
            RawSavedTagEvent {
                event_id: "$ev1".to_string(),
                sender_id: me.to_string(),
                origin_server_ts: 100,
                event_type: SAVED_TAGS_EVENT_TYPE.to_string(),
                content: build_saved_tags_payload("$msgA", &["design".into()], 100),
            },
            RawSavedTagEvent {
                event_id: "$ev2".to_string(),
                sender_id: me.to_string(),
                origin_server_ts: 200,
                event_type: SAVED_TAGS_EVENT_TYPE.to_string(),
                content: build_saved_tags_payload("$msgA", &["#Design".into(), "UI".into()], 200),
            },
            // Spoofed event from another sender must be ignored even with newer timestamp.
            RawSavedTagEvent {
                event_id: "$ev3".to_string(),
                sender_id: "@mallory:example.org".to_string(),
                origin_server_ts: 999,
                event_type: SAVED_TAGS_EVENT_TYPE.to_string(),
                content: build_saved_tags_payload("$msgA", &["pwned".into()], 999),
            },
            // Wrong event type must be ignored.
            RawSavedTagEvent {
                event_id: "$ev4".to_string(),
                sender_id: me.to_string(),
                origin_server_ts: 999,
                event_type: "m.room.message".to_string(),
                content: build_saved_tags_payload("$msgA", &["wrongtype".into()], 999),
            },
            // Explicit removal tombstone must survive so inline hashtags stay removed.
            RawSavedTagEvent {
                event_id: "$ev5".to_string(),
                sender_id: me.to_string(),
                origin_server_ts: 300,
                event_type: SAVED_TAGS_EVENT_TYPE.to_string(),
                content: build_saved_tags_payload("$msgB", &[], 300),
            },
        ];

        let resolved = resolve_saved_tags_map(&events, me);
        assert_eq!(resolved.len(), 2);
        assert_eq!(resolved[0].event_id, "$msgA");
        assert_eq!(resolved[0].tags, vec!["design", "ui"]);
        assert_eq!(resolved[1].event_id, "$msgB");
        assert!(resolved[1].tags.is_empty(), "empty tombstone must be kept");
    }

    #[test]
    fn saved_tags_head_pointer_roundtrips_and_rejects_invalid() {
        let json = build_saved_tags_head_json("$opaqueEvent123");
        assert_eq!(
            parse_saved_tags_head_event_id(&json).as_deref(),
            Some("$opaqueEvent123")
        );
        let wrapped = serde_json::json!({
            "type": SAVED_TAGS_HEAD_EVENT_TYPE,
            "content": { "version": 1, "event_id": "$wrappedEv456" }
        })
        .to_string();
        assert_eq!(
            parse_saved_tags_head_event_id(&wrapped).as_deref(),
            Some("$wrappedEv456")
        );
        assert_eq!(parse_saved_tags_head_event_id(r#"{"event_id":"bad"}"#), None);
        assert_eq!(parse_saved_tags_head_event_id("{}"), None);
    }

    #[test]
    fn v2_snapshot_merges_with_v1_concurrent_edit_and_preserves_older_tags() {
        let me = "@alice:example.org";
        let mut records = HashMap::new();
        records.insert(
            "$ancient".to_string(),
            TagRecord {
                tags: vec!["old_en".into(), "قدیمی".into()],
                updated_at_ms: 100,
                event_id: "$ev_old".into(),
            },
        );
        records.insert(
            "$removed".to_string(),
            TagRecord {
                tags: vec![],
                updated_at_ms: 150,
                event_id: "$ev_rem".into(),
            },
        );
        records.insert(
            "$recent".to_string(),
            TagRecord {
                tags: vec!["fresh".into()],
                updated_at_ms: 200,
                event_id: "$ev_new".into(),
            },
        );

        let snap_payload = build_saved_tags_snapshot_payload(
            "$recent",
            &["fresh".into()],
            200,
            &records,
            Some("$prevHead"),
        );
        assert_eq!(snap_payload["version"], 2);

        let events = vec![
            RawSavedTagEvent {
                event_id: "$ev_snap".into(),
                sender_id: me.into(),
                origin_server_ts: 200,
                event_type: SAVED_TAGS_EVENT_TYPE.into(),
                content: snap_payload,
            },
            // Concurrent v1 edit updating only `$recent` must not erase `$ancient` or `$removed`.
            RawSavedTagEvent {
                event_id: "$ev_concurrent".into(),
                sender_id: me.into(),
                origin_server_ts: 250,
                event_type: SAVED_TAGS_EVENT_TYPE.into(),
                content: build_saved_tags_payload("$recent", &["newer".into()], 250),
            },
            // Spoofed snapshot from another sender must be ignored completely.
            RawSavedTagEvent {
                event_id: "$ev_spoof".into(),
                sender_id: "@mallory:example.org".into(),
                origin_server_ts: 999,
                event_type: SAVED_TAGS_EVENT_TYPE.into(),
                content: serde_json::json!({
                    "version": 2,
                    "snapshot": { "$ancient": { "tags": ["spoofed"], "updated_at_ms": 999 } }
                }),
            },
        ];

        let resolved = resolve_saved_tags_map(&events, me);
        assert_eq!(resolved.len(), 3);
        assert_eq!(resolved[0].event_id, "$ancient");
        assert_eq!(resolved[0].tags, vec!["old_en", "قدیمی"]);
        assert_eq!(resolved[1].event_id, "$recent");
        assert_eq!(resolved[1].tags, vec!["newer"]);
        assert_eq!(resolved[2].event_id, "$removed");
        assert!(resolved[2].tags.is_empty());
    }

    #[test]
    fn v2_snapshot_sets_prev_pointer_only_when_truncated() {
        let mut records = HashMap::new();
        for i in 0..800 {
            records.insert(
                format!("$msg_{i:04}"),
                TagRecord {
                    tags: vec![format!("tag_{i}_long_label_for_size_test")],
                    updated_at_ms: i as i64,
                    event_id: format!("$ev_{i:04}"),
                },
            );
        }
        let payload = build_saved_tags_snapshot_payload(
            "$msg_0799",
            &["latest".into()],
            900,
            &records,
            Some("$prevHeadEvent"),
        );
        assert_eq!(payload["prev_snapshot_event_id"], "$prevHeadEvent");
        assert!(payload.to_string().len() < 50_000);
    }
}
