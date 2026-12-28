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

/// Fail-closed guard: never queue or send a message while the room's
/// encryption state is unknown.
pub(crate) async fn ensure_encryption_known(room: &Room) -> Result<()> {
    let state = room
        .latest_encryption_state()
        .await
        .context("failed to determine room encryption state")?;
    check_encryption_state_allowed(state)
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
            if let Ok(AnyMessageLikeEventContent::RoomMessage(msg)) = serialized_event.deserialize()
            {
                let reply_to = match &msg.relates_to {
                    Some(Relation::Reply(r)) => Some(r.in_reply_to.event_id.to_string()),
                    _ => None,
                };
                let is_media = matches!(
                    msg.msgtype,
                    matrix_sdk::ruma::events::room::message::MessageType::Image(_)
                        | matrix_sdk::ruma::events::room::message::MessageType::Video(_)
                        | matrix_sdk::ruma::events::room::message::MessageType::Audio(_)
                        | matrix_sdk::ruma::events::room::message::MessageType::File(_)
                );
                return (msg.body().to_string(), reply_to, status, err_msg, is_media);
            }
            let (raw, _) = serialized_event.raw();
            if let Ok(val) = serde_json::from_str::<serde_json::Value>(raw.json().get()) {
                let body = val
                    .get("body")
                    .and_then(|v| v.as_str())
                    .unwrap_or_default()
                    .to_string();
                let reply_to = val
                    .get("m.relates_to")
                    .and_then(|v| v.get("m.in_reply_to"))
                    .and_then(|v| v.get("event_id"))
                    .and_then(|v| v.as_str())
                    .map(|s| s.to_string());
                let msgtype = val
                    .get("msgtype")
                    .and_then(|v| v.as_str())
                    .unwrap_or_default();
                let is_media = matches!(msgtype, "m.image" | "m.video" | "m.audio" | "m.file");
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
}
