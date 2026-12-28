use std::time::Duration;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::Room;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::RoomId;
use matrix_sdk::sync::{RoomUpdates, State};

use crate::engine;
use crate::frb_generated::StreamSink;

use matrix_sdk::ruma::events::presence::PresenceEvent;
use matrix_sdk::ruma::events::typing::SyncTypingEvent;
use matrix_sdk::ruma::presence::PresenceState;

use super::matrix_api::{
    MatrixRtcDiscoveryDto, TurnServerDto, UserPresenceDto, build_http_client,
    is_unsupported_or_forbidden_error, normalize_user_id,
};

fn collect_sync_room_updates(
    rooms: &RoomUpdates,
) -> (Vec<(String, bool, u64, u64)>, Vec<String>, Vec<String>) {
    let mut joined = Vec::with_capacity(rooms.joined.len());
    for (rid, upd) in &rooms.joined {
        let has_state = match &upd.state {
            State::Before(events) | State::After(events) => !events.is_empty(),
        };
        let has_content =
            !upd.timeline.events.is_empty() || has_state || !upd.account_data.is_empty();
        joined.push((
            rid.to_string(),
            has_content,
            upd.unread_notifications.notification_count,
            upd.unread_notifications.highlight_count,
        ));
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
                let Ok(value) = serde_json::from_str::<serde_json::Value>(raw.json().get()) else {
                    return;
                };
                let Some(ev_type) = value.get("type").and_then(|v| v.as_str()) else {
                    return;
                };
                if !ev_type.starts_with("m.call.") {
                    return;
                }
                let sender = value
                    .get("sender")
                    .and_then(|v| v.as_str())
                    .unwrap_or_default();
                if sender == my_uid {
                    return;
                }
                let payload = serde_json::json!({
                    "room_id": room.room_id().to_string(),
                    "sender_id": sender,
                    "event_type": ev_type,
                    "content": value.get("content").cloned().unwrap_or(serde_json::Value::Null),
                });
                if engine::is_active(&active_uid, my_epoch) {
                    let _ = call_sink.add(format!("call:{payload}"));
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

    if !engine::is_active(&active_uid, my_epoch) {
        client.remove_event_handler(call_handle);
        client.remove_event_handler(typing_handle);
        client.remove_event_handler(presence_handle);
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

    let mut settings = SyncSettings::default().timeout(Duration::from_secs(0));
    match client.sync_once(settings.clone()).await {
        Ok(response) => {
            if !engine::is_active(&active_uid, my_epoch) {
                sq_task.abort();
                client.remove_event_handler(call_handle);
                client.remove_event_handler(typing_handle);
                client.remove_event_handler(presence_handle);
                return Ok(());
            }
            client.send_queue().enable_upload_progress(true);
            client.send_queue().set_enabled(true).await;
            let (joined, invited, left) = collect_sync_room_updates(&response.rooms);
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
                return Ok(());
            }
            eprintln!(
                "[BRISK_SYNC] rooms={} initial sync_once failed: {e}",
                client.rooms().len()
            );
            let _ = sink.add(format!("error:{e}"));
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
                        client.send_queue().enable_upload_progress(true);
                        client.send_queue().set_enabled(true).await;
                        settings = SyncSettings::default()
                            .timeout(Duration::from_secs(20))
                            .token(response.next_batch);
                        let _ = sink.add("syncing".to_string());
                    }
                    Err(e) => {
                        let _ = sink.add(format!("error:{e}"));
                        tokio::time::sleep(Duration::from_secs(3)).await;
                    }
                }
            }
        }
    }

    sq_task.abort();
    client.remove_event_handler(call_handle);
    client.remove_event_handler(typing_handle);
    client.remove_event_handler(presence_handle);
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
}
