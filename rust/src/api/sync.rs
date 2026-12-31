use std::time::{Duration, Instant};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::Room;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::RoomId;
use matrix_sdk::sync::{RoomUpdates, State};

use crate::engine;
use crate::frb_generated::StreamSink;

use matrix_sdk::ruma::events::key::verification::request::ToDeviceKeyVerificationRequestEvent;
use matrix_sdk::ruma::events::key::verification::start::ToDeviceKeyVerificationStartEvent;
use matrix_sdk::ruma::events::presence::PresenceEvent;
use matrix_sdk::ruma::events::room::message::{MessageType, OriginalSyncRoomMessageEvent};
use matrix_sdk::ruma::events::typing::SyncTypingEvent;
use matrix_sdk::ruma::presence::PresenceState;

use super::matrix_api::{
    MatrixRtcDiscoveryDto, TurnServerDto, UserPresenceDto, build_http_client,
    is_unsupported_or_forbidden_error, normalize_user_id,
};

const SYNC_ERROR_GRACE_WINDOW: Duration = Duration::from_secs(8);

/// Strips any `http://...` or `https://...` URLs (including query parameters
/// like `?timeout=20000&access_token=...`) before keyword classification so
/// query parameters never skew error classification.
fn strip_urls_for_classification(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(idx) = rest.find("http://").or_else(|| rest.find("https://")) {
        out.push_str(&rest[..idx]);
        let after = &rest[idx..];
        let end = after
            .find(|c: char| c.is_whitespace() || matches!(c, ')' | ']' | '"' | '\'' | ','))
            .unwrap_or(after.len());
        rest = &after[end..];
    }
    out.push_str(rest);
    out
}

/// Maps any raw sync / HTTP / SDK error string to a clean, URL-free, token-free
/// error code suitable for Dart/UI consumption.
pub(crate) fn sanitize_sync_error(err: &str) -> &'static str {
    let lower = strip_urls_for_classification(&err.to_ascii_lowercase());
    if lower.contains("m_unknown_token")
        || lower.contains("unauthorized")
        || lower.contains("invalid token")
        || lower.contains("access token")
        || lower.contains("401")
        || lower.contains("403")
        || lower.contains("forbidden")
    {
        return "auth";
    }
    if lower.contains("tls")
        || lower.contains("ssl")
        || lower.contains("certificate")
        || lower.contains("cert")
        || lower.contains("handshake")
        || lower.contains("rustls")
        || lower.contains("webpki")
    {
        return "tls";
    }
    if lower.contains("timed out")
        || lower.contains("timeout")
        || lower.contains("deadline elapsed")
    {
        return "timeout";
    }
    if lower.contains("dns")
        || lower.contains("failed to lookup")
        || lower.contains("resolve")
        || lower.contains("nodename")
        || lower.contains("name or service not known")
        || lower.contains("no such host")
        || lower.contains("temporary failure in name resolution")
    {
        return "dns";
    }
    if lower.contains("500")
        || lower.contains("502")
        || lower.contains("503")
        || lower.contains("504")
        || lower.contains("520")
        || lower.contains("522")
        || lower.contains("524")
        || lower.contains("bad gateway")
        || lower.contains("service unavailable")
        || lower.contains("internal server error")
        || lower.contains("gateway timeout")
    {
        return "server";
    }
    if lower.contains("network is unreachable")
        || lower.contains("host is unreachable")
        || lower.contains("not connected")
        || lower.contains("software caused connection abort")
        || lower.contains("connection reset")
        || lower.contains("broken pipe")
        || lower.contains("no route to host")
        || lower.contains("offline")
        || lower.contains("enetunreach")
        || lower.contains("econnreset")
        || lower.contains("ehostunreach")
    {
        return "offline";
    }
    "connection"
}

/// Emits `"reconnecting"` during the silent reconnect grace window and only
/// escalates to `"error:<code>"` once failures persist beyond `grace_window`.
pub(crate) fn sync_error_event_for_elapsed(
    err: &str,
    elapsed_since_first_error: Duration,
    grace_window: Duration,
) -> String {
    if elapsed_since_first_error < grace_window {
        "reconnecting".to_string()
    } else {
        format!("error:{}", sanitize_sync_error(err))
    }
}

pub(crate) fn is_ephemeral_receipt_json(raw_json: &str) -> bool {
    serde_json::from_str::<serde_json::Value>(raw_json)
        .ok()
        .and_then(|v| v.get("type").and_then(|t| t.as_str()).map(|s| s == "m.receipt"))
        .unwrap_or(false)
}

pub(crate) fn build_call_signal_payload(
    room_id: &str,
    value: &serde_json::Value,
    my_uid: &str,
) -> Option<serde_json::Value> {
    let ev_type = value.get("type").and_then(|v| v.as_str())?;
    if !ev_type.starts_with("m.call.") {
        return None;
    }
    let sender = value
        .get("sender")
        .and_then(|v| v.as_str())
        .unwrap_or_default();
    let is_own_sender = sender == my_uid;
    if is_own_sender && !super::call_events::is_cross_device_own_call_event_type(ev_type) {
        return None;
    }
    let mut payload = serde_json::json!({
        "room_id": room_id,
        "sender_id": sender,
        "event_type": ev_type,
        "content": value.get("content").cloned().unwrap_or(serde_json::Value::Null),
    });
    if let Some(obj) = payload.as_object_mut() {
        if is_own_sender {
            obj.insert("is_own_sender".to_string(), serde_json::Value::Bool(true));
        }
        if let Some(event_id) = value.get("event_id").and_then(|v| v.as_str()) {
            obj.insert(
                "event_id".to_string(),
                serde_json::Value::String(event_id.to_string()),
            );
        }
        if let Some(ts) = value.get("origin_server_ts").and_then(|v| v.as_i64()) {
            obj.insert(
                "origin_server_ts".to_string(),
                serde_json::Value::Number(ts.into()),
            );
        }
    }
    Some(payload)
}

pub(crate) fn is_call_timeline_event_json(raw_json: &str) -> bool {
    let Ok(val) = serde_json::from_str::<serde_json::Value>(raw_json) else {
        return false;
    };
    val.get("type")
        .and_then(|v| v.as_str())
        .is_some_and(|t| t.starts_with("m.call."))
}

/// Returns `true` ONLY for real user messages from another user that may
/// legitimately clear a local-read latch and raise unread counts:
/// - `m.room.message` (excluding `m.replace` edits)
/// - `m.sticker`
/// - undecrypted `m.room.encrypted`
///
/// Explicitly returns `false` for `m.call.*`, `m.reaction`, `m.room.redaction`,
/// state events (`state_key` present), own-sender events, and malformed JSON.
pub(crate) fn is_notifiable_message_event_from_other_user_json(
    raw_json: &str,
    my_uid: &str,
) -> bool {
    let Ok(val) = serde_json::from_str::<serde_json::Value>(raw_json) else {
        return false;
    };
    if val.get("state_key").is_some() {
        return false;
    }
    let Some(sender) = val.get("sender").and_then(|v| v.as_str()) else {
        return false;
    };
    if sender.is_empty() || sender == my_uid {
        return false;
    }
    let Some(ev_type) = val.get("type").and_then(|v| v.as_str()) else {
        return false;
    };
    match ev_type {
        "m.room.message" => {
            let is_replace = val
                .get("content")
                .and_then(|c| c.get("m.relates_to"))
                .and_then(|r| r.get("rel_type"))
                .and_then(|t| t.as_str())
                == Some("m.replace");
            !is_replace
        }
        "m.sticker" | "m.room.encrypted" => true,
        _ => false,
    }
}

fn collect_sync_room_updates(
    rooms: &RoomUpdates,
    my_uid: &str,
) -> (Vec<engine::SyncJoinedRoomUpdate>, Vec<String>, Vec<String>) {
    let mut joined = Vec::with_capacity(rooms.joined.len());
    for (rid, upd) in &rooms.joined {
        let has_state = match &upd.state {
            State::Before(events) | State::After(events) => !events.is_empty(),
        };
        let has_receipt = upd
            .ephemeral
            .iter()
            .any(|ev| is_ephemeral_receipt_json(ev.json().get()));
        let has_other_message_event = upd.timeline.events.iter().any(|ev| {
            is_notifiable_message_event_from_other_user_json(ev.raw().json().get(), my_uid)
        });
        let has_non_call_timeline_event = upd
            .timeline
            .events
            .iter()
            .any(|ev| !is_call_timeline_event_json(ev.raw().json().get()));
        let has_content = has_non_call_timeline_event
            || has_state
            || !upd.account_data.is_empty()
            || has_receipt;
        joined.push(engine::SyncJoinedRoomUpdate {
            room_id: rid.to_string(),
            has_content_change: has_content,
            has_other_message_event,
            is_limited: upd.timeline.limited,
            notification_count: upd.unread_notifications.notification_count,
            highlight_count: upd.unread_notifications.highlight_count,
        });
    }
    let invited: Vec<String> = rooms.invited.keys().map(|id| id.to_string()).collect();
    let left: Vec<String> = rooms.left.keys().map(|id| id.to_string()).collect();
    (joined, invited, left)
}

fn presence_event_to_json(
    user_id: &str,
    presence: &PresenceState,
    last_active_ago_ms: Option<i64>,
    status_msg: Option<&str>,
    currently_active: Option<bool>,
) -> serde_json::Value {
    let state = match presence {
        PresenceState::Online => "online",
        PresenceState::Unavailable => "unavailable",
        PresenceState::Offline => "offline",
        _ => "offline",
    };
    serde_json::json!({
        "user_id": user_id,
        "state": state,
        "last_active_ago_ms": last_active_ago_ms,
        "status_msg": status_msg,
        "currently_active": currently_active,
    })
}

pub(crate) async fn start_sync(sink: StreamSink<String>) -> Result<()> {
    let (client, active_uid, my_epoch, mut rx) = engine::begin_sync()?;

    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    let call_sink = sink.clone();
    let call_my_uid = my_user_id.clone();
    let call_active_uid = active_uid.clone();
    let call_handle = client.add_event_handler(
        move |raw: matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent>,
              room: Room| {
            let call_sink = call_sink.clone();
            let my_uid = call_my_uid.clone();
            let active_uid = call_active_uid.clone();
            async move {
                if !engine::is_active(&active_uid, my_epoch) {
                    return;
                }
                let raw_str = raw.json().get();
                let Ok(value) = serde_json::from_str::<serde_json::Value>(raw_str) else {
                    return;
                };
                let room_id_str = room.room_id().to_string();
                if let Some(payload) = build_call_signal_payload(&room_id_str, &value, &my_uid) {
                    if engine::is_active(&active_uid, my_epoch) {
                        let _ = call_sink.add(format!("call:{payload}"));
                    }
                    return;
                }

                // Late-decryption retry for recent encrypted events whose Megolm key
                // arrives moments after the timeline event (e.g., first
                // encrypted m.call.invite in a DM). Gated by origin_server_ts so
                // undecrypted historical messages on initial sync never trigger
                // a key-backup download storm. Spawned off-handler so sync batch
                // dispatch is never delayed.
                let ev_type = value.get("type").and_then(|v| v.as_str()).unwrap_or_default();
                if super::call_events::is_encrypted_event_type(ev_type) {
                    let origin_ts = value.get("origin_server_ts").and_then(|v| v.as_i64());
                    let now_ms = std::time::SystemTime::now()
                        .duration_since(std::time::UNIX_EPOCH)
                        .map(|d| d.as_millis() as i64)
                        .unwrap_or(0);
                    if !super::call_events::is_recent_encrypted_call_candidate(origin_ts, now_ms) {
                        return;
                    }
                    tokio::spawn(async move {
                        if let Some(msg) = super::call_events::resolve_call_signal_message(
                            &raw,
                            &room,
                            &my_uid,
                        )
                        .await
                        {
                            if engine::is_active(&active_uid, my_epoch) {
                                let _ = call_sink.add(msg);
                            }
                        }
                    });
                }
            }
        },
    );

    let typing_sink = sink.clone();
    let typing_my_uid = my_user_id.clone();
    let typing_active_uid = active_uid.clone();
    let typing_handle = client.add_event_handler(move |ev: SyncTypingEvent, room: Room| {
        let typing_sink = typing_sink.clone();
        let my_uid = typing_my_uid.clone();
        let active_uid = typing_active_uid.clone();
        async move {
            if !engine::is_active(&active_uid, my_epoch) {
                return;
            }
            let user_ids: Vec<String> = ev
                .content
                .user_ids
                .into_iter()
                .map(|u| u.to_string())
                .filter(|u| u != &my_uid)
                .collect();
            let payload = serde_json::json!({
                "room_id": room.room_id().to_string(),
                "user_ids": user_ids,
            });
            if engine::is_active(&active_uid, my_epoch) {
                let _ = typing_sink.add(format!("typing:{payload}"));
            }
        }
    });

    let presence_sink = sink.clone();
    let presence_active_uid = active_uid.clone();
    let presence_handle = client.add_event_handler(move |ev: PresenceEvent| {
        let presence_sink = presence_sink.clone();
        let active_uid = presence_active_uid.clone();
        async move {
            if !engine::is_active(&active_uid, my_epoch) {
                return;
            }
            let last_active_ago_ms: Option<i64> = ev.content.last_active_ago.map(|d| d.into());
            let payload = presence_event_to_json(
                ev.sender.as_str(),
                &ev.content.presence,
                last_active_ago_ms,
                ev.content.status_msg.as_deref(),
                ev.content.currently_active,
            );
            if engine::is_active(&active_uid, my_epoch) {
                let _ = presence_sink.add(format!("presence:{payload}"));
            }
        }
    });

    // Track incoming to-device & in-room verification requests so
    // `list_pending_verifications()` surfaces them cleanly for receiving devices.
    let verif_req_uid = active_uid.clone();
    let verif_req_handle =
        client.add_event_handler(move |ev: ToDeviceKeyVerificationRequestEvent| {
            let active_uid = verif_req_uid.clone();
            async move {
                if !engine::is_active(&active_uid, my_epoch) {
                    return;
                }
                super::crypto::record_tracked_verification(
                    &active_uid,
                    ev.sender.as_str(),
                    ev.content.transaction_id.as_str(),
                );
            }
        });

    let verif_start_uid = active_uid.clone();
    let verif_start_handle =
        client.add_event_handler(move |ev: ToDeviceKeyVerificationStartEvent| {
            let active_uid = verif_start_uid.clone();
            async move {
                if !engine::is_active(&active_uid, my_epoch) {
                    return;
                }
                super::crypto::record_tracked_verification(
                    &active_uid,
                    ev.sender.as_str(),
                    ev.content.transaction_id.as_str(),
                );
            }
        });

    let verif_room_uid = active_uid.clone();
    let verif_room_my_uid = my_user_id.clone();
    let verif_room_handle =
        client.add_event_handler(move |ev: OriginalSyncRoomMessageEvent| {
            let active_uid = verif_room_uid.clone();
            let my_uid = verif_room_my_uid.clone();
            async move {
                if !engine::is_active(&active_uid, my_epoch) {
                    return;
                }
                if ev.sender.as_str() == my_uid {
                    return;
                }
                if matches!(ev.content.msgtype, MessageType::VerificationRequest(_)) {
                    super::crypto::record_tracked_verification(
                        &active_uid,
                        ev.sender.as_str(),
                        ev.event_id.as_str(),
                    );
                }
            }
        });

    if !engine::is_active(&active_uid, my_epoch) {
        client.remove_event_handler(call_handle);
        client.remove_event_handler(typing_handle);
        client.remove_event_handler(presence_handle);
        client.remove_event_handler(verif_req_handle);
        client.remove_event_handler(verif_start_handle);
        client.remove_event_handler(verif_room_handle);
        return Ok(());
    }
    let _ = sink.add("connecting".to_string());

    // Subscribe to the active client's SendQueue updates for real-time local echo tracking.
    let sq_sink = sink.clone();
    let sq_active_uid = active_uid.clone();
    let mut sq_rx = client.send_queue().subscribe();
    let mut sq_stop_rx = rx.clone();
    let sq_task = tokio::spawn(async move {
        loop {
            if !engine::is_active(&sq_active_uid, my_epoch) {
                break;
            }
            tokio::select! {
                _ = sq_stop_rx.changed() => {
                    if *sq_stop_rx.borrow() {
                        break;
                    }
                }
                recv = sq_rx.recv() => {
                    if !engine::is_active(&sq_active_uid, my_epoch) {
                        break;
                    }
                    match recv {
                        Ok(update) => {
                            if let Some(json) = super::send_queue::send_queue_update_to_json(update) {
                                let _ = sq_sink.add(format!("send_queue:{json}"));
                            }
                        }
                        Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                        Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                    }
                }
            }
        }
    });

    let mut first_error_at: Option<Instant> = None;
    let mut settings = SyncSettings::default().timeout(Duration::from_secs(0));
    match client.sync_once(settings.clone()).await {
        Ok(response) => {
            if !engine::is_active(&active_uid, my_epoch) {
                sq_task.abort();
                client.remove_event_handler(call_handle);
                client.remove_event_handler(typing_handle);
                client.remove_event_handler(presence_handle);
                client.remove_event_handler(verif_req_handle);
                client.remove_event_handler(verif_start_handle);
                client.remove_event_handler(verif_room_handle);
                return Ok(());
            }
            first_error_at = None;
            client.send_queue().enable_upload_progress(true);
            client.send_queue().set_enabled(true).await;
            let (joined, invited, left) = collect_sync_room_updates(&response.rooms, &my_user_id);
            let rooms_changed =
                engine::apply_sync_room_delta(&active_uid, my_epoch, &joined, &invited, &left);
            settings = SyncSettings::default()
                .timeout(Duration::from_secs(20))
                .token(response.next_batch);
            let _ = sink.add(
                if rooms_changed {
                    "syncing:rooms"
                } else {
                    "syncing:idle"
                }
                .to_string(),
            );
        }
        Err(e) => {
            if !engine::is_active(&active_uid, my_epoch) {
                sq_task.abort();
                client.remove_event_handler(call_handle);
                client.remove_event_handler(typing_handle);
                client.remove_event_handler(presence_handle);
                client.remove_event_handler(verif_req_handle);
                client.remove_event_handler(verif_start_handle);
                client.remove_event_handler(verif_room_handle);
                return Ok(());
            }
            let err_str = e.to_string();
            let code = sanitize_sync_error(&err_str);
            eprintln!(
                "[BRISK_SYNC] rooms={} initial sync_once failed ({code})",
                client.rooms().len()
            );
            let started = *first_error_at.get_or_insert_with(Instant::now);
            let _ = sink.add(sync_error_event_for_elapsed(
                &err_str,
                started.elapsed(),
                SYNC_ERROR_GRACE_WINDOW,
            ));
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
    }

    loop {
        if !engine::is_active(&active_uid, my_epoch) {
            break;
        }
        if *rx.borrow() {
            if engine::is_active(&active_uid, my_epoch) {
                let _ = sink.add("disconnected".to_string());
            }
            break;
        }
        tokio::select! {
            _ = rx.changed() => {
                if !engine::is_active(&active_uid, my_epoch) {
                    break;
                }
                if *rx.borrow() {
                    if engine::is_active(&active_uid, my_epoch) {
                        let _ = sink.add("disconnected".to_string());
                    }
                    break;
                }
            }
            res = client.sync_once(settings.clone()) => {
                if !engine::is_active(&active_uid, my_epoch) {
                    break;
                }
                match res {
                    Ok(response) => {
                        let recovered_from_error = first_error_at.take().is_some();
                        client.send_queue().enable_upload_progress(true);
                        client.send_queue().set_enabled(true).await;
                        let (joined, invited, left) = collect_sync_room_updates(&response.rooms, &my_user_id);
                        let rooms_changed = engine::apply_sync_room_delta(
                            &active_uid,
                            my_epoch,
                            &joined,
                            &invited,
                            &left,
                        ) || recovered_from_error;
                        settings = SyncSettings::default()
                            .timeout(Duration::from_secs(20))
                            .token(response.next_batch);
                        let _ = sink.add(
                            if rooms_changed {
                                "syncing:rooms"
                            } else {
                                "syncing:idle"
                            }
                            .to_string(),
                        );
                    }
                    Err(e) => {
                        let err_str = e.to_string();
                        let code = sanitize_sync_error(&err_str);
                        eprintln!("[BRISK_SYNC] steady sync_once failed ({code})");
                        let started = *first_error_at.get_or_insert_with(Instant::now);
                        let elapsed = started.elapsed();
                        let _ = sink.add(sync_error_event_for_elapsed(
                            &err_str,
                            elapsed,
                            SYNC_ERROR_GRACE_WINDOW,
                        ));
                        let retry_delay = if elapsed < SYNC_ERROR_GRACE_WINDOW {
                            Duration::from_secs(2)
                        } else {
                            Duration::from_secs(3)
                        };
                        tokio::time::sleep(retry_delay).await;
                    }
                }
            }
        }
    }

    sq_task.abort();
    client.remove_event_handler(call_handle);
    client.remove_event_handler(typing_handle);
    client.remove_event_handler(presence_handle);
    client.remove_event_handler(verif_req_handle);
    client.remove_event_handler(verif_start_handle);
    client.remove_event_handler(verif_room_handle);
    Ok(())
}

pub(crate) fn stop_sync() -> Result<()> {
    engine::replace_sync_stopper(None)
}

pub(crate) async fn fetch_turn_server() -> Result<TurnServerDto> {
    let (client, _) = engine::current_client()?;
    let mut last_err = None;
    for attempt in 0..2 {
        let req = matrix_sdk::ruma::api::client::voip::get_turn_server_info::v3::Request::new();
        match client.send(req).await {
            Ok(res) => {
                return Ok(TurnServerDto {
                    username: res.username,
                    password: res.password,
                    uris: res.uris,
                    ttl_seconds: res.ttl.as_secs(),
                });
            }
            Err(e) => {
                last_err = Some(e);
                if attempt == 0 {
                    tokio::time::sleep(Duration::from_millis(250)).await;
                }
            }
        }
    }
    Err(last_err.unwrap()).context("failed to fetch TURN server credentials")
}

pub(crate) async fn send_call_event(
    room_id: String,
    event_type: String,
    content_json: String,
) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let content: serde_json::Value =
        serde_json::from_str(&content_json).context("invalid call event JSON")?;
    room.send_raw(&event_type, content)
        .await
        .context("failed to send call signaling event")?;
    Ok(())
}

pub(crate) async fn check_matrix_rtc_support() -> Result<MatrixRtcDiscoveryDto> {
    let (client, _) = engine::current_client()?;
    let base = client.homeserver().to_string();
    let base = base.trim_end_matches('/');
    let token = client.access_token();
    let http = build_http_client()?;

    let extract_livekit = |val: &serde_json::Value| -> Option<String> {
        let arrays = [
            val.get("rtc_transports").and_then(|v| v.as_array()),
            val.get("rtc_foci").and_then(|v| v.as_array()),
            val.get("org.matrix.msc4143.rtc_foci").and_then(|v| v.as_array()),
        ];
        for arr in arrays.into_iter().flatten() {
            for item in arr {
                let kind = item.get("type").and_then(|v| v.as_str()).unwrap_or_default();
                if kind == "livekit" {
                    if let Some(url) = item.get("livekit_service_url").and_then(|v| v.as_str()) {
                        return Some(url.to_string());
                    }
                }
            }
        }
        None
    };

    for (label, path) in [
        ("v1/rtc/transports", "/_matrix/client/v1/rtc/transports"),
        (
            "msc4143/rtc/transports",
            "/_matrix/client/unstable/org.matrix.msc4143/rtc/transports",
        ),
    ] {
        let mut req = http.get(format!("{base}{path}"));
        if let Some(ref tok) = token {
            req = req.bearer_auth(tok);
        }
        if let Ok(resp) = req.send().await {
            if resp.status().is_success() {
                if let Ok(body) = resp.text().await {
                    if let Ok(json) = serde_json::from_str::<serde_json::Value>(&body) {
                        if let Some(url) = extract_livekit(&json) {
                            return Ok(MatrixRtcDiscoveryDto {
                                supported: true,
                                livekit_service_url: Some(url),
                                source: label.to_string(),
                                detail: format!("LiveKit SFU discovered via {label}"),
                            });
                        }
                    }
                }
            }
        }
    }

    if let Ok(resp) = http.get(format!("{base}/.well-known/matrix/client")).send().await {
        if resp.status().is_success() {
            if let Ok(body) = resp.text().await {
                if let Ok(json) = serde_json::from_str::<serde_json::Value>(&body) {
                    if let Some(url) = extract_livekit(&json) {
                        return Ok(MatrixRtcDiscoveryDto {
                            supported: true,
                            livekit_service_url: Some(url),
                            source: "well-known".to_string(),
                            detail: "LiveKit SFU discovered via .well-known rtc_foci".to_string(),
                        });
                    }
                }
            }
        }
    }

    Ok(MatrixRtcDiscoveryDto {
        supported: false,
        livekit_service_url: None,
        source: "none".to_string(),
        detail: "Homeserver does not advertise MatrixRTC / LiveKit (Conduit 0.10.x). Upgrade to Tuwunel/Continuwuity + LiveKit + lk-jwt-service to enable live group calls."
            .to_string(),
    })
}

pub(crate) async fn get_user_presence(user_id: String) -> Result<Option<UserPresenceDto>> {
    let (client, server_name) = engine::current_client()?;
    let target = normalize_user_id(&user_id, &server_name)?;
    let req = matrix_sdk::ruma::api::client::presence::get_presence::v3::Request::new(target.clone());
    match client.send(req).await {
        Ok(res) => {
            let state = match res.presence {
                PresenceState::Online => "online",
                PresenceState::Unavailable => "unavailable",
                PresenceState::Offline => "offline",
                _ => "offline",
            };
            Ok(Some(UserPresenceDto {
                user_id: target.to_string(),
                state: state.to_string(),
                last_active_ago_ms: res.last_active_ago.map(|d| d.as_millis() as i64),
                status_msg: res.status_msg,
                currently_active: res.currently_active.unwrap_or(false),
            }))
        }
        Err(err) => {
            if is_unsupported_or_forbidden_error(&err) {
                Ok(None)
            } else {
                Err(err).context("failed to fetch user presence")
            }
        }
    }
}

pub(crate) async fn set_my_presence(state: String, status_msg: Option<String>) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let Some(my_uid) = client.user_id().map(|u| u.to_owned()) else {
        return Ok(());
    };
    let presence = match state.trim().to_ascii_lowercase().as_str() {
        "online" => PresenceState::Online,
        "unavailable" | "away" => PresenceState::Unavailable,
        "offline" => PresenceState::Offline,
        _ => PresenceState::Online,
    };
    let mut req = matrix_sdk::ruma::api::client::presence::set_presence::v3::Request::new(
        my_uid, presence,
    );
    req.status_msg = status_msg
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    match client.send(req).await {
        Ok(_) => Ok(()),
        Err(err) => {
            if is_unsupported_or_forbidden_error(&err) {
                Ok(())
            } else {
                Err(err).context("failed to set presence")
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn presence_payload_preserves_currently_active_option() {
        let omitted = presence_event_to_json(
            "@bob:example.com",
            &PresenceState::Online,
            Some(500),
            None,
            None,
        );
        assert!(omitted["currently_active"].is_null());
        assert_eq!(omitted["status_msg"], serde_json::Value::Null);

        let active = presence_event_to_json(
            "@bob:example.com",
            &PresenceState::Online,
            Some(0),
            Some("here"),
            Some(true),
        );
        assert_eq!(active["currently_active"], serde_json::json!(true));
        assert_eq!(active["status_msg"], serde_json::json!("here"));
    }

    #[test]
    fn e2_sanitize_sync_error_never_leaks_urls_hostnames_or_tokens() {
        let cases = [
            (
                "error sending request for url (https://example.org/_matrix/client/v3/sync?timeout=20000&access_token=syt_secret): network is unreachable",
                "offline",
            ),
            (
                "error sending request for url (https://matrix.example.org/_matrix/client/v3/sync): operation timed out",
                "timeout",
            ),
            (
                "dns error: failed to lookup address information for https://example.org/_matrix/client/v3/sync",
                "dns",
            ),
            (
                "rustls tls handshake failed for https://example.org/_matrix/client/v3/sync",
                "tls",
            ),
            (
                "http 401 Unauthorized: M_UNKNOWN_TOKEN for https://example.org/_matrix/client/v3/sync",
                "auth",
            ),
            (
                "http 503 Service Unavailable at https://example.org/_matrix/client/v3/sync",
                "server",
            ),
            (
                "unexpected error at http://internal.host:8008/_matrix/client/v3/sync?since=s123",
                "connection",
            ),
        ];

        for (raw, expected) in cases {
            let code = sanitize_sync_error(raw);
            assert_eq!(code, expected, "raw error: {raw}");
            assert!(!code.contains("http://"));
            assert!(!code.contains("https://"));
            assert!(!code.contains("_matrix"));
            assert!(!code.contains("example.org"));
            assert!(!code.contains("syt_secret"));
        }
    }

    #[test]
    fn e2_sync_error_grace_window_stays_silent_before_8s_then_emits_code() {
        let raw = "error sending request for url (https://example.org/_matrix/client/v3/sync): network is unreachable";
        let grace = Duration::from_secs(8);

        assert_eq!(
            sync_error_event_for_elapsed(raw, Duration::from_secs(0), grace),
            "reconnecting"
        );
        assert_eq!(
            sync_error_event_for_elapsed(raw, Duration::from_secs(7), grace),
            "reconnecting"
        );
        assert_eq!(
            sync_error_event_for_elapsed(raw, Duration::from_secs(8), grace),
            "error:offline"
        );
        assert_eq!(
            sync_error_event_for_elapsed(raw, Duration::from_secs(15), grace),
            "error:offline"
        );
    }

    #[test]
    fn e1_ephemeral_receipt_marks_dirty_while_typing_does_not() {
        assert!(is_ephemeral_receipt_json(
            r#"{"type":"m.receipt","content":{"$ev1":{"m.read":{"@alice:example.org":{"ts":1}}}}}"#
        ));
        assert!(!is_ephemeral_receipt_json(
            r#"{"type":"m.typing","content":{"user_ids":["@bob:example.org"]}}"#
        ));
        assert!(!is_ephemeral_receipt_json("not-json"));
    }

    #[test]
    fn e1_steady_state_sync_delta_clears_unread_count_across_devices() {
        use std::collections::HashSet;
        use crate::api::matrix_api::RoomSummaryDto;
        use crate::engine::RoomListCache;

        let mut cache = RoomListCache::default();
        let present: HashSet<String> = ["!dm:example.org"].into_iter().map(String::from).collect();
        cache.commit_refreshed(
            &present,
            vec![RoomSummaryDto {
                id: "!dm:example.org".to_string(),
                display_name: "Bob".to_string(),
                last_message: ".".to_string(),
                unread_count: 1,
                is_direct: true,
                is_encrypted: true,
                encryption_state: "encrypted".to_string(),
                is_admin_room: false,
                is_pinned: false,
                pin_order: None,
                is_invite: false,
                member_count: 2,
                last_timestamp_ms: Some(1000),
                canonical_alias: None,
                topic: None,
                pinned_event_ids: Vec::new(),
                avatar_url: None,
                direct_peer_user_id: Some("@bob:example.org".to_string()),
                can_pin_messages: true,
                can_redact_others: false,
                own_last_read_event_id: None,
                is_marked_unread: false,
                is_archived: false,
            }],
        );

        // Steady-state /v3/sync returns notification_count=0 (e.g. read on another device).
        assert!(cache.is_joined_room_unread_changed("!dm:example.org", 0, 0));
        let changed = cache.apply_sync_room_delta(&["!dm:example.org".to_string()], &[], &[]);
        assert!(changed);
        assert_eq!(cache.plan_refresh(&present), vec!["!dm:example.org".to_string()]);
    }

    #[test]
    fn area_a_call_signal_payload_includes_event_id_and_origin_server_ts() {
        let ev = serde_json::json!({
            "type": "m.call.invite",
            "event_id": "$call_ev_1",
            "origin_server_ts": 1735400000123i64,
            "sender": "@bob:example.org",
            "content": { "call_id": "c1", "lifetime": 60000 }
        });
        let payload = build_call_signal_payload("!dm:example.org", &ev, "@alice:example.org")
            .expect("call invite should emit payload");
        assert_eq!(payload["room_id"], "!dm:example.org");
        assert_eq!(payload["sender_id"], "@bob:example.org");
        assert_eq!(payload["event_type"], "m.call.invite");
        assert_eq!(payload["event_id"], "$call_ev_1");
        assert_eq!(payload["origin_server_ts"], 1735400000123i64);

        // Own events are ignored.
        assert!(build_call_signal_payload("!dm:example.org", &ev, "@bob:example.org").is_none());
        // Non-call events are ignored.
        let msg = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$m1",
            "sender": "@bob:example.org",
            "content": { "body": "." }
        });
        assert!(build_call_signal_payload("!dm:example.org", &msg, "@alice:example.org").is_none());
    }

    #[test]
    fn item9_timeline_sender_check_distinguishes_other_user_from_self() {
        let from_other = r#"{"type":"m.room.message","sender":"@bob:example.org","event_id":"$e1"}"#;
        let from_self = r#"{"type":"m.room.message","sender":"@alice:example.org","event_id":"$e2"}"#;
        assert!(is_notifiable_message_event_from_other_user_json(
            from_other,
            "@alice:example.org"
        ));
        assert!(!is_notifiable_message_event_from_other_user_json(
            from_self,
            "@alice:example.org"
        ));
        assert!(!is_notifiable_message_event_from_other_user_json(
            "not-json",
            "@alice:example.org"
        ));
    }

    #[test]
    fn call_and_non_message_events_are_never_notifiable_messages() {
        let my_uid = "@alice:example.org";
        let notifiable = [
            r#"{"type":"m.room.message","sender":"@bob:example.org","content":{"msgtype":"m.text","body":"hi"}}"#,
            r#"{"type":"m.sticker","sender":"@bob:example.org","content":{"body":"wave"}}"#,
            r#"{"type":"m.room.encrypted","sender":"@bob:example.org","content":{"ciphertext":"xyz"}}"#,
        ];
        for raw in notifiable {
            assert!(
                is_notifiable_message_event_from_other_user_json(raw, my_uid),
                "expected notifiable: {raw}"
            );
        }

        let non_notifiable = [
            r#"{"type":"m.call.hangup","sender":"@bob:example.org","content":{"call_id":"c1"}}"#,
            r#"{"type":"m.call.invite","sender":"@bob:example.org","content":{"call_id":"c1"}}"#,
            r#"{"type":"m.call.sdp_stream_metadata_changed","sender":"@bob:example.org","content":{"call_id":"c1"}}"#,
            r#"{"type":"m.call.reaction","sender":"@bob:example.org","content":{"call_id":"c1","emoji":"👍"}}"#,
            r#"{"type":"m.call.candidates","sender":"@bob:example.org","content":{"call_id":"c1"}}"#,
            r#"{"type":"m.reaction","sender":"@bob:example.org","content":{}}"#,
            r#"{"type":"m.room.redaction","sender":"@bob:example.org","content":{}}"#,
            r#"{"type":"m.room.message","sender":"@bob:example.org","content":{"m.relates_to":{"rel_type":"m.replace","event_id":"$e1"},"body":"* edit"}}"#,
            r#"{"type":"m.room.member","sender":"@bob:example.org","state_key":"@bob:example.org","content":{"membership":"join"}}"#,
            r#"{"type":"m.room.message","sender":"@bob:example.org","state_key":"","content":{"body":"spoofed state"}}"#,
        ];
        for raw in non_notifiable {
            assert!(
                !is_notifiable_message_event_from_other_user_json(raw, my_uid),
                "expected non-notifiable: {raw}"
            );
        }
    }

    #[test]
    fn build_call_signal_payload_forwards_own_termination_and_answer_signals() {
        for allowed in [
            "m.call.hangup",
            "m.call.reject",
            "m.call.answer",
            "m.call.select_answer",
        ] {
            let ev = serde_json::json!({
                "type": allowed,
                "event_id": "$own_call_1",
                "origin_server_ts": 1735400000555i64,
                "sender": "@alice:example.org",
                "content": { "call_id": "c1", "party_id": "p-other" }
            });
            let payload = build_call_signal_payload("!dm:example.org", &ev, "@alice:example.org")
                .unwrap_or_else(|| panic!("own {allowed} must be emitted"));
            assert_eq!(payload["event_type"], allowed);
            assert_eq!(payload["is_own_sender"], serde_json::json!(true));
        }

        for filtered in ["m.call.invite", "m.call.candidates", "m.call.negotiate"] {
            let ev = serde_json::json!({
                "type": filtered,
                "event_id": "$own_call_2",
                "origin_server_ts": 1735400000555i64,
                "sender": "@alice:example.org",
                "content": { "call_id": "c1", "party_id": "p-other" }
            });
            assert!(
                build_call_signal_payload("!dm:example.org", &ev, "@alice:example.org").is_none(),
                "own {filtered} must stay filtered"
            );
        }
    }

    #[test]
    fn item9_sync_updates_clear_local_read_latch_on_other_sender_or_zero_notif() {
        use std::collections::HashSet;
        use crate::api::matrix_api::RoomSummaryDto;
        use crate::engine::{RoomListCache, SyncJoinedRoomUpdate};

        let mut cache = RoomListCache::default();
        let present: HashSet<String> = ["!dm:example.org"].into_iter().map(String::from).collect();
        cache.commit_refreshed(
            &present,
            vec![RoomSummaryDto {
                id: "!dm:example.org".to_string(),
                display_name: "Bob".to_string(),
                last_message: "hi".to_string(),
                unread_count: 2,
                is_direct: true,
                is_encrypted: true,
                encryption_state: "encrypted".to_string(),
                is_admin_room: false,
                is_pinned: false,
                pin_order: None,
                is_invite: false,
                member_count: 2,
                last_timestamp_ms: Some(1000),
                canonical_alias: None,
                topic: None,
                pinned_event_ids: Vec::new(),
                avatar_url: None,
                direct_peer_user_id: Some("@bob:example.org".to_string()),
                can_pin_messages: true,
                can_redact_others: false,
                own_last_read_event_id: None,
                is_marked_unread: false,
                is_archived: false,
            }],
        );

        cache.mark_room_locally_read("!dm:example.org");
        assert_eq!(cache.summaries["!dm:example.org"].unread_count, 0);

        // Own event echo with stale notification_count=2 keeps latch intact.
        let own_ev = r#"{"type":"m.room.message","sender":"@alice:example.org","event_id":"$e2"}"#;
        let _ = cache.apply_sync_room_updates(
            &[SyncJoinedRoomUpdate {
                room_id: "!dm:example.org".to_string(),
                has_content_change: true,
                has_other_message_event: is_notifiable_message_event_from_other_user_json(
                    own_ev,
                    "@alice:example.org",
                ),
                is_limited: false,
                notification_count: 2,
                highlight_count: 0,
            }],
            &[],
            &[],
        );
        assert!(cache.is_room_locally_read("!dm:example.org"));

        // Peer m.call.hangup with server .m.rule.encrypted bump keeps latch intact.
        let call_hangup = r#"{"type":"m.call.hangup","sender":"@bob:example.org","event_id":"$h1","content":{"call_id":"c1"}}"#;
        let _ = cache.apply_sync_room_updates(
            &[SyncJoinedRoomUpdate {
                room_id: "!dm:example.org".to_string(),
                has_content_change: false,
                has_other_message_event: is_notifiable_message_event_from_other_user_json(
                    call_hangup,
                    "@alice:example.org",
                ),
                is_limited: false,
                notification_count: 3,
                highlight_count: 0,
            }],
            &[],
            &[],
        );
        assert!(cache.is_room_locally_read("!dm:example.org"));

        // Incoming real message from @bob:example.org clears latch and surfaces real unread_count=1.
        let other_ev = r#"{"type":"m.room.message","sender":"@bob:example.org","event_id":"$e3"}"#;
        let changed = cache.apply_sync_room_updates(
            &[SyncJoinedRoomUpdate {
                room_id: "!dm:example.org".to_string(),
                has_content_change: true,
                has_other_message_event: is_notifiable_message_event_from_other_user_json(
                    other_ev,
                    "@alice:example.org",
                ),
                is_limited: false,
                notification_count: 1,
                highlight_count: 0,
            }],
            &[],
            &[],
        );
        assert!(changed);
        assert!(!cache.is_room_locally_read("!dm:example.org"));
    }
}
