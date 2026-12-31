use anyhow::{Context, Result, anyhow};
use matrix_sdk::ruma::RoomId;
use matrix_sdk::ruma::events::AnyMessageLikeEventContent;
use matrix_sdk::ruma::events::room::message::Relation;
use matrix_sdk::send_queue::{LocalEchoContent, RoomSendQueueUpdate, SendQueueUpdate};
use matrix_sdk::{Client, EncryptionState, Room};

use crate::engine;

use super::matrix_api::PendingSendDto;

pub(crate) fn check_encryption_state_allowed(state: EncryptionState) -> Result<()> {
    if matches!(state, EncryptionState::Unknown) {
        return Err(anyhow!(
            "Cannot send message: room encryption state is unknown. Sync first and retry."
        ));
    }
    Ok(())
}

/// Fail-closed guard: resolves the room's encryption state and rejects
/// `EncryptionState::Unknown` so callers never send or forward while
/// encryption state is undetermined.
pub(crate) async fn resolve_known_encryption_state(room: &Room) -> Result<EncryptionState> {
    let state = room
        .latest_encryption_state()
        .await
        .context("failed to determine room encryption state")?;
    if state.is_unknown() {
        check_encryption_state_allowed(state)?;
        unreachable!();
    }
    Ok(state)
}

/// Fail-closed guard: never queue or send a message while the room's
/// encryption state is unknown.
pub(crate) async fn ensure_encryption_known(room: &Room) -> Result<()> {
    resolve_known_encryption_state(room).await.map(|_| ())
}

pub(crate) fn classify_send_error(is_recoverable: bool) -> &'static str {
    if is_recoverable {
        "paused_transient"
    } else {
        "failed_permanent"
    }
}

pub(crate) fn pending_status_from_echo(has_wedge_error: bool, queue_enabled: bool) -> &'static str {
    if has_wedge_error {
        "failed_permanent"
    } else if queue_enabled {
        "sending"
    } else {
        "paused_transient"
    }
}

fn extract_pending_edit_or_message_fields(
    msg: &matrix_sdk::ruma::events::room::message::RoomMessageEventContent,
) -> (String, Option<String>, bool) {
    let reply_to = match &msg.relates_to {
        Some(Relation::Reply(r)) => Some(r.in_reply_to.event_id.to_string()),
        _ => None,
    };
    let effective_msgtype = match &msg.relates_to {
        Some(Relation::Replacement(rep)) => &rep.new_content.msgtype,
        _ => &msg.msgtype,
    };
    let body = match &msg.relates_to {
        Some(Relation::Replacement(rep)) => rep.new_content.msgtype.body().to_string(),
        _ => msg.body().to_string(),
    };
    let is_media = matches!(
        effective_msgtype,
        matrix_sdk::ruma::events::room::message::MessageType::Image(_)
            | matrix_sdk::ruma::events::room::message::MessageType::Video(_)
            | matrix_sdk::ruma::events::room::message::MessageType::Audio(_)
            | matrix_sdk::ruma::events::room::message::MessageType::File(_)
    );
    (body, reply_to, is_media)
}

fn extract_pending_raw_json_fields(val: &serde_json::Value) -> (String, Option<String>, bool) {
    let rel_type = val
        .get("m.relates_to")
        .and_then(|v| v.get("rel_type"))
        .and_then(|v| v.as_str());

    if rel_type == Some("m.annotation") {
        let key = val
            .get("m.relates_to")
            .and_then(|v| v.get("key"))
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_string();
        return (key, None, false);
    }

    let is_replacement = rel_type == Some("m.replace");
    let body = if is_replacement {
        if let Some(new_body) = val
            .get("m.new_content")
            .and_then(|nc| nc.get("body"))
            .and_then(|v| v.as_str())
        {
            new_body.to_string()
        } else {
            let fallback = val
                .get("body")
                .and_then(|v| v.as_str())
                .unwrap_or_default();
            fallback.strip_prefix("* ").unwrap_or(fallback).to_string()
        }
    } else {
        val.get("body")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_string()
    };

    let reply_to = val
        .get("m.relates_to")
        .and_then(|v| v.get("m.in_reply_to"))
        .and_then(|v| v.get("event_id"))
        .and_then(|v| v.as_str())
        .map(|s| s.to_string());
    let msgtype = if is_replacement {
        val.get("m.new_content")
            .and_then(|nc| nc.get("msgtype"))
            .and_then(|v| v.as_str())
            .or_else(|| val.get("msgtype").and_then(|v| v.as_str()))
            .unwrap_or_default()
    } else {
        val.get("msgtype")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
    };
    let is_media = matches!(msgtype, "m.image" | "m.video" | "m.audio" | "m.file");
    (body, reply_to, is_media)
}

fn extract_echo_fields(
    content: &LocalEchoContent,
    queue_enabled: bool,
) -> (String, Option<String>, String, Option<String>, bool) {
    match content {
        LocalEchoContent::Event {
            serialized_event,
            send_error,
            ..
        } => {
            let status = pending_status_from_echo(send_error.is_some(), queue_enabled).to_string();
            let err_msg = send_error.as_ref().map(|e| e.to_string());
            match serialized_event.deserialize() {
                Ok(AnyMessageLikeEventContent::RoomMessage(msg)) => {
                    let (body, reply_to, is_media) = extract_pending_edit_or_message_fields(&msg);
                    return (body, reply_to, status, err_msg, is_media);
                }
                Ok(AnyMessageLikeEventContent::Reaction(react)) => {
                    return (react.relates_to.key, None, status, err_msg, false);
                }
                _ => {}
            }
            let (raw, _) = serialized_event.raw();
            if let Ok(val) = serde_json::from_str::<serde_json::Value>(raw.json().get()) {
                let (body, reply_to, is_media) = extract_pending_raw_json_fields(&val);
                return (body, reply_to, status, err_msg, is_media);
            }
            (String::new(), None, status, err_msg, false)
        }
        LocalEchoContent::React { key, .. } => (
            key.clone(),
            None,
            pending_status_from_echo(false, queue_enabled).to_string(),
            None,
            false,
        ),
        LocalEchoContent::Redaction {
            redacts,
            send_error,
            ..
        } => (
            format!("Delete {redacts}"),
            None,
            pending_status_from_echo(send_error.is_some(), queue_enabled).to_string(),
            send_error.as_ref().map(|e| e.to_string()),
            false,
        ),
    }
}

pub(crate) fn send_queue_update_to_json(ev: SendQueueUpdate) -> Option<String> {
    let room_id = ev.room_id.to_string();
    let payload = match ev.update {
        RoomSendQueueUpdate::NewLocalEvent(echo) => {
            let (body, reply_to, status, error, is_media) =
                extract_echo_fields(&echo.content, true);
            serde_json::json!({
                "kind": "new_local_event",
                "room_id": room_id,
                "transaction_id": echo.transaction_id.to_string(),
                "body": body,
                "reply_to_event_id": reply_to,
                "status": status,
                "error": error,
                "is_media": is_media,
            })
        }
        RoomSendQueueUpdate::SentEvent {
            transaction_id,
            event_id,
        } => {
            engine::mark_room_dirty(&room_id);
            serde_json::json!({
                "kind": "sent_event",
                "room_id": room_id,
                "transaction_id": transaction_id.to_string(),
                "event_id": event_id.to_string(),
            })
        }
        RoomSendQueueUpdate::CancelledLocalEvent { transaction_id } => {
            serde_json::json!({
                "kind": "cancelled_local_event",
                "room_id": room_id,
                "transaction_id": transaction_id.to_string(),
            })
        }
        RoomSendQueueUpdate::SendError {
            transaction_id,
            error,
            is_recoverable,
        } => {
            let status = classify_send_error(is_recoverable);
            serde_json::json!({
                "kind": "send_error",
                "room_id": room_id,
                "transaction_id": transaction_id.to_string(),
                "is_recoverable": is_recoverable,
                "status": status,
                "error": error.to_string(),
            })
        }
        RoomSendQueueUpdate::RetryEvent { transaction_id } => {
            serde_json::json!({
                "kind": "retry_event",
                "room_id": room_id,
                "transaction_id": transaction_id.to_string(),
                "status": "sending",
            })
        }
        RoomSendQueueUpdate::MediaUpload {
            related_to,
            progress,
            file,
            ..
        } => {
            let fraction = if progress.total > 0 {
                (progress.current as f64 / progress.total as f64).clamp(0.0, 1.0)
            } else {
                0.0
            };
            serde_json::json!({
                "kind": "media_upload",
                "room_id": room_id,
                "transaction_id": related_to.to_string(),
                "progress": fraction,
                "uploaded": file.is_some(),
            })
        }
        RoomSendQueueUpdate::ReplacedLocalEvent { .. } => return None,
    };
    Some(payload.to_string())
}

pub(crate) async fn list_pending_sends(room_id: String) -> Result<Vec<PendingSendDto>> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let Some(room) = client.get_room(rid) else {
        return Ok(Vec::new());
    };
    let sq = room.send_queue();
    let enabled = sq.is_enabled() && client.send_queue().is_enabled();
    let (echoes, _rx) = sq
        .subscribe()
        .await
        .context("failed to read room send queue")?;
    Ok(echoes
        .into_iter()
        .map(|echo| {
            let (body, reply_to_event_id, status, error, is_media) =
                extract_echo_fields(&echo.content, enabled);
            PendingSendDto {
                room_id: room_id.clone(),
                transaction_id: echo.transaction_id.to_string(),
                body,
                reply_to_event_id,
                status,
                error,
                is_media,
            }
        })
        .collect())
}

pub(crate) async fn retry_pending_send(room_id: String, transaction_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let sq = room.send_queue();
    let (echoes, _rx) = sq
        .subscribe()
        .await
        .context("failed to read room send queue")?;
    if let Some(echo) = echoes
        .into_iter()
        .find(|e| e.transaction_id.as_str() == transaction_id)
    {
        if let LocalEchoContent::Event {
            send_handle,
            send_error,
            ..
        }
        | LocalEchoContent::Redaction {
            send_handle,
            send_error,
            ..
        } = echo.content
        {
            if send_error.is_some() {
                send_handle
                    .unwedge()
                    .await
                    .context("failed to unwedge pending send")?;
            }
        }
    }
    sq.set_enabled(true);
    client.send_queue().set_enabled(true).await;
    Ok(())
}

pub(crate) async fn cancel_pending_send(room_id: String, transaction_id: String) -> Result<bool> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let Some(room) = client.get_room(rid) else {
        return Ok(false);
    };
    let sq = room.send_queue();
    let (echoes, _rx) = sq
        .subscribe()
        .await
        .context("failed to read room send queue")?;
    let Some(echo) = echoes
        .into_iter()
        .find(|e| e.transaction_id.as_str() == transaction_id)
    else {
        return Ok(false);
    };
    let handle = match echo.content {
        LocalEchoContent::Event { send_handle, .. }
        | LocalEchoContent::React { send_handle, .. }
        | LocalEchoContent::Redaction { send_handle, .. } => send_handle,
    };
    let aborted = handle
        .abort()
        .await
        .context("failed to cancel pending send")?;
    Ok(aborted)
}

pub(crate) fn sum_pending_echo_counts(counts: impl IntoIterator<Item = usize>) -> u32 {
    let total: usize = counts.into_iter().fold(0usize, usize::saturating_add);
    u32::try_from(total).unwrap_or(u32::MAX)
}

pub(crate) async fn count_pending_sends() -> Result<u32> {
    let Ok((client, _)) = engine::current_client() else {
        return Ok(0);
    };
    let all = client
        .send_queue()
        .local_echoes()
        .await
        .context("failed to read pending send queues")?;
    Ok(sum_pending_echo_counts(all.values().map(|v| v.len())))
}

pub(crate) async fn activate_client_send_queue(client: &Client) {
    client.send_queue().enable_upload_progress(true);
    client.send_queue().set_enabled(true).await;
    client
        .send_queue()
        .respawn_tasks_for_rooms_with_unsent_requests()
        .await;
}

/// Disables the send queue and aborts every queued local echo before logout
/// so unsent messages never send with a revoked token or leak after sign-out.
pub(crate) async fn abort_all_pending_and_disable(client: &Client) {
    client.send_queue().set_enabled(false).await;
    if let Ok(all) = client.send_queue().local_echoes().await {
        for (_rid, echoes) in all {
            for echo in echoes {
                let handle = match echo.content {
                    LocalEchoContent::Event { send_handle, .. }
                    | LocalEchoContent::React { send_handle, .. }
                    | LocalEchoContent::Redaction { send_handle, .. } => send_handle,
                };
                let _ = handle.abort().await;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encryption_unknown_state_fails_closed() {
        assert!(check_encryption_state_allowed(EncryptionState::Unknown).is_err());
        assert!(check_encryption_state_allowed(EncryptionState::Encrypted).is_ok());
        assert!(check_encryption_state_allowed(EncryptionState::NotEncrypted).is_ok());
    }

    #[test]
    fn error_and_echo_status_classification_matches_contract() {
        assert_eq!(classify_send_error(true), "paused_transient");
        assert_eq!(classify_send_error(false), "failed_permanent");
        assert_eq!(pending_status_from_echo(true, true), "failed_permanent");
        assert_eq!(pending_status_from_echo(true, false), "failed_permanent");
        assert_eq!(pending_status_from_echo(false, true), "sending");
        assert_eq!(pending_status_from_echo(false, false), "paused_transient");
    }

    #[test]
    fn pending_send_dto_holds_expected_fields() {
        let dto = PendingSendDto {
            room_id: "!r:example.com".to_string(),
            transaction_id: "txn-123".to_string(),
            body: "hello".to_string(),
            reply_to_event_id: Some("$orig".to_string()),
            status: classify_send_error(false).to_string(),
            error: Some("M_FORBIDDEN".to_string()),
            is_media: false,
        };
        assert_eq!(dto.transaction_id, "txn-123");
        assert_eq!(dto.status, "failed_permanent");
        assert_eq!(dto.reply_to_event_id.as_deref(), Some("$orig"));
        assert!(!dto.is_media);
    }

    #[test]
    fn sum_pending_echo_counts_handles_empty_multiple_and_saturation() {
        assert_eq!(sum_pending_echo_counts([]), 0);
        assert_eq!(sum_pending_echo_counts([1, 3, 2]), 6);
        assert_eq!(sum_pending_echo_counts([usize::MAX, 10]), u32::MAX);
    }

    #[tokio::test]
    async fn bug_a2_10_offline_edit_pending_preview_uses_clean_new_content_body() {
        use matrix_sdk::authentication::matrix::MatrixSession;
        use matrix_sdk::ruma::events::room::message::{
            ReplacementMetadata, RoomMessageEventContent,
        };
        use matrix_sdk::ruma::{OwnedDeviceId, OwnedEventId, OwnedRoomId, OwnedUserId};
        use matrix_sdk::{RoomInfo, RoomState, SessionMeta, SessionTokens, StateChanges};

        let dir = std::env::temp_dir().join(format!(
            "brisk_sq_edit_preview_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();

        let user_id: OwnedUserId = "@sq_edit_test:example.org".parse().unwrap();
        let device_id: OwnedDeviceId = "SQ_EDIT_DEV".into();
        let room_id: OwnedRoomId = "!sq_edit_room:example.org".parse().unwrap();
        let make_session = || MatrixSession {
            meta: SessionMeta {
                user_id: user_id.clone(),
                device_id: device_id.clone(),
            },
            tokens: SessionTokens {
                access_token: "tok_sq_edit".to_string(),
                refresh_token: None,
            },
        };

        {
            let seed = Client::builder()
                .homeserver_url("http://127.0.0.1:1")
                .sqlite_store(&dir, None)
                .build()
                .await
                .unwrap();
            seed.restore_session(make_session()).await.unwrap();
            let mut changes = StateChanges::default();
            changes.add_room(RoomInfo::new(&room_id, RoomState::Joined));
            seed.state_store().save_changes(&changes).await.unwrap();
        }

        let client = Client::builder()
            .homeserver_url("http://127.0.0.1:1")
            .sqlite_store(&dir, None)
            .build()
            .await
            .unwrap();
        client.restore_session(make_session()).await.unwrap();
        client.send_queue().set_enabled(false).await;

        let room = client.get_room(&room_id).expect("room loaded");
        let target_id: OwnedEventId = "$orig_msg:example.org".parse().unwrap();
        let replacement = RoomMessageEventContent::text_plain("new clean body")
            .make_replacement(ReplacementMetadata::new(target_id, None));

        // Sanity check: Matrix SDK generates "* new clean body" as fallback top-level body.
        assert_eq!(replacement.body(), "* new clean body");

        room.send_queue()
            .send(replacement.into())
            .await
            .expect("queue offline edit");

        let (echoes, _rx) = room.send_queue().subscribe().await.unwrap();
        assert_eq!(echoes.len(), 1);
        let (body, reply_to, status, _err, is_media) =
            extract_echo_fields(&echoes[0].content, false);

        let _ = std::fs::remove_dir_all(&dir);

        assert_eq!(
            body, "new clean body",
            "offline edit PendingSendDto.body must show m.new_content.body, not fallback '* new clean body'"
        );
        assert_eq!(reply_to, None);
        assert_eq!(status, "paused_transient");
        assert!(!is_media);
    }

    #[test]
    fn bug_a2_10_pending_preview_preserves_literal_asterisks_and_handles_raw_fallbacks() {
        use matrix_sdk::ruma::OwnedEventId;
        use matrix_sdk::ruma::events::room::message::{
            ReplacementMetadata, RoomMessageEventContent,
        };

        // 1. Intentional edit to a bullet line must preserve "* bullet edit" (no double-strip).
        let target_id: OwnedEventId = "$orig:example.org".parse().unwrap();
        let bullet_edit = RoomMessageEventContent::text_plain("* bullet edit")
            .make_replacement(ReplacementMetadata::new(target_id, None));
        assert_eq!(bullet_edit.body(), "* * bullet edit");
        let (body, _, is_media) = extract_pending_edit_or_message_fields(&bullet_edit);
        assert_eq!(body, "* bullet edit");
        assert!(!is_media);

        // 2. Normal (non-edit) message starting with "* " must NOT be stripped.
        let normal_bullet = RoomMessageEventContent::text_plain("* buy milk");
        let (body, _, _) = extract_pending_edit_or_message_fields(&normal_bullet);
        assert_eq!(body, "* buy milk");

        // 3. Raw JSON m.replace with m.new_content.body reads m.new_content.body.
        let raw_with_new = serde_json::json!({
            "msgtype": "m.text",
            "body": "* revised text",
            "m.new_content": {
                "msgtype": "m.text",
                "body": "revised text"
            },
            "m.relates_to": {
                "rel_type": "m.replace",
                "event_id": "$orig:example.org"
            }
        });
        let (body, _, _) = extract_pending_raw_json_fields(&raw_with_new);
        assert_eq!(body, "revised text");

        // 4. Raw JSON m.replace without m.new_content strips single fallback "* " prefix.
        let raw_fallback_only = serde_json::json!({
            "msgtype": "m.text",
            "body": "* fallback only",
            "m.relates_to": {
                "rel_type": "m.replace",
                "event_id": "$orig:example.org"
            }
        });
        let (body, _, _) = extract_pending_raw_json_fields(&raw_fallback_only);
        assert_eq!(body, "fallback only");

        // 5. Raw JSON m.annotation extracts reaction key cleanly.
        let raw_react = serde_json::json!({
            "m.relates_to": {
                "rel_type": "m.annotation",
                "event_id": "$orig:example.org",
                "key": "🔥"
            }
        });
        let (body, _, _) = extract_pending_raw_json_fields(&raw_react);
        assert_eq!(body, "🔥");
    }
}
