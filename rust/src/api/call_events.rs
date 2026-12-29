use std::time::Duration;

use matrix_sdk::Room;
use matrix_sdk::ruma::events::AnySyncTimelineEvent;
use matrix_sdk::ruma::events::room::encrypted::OriginalSyncRoomEncryptedEvent;
use matrix_sdk::ruma::serde::Raw;

/// Bounded retry delays (ms) when an encrypted `m.room.encrypted` event fails
/// initial decryption because the Megolm room key is still in flight via
/// to-device messaging or key backup download.
pub(crate) const ENCRYPTED_CALL_RETRY_DELAYS_MS: &[u64] = &[250, 750, 1500];

/// Outer envelope metadata preserved from an `m.room.encrypted` event in case
/// the decrypted inner JSON omits `event_id`, `origin_server_ts`, or `sender`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct EncryptedEnvelope {
    pub event_id: Option<String>,
    pub origin_server_ts: Option<i64>,
    pub sender: Option<String>,
}

/// Maximum age (ms) for an undecrypted `m.room.encrypted` event to trigger the
/// late-decryption call retry path. Prevents spawning key-backup download storms
/// on historical undecrypted chat messages during fresh login / initial sync.
pub(crate) const ENCRYPTED_CALL_MAX_AGE_MS: i64 = 180_000;

/// Returns `true` when an encrypted event's `origin_server_ts` is recent enough
/// to plausibly be a live `m.call.*` event (within [ENCRYPTED_CALL_MAX_AGE_MS],
/// allowing modest forward clock skew).
pub(crate) fn is_recent_encrypted_call_candidate(
    origin_server_ts: Option<i64>,
    now_ms: i64,
) -> bool {
    let Some(ts) = origin_server_ts else {
        return false;
    };
    let age_ms = now_ms.saturating_sub(ts);
    age_ms <= ENCRYPTED_CALL_MAX_AGE_MS && age_ms >= -ENCRYPTED_CALL_MAX_AGE_MS
}

/// Returns `true` when [ev_type] is a Matrix VoIP signaling event (`m.call.*`).
pub(crate) fn is_call_event_type(ev_type: &str) -> bool {
    ev_type.starts_with("m.call.")
}

/// Returns `true` when [ev_type] is an undecrypted Matrix room event.
pub(crate) fn is_encrypted_event_type(ev_type: &str) -> bool {
    ev_type == "m.room.encrypted"
}

/// Extracts envelope metadata from an `m.room.encrypted` JSON event value.
pub(crate) fn extract_encrypted_envelope(value: &serde_json::Value) -> Option<EncryptedEnvelope> {
    let ev_type = value.get("type").and_then(|v| v.as_str())?;
    if !is_encrypted_event_type(ev_type) {
        return None;
    }
    let event_id = value
        .get("event_id")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned);
    let origin_server_ts = value.get("origin_server_ts").and_then(|v| v.as_i64());
    let sender = value
        .get("sender")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned);
    Some(EncryptedEnvelope {
        event_id,
        origin_server_ts,
        sender,
    })
}

/// Extracts a normalized `m.call.*` JSON payload (including `event_id` and
/// `origin_server_ts`) from a parsed Matrix timeline event JSON value.
///
/// Returns `None` if the event is not `m.call.*`, was sent by [my_user_id], or
/// lacks a valid JSON object `content`.
pub(crate) fn extract_call_payload_value(
    value: &serde_json::Value,
    room_id: &str,
    my_user_id: &str,
    fallback_event_id: Option<&str>,
    fallback_origin_server_ts: Option<i64>,
    fallback_sender: Option<&str>,
) -> Option<serde_json::Value> {
    let ev_type = value.get("type").and_then(|v| v.as_str())?;
    if !is_call_event_type(ev_type) {
        return None;
    }

    // Authenticated outer envelope fields take priority over inner decrypted JSON
    // (defense-in-depth against inner payload sender/event_id/timestamp spoofing).
    let sender = fallback_sender
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| {
            value
                .get("sender")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
        })?;

    if sender == my_user_id {
        return None;
    }

    let content = value.get("content")?;
    if !content.is_object() {
        return None;
    }

    let event_id = fallback_event_id
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or_else(|| {
            value
                .get("event_id")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
        });

    let origin_server_ts = fallback_origin_server_ts
        .or_else(|| value.get("origin_server_ts").and_then(|v| v.as_i64()));

    let mut payload = serde_json::json!({
        "room_id": room_id,
        "sender_id": sender,
        "event_type": ev_type,
        "content": content.clone(),
    });
    if let Some(obj) = payload.as_object_mut() {
        if let Some(id) = event_id {
            obj.insert("event_id".to_string(), serde_json::Value::String(id.to_string()));
        }
        if let Some(ts) = origin_server_ts {
            obj.insert("origin_server_ts".to_string(), serde_json::json!(ts));
        }
    }
    Some(payload)
}

/// Convenience helper for parsing a raw JSON string directly into a normalized
/// `call:<json>` sink message when it is already a plaintext `m.call.*` event.
#[cfg(test)]
pub(crate) fn extract_call_sink_message_from_str(
    raw_json: &str,
    room_id: &str,
    my_user_id: &str,
) -> Option<String> {
    let value: serde_json::Value = serde_json::from_str(raw_json).ok()?;
    let payload = extract_call_payload_value(&value, room_id, my_user_id, None, None, None)?;
    Some(format!("call:{payload}"))
}

/// Resolves a live sync timeline event into a `call:<json>` message for Dart.
///
/// - If the event is already plaintext `m.call.*`, extracts it with `event_id`
///   and `origin_server_ts`.
/// - If the event arrived undecrypted as `m.room.encrypted` (common on the
///   first encrypted call in a DM while Megolm room keys are still arriving),
///   attempts immediate decryption via `room.decrypt_event`, optionally pulls
///   room keys from key backup when enabled, and retries briefly across
///   [ENCRYPTED_CALL_RETRY_DELAYS_MS] so the first `m.call.invite` is not
///   silently dropped.
pub(crate) async fn resolve_call_signal_message(
    raw: &Raw<AnySyncTimelineEvent>,
    room: &Room,
    my_user_id: &str,
) -> Option<String> {
    let raw_str = raw.json().get();
    let value: serde_json::Value = serde_json::from_str(raw_str).ok()?;
    let ev_type = value.get("type").and_then(|v| v.as_str())?;
    let room_id = room.room_id().to_string();

    if is_call_event_type(ev_type) {
        let payload = extract_call_payload_value(&value, &room_id, my_user_id, None, None, None)?;
        return Some(format!("call:{payload}"));
    }

    if !is_encrypted_event_type(ev_type) {
        return None;
    }

    let envelope = extract_encrypted_envelope(&value)?;
    if envelope.sender.as_deref() == Some(my_user_id) {
        return None;
    }

    let enc_raw: Raw<OriginalSyncRoomEncryptedEvent> = serde_json::from_str(raw_str).ok()?;
    let decrypted_val = decrypt_with_retry(room, &enc_raw).await?;
    let payload = extract_call_payload_value(
        &decrypted_val,
        &room_id,
        my_user_id,
        envelope.event_id.as_deref(),
        envelope.origin_server_ts,
        envelope.sender.as_deref(),
    )?;
    Some(format!("call:{payload}"))
}

async fn try_decrypt_once(
    room: &Room,
    enc_raw: &Raw<OriginalSyncRoomEncryptedEvent>,
) -> Option<serde_json::Value> {
    let timeline_ev = room.decrypt_event(enc_raw, None).await.ok()?;
    let parsed: serde_json::Value = serde_json::from_str(timeline_ev.raw().json().get()).ok()?;
    let ev_type = parsed.get("type").and_then(|v| v.as_str())?;
    if is_encrypted_event_type(ev_type) {
        None
    } else {
        Some(parsed)
    }
}

async fn decrypt_with_retry(
    room: &Room,
    enc_raw: &Raw<OriginalSyncRoomEncryptedEvent>,
) -> Option<serde_json::Value> {
    if let Some(decrypted) = try_decrypt_once(room, enc_raw).await {
        return Some(decrypted);
    }

    // Attempt key-backup download once if backups are active on this client.
    let client = room.client();
    let encryption = client.encryption();
    let backups = encryption.backups();
    if backups.are_enabled().await {
        if backups.download_room_keys_for_room(room.room_id()).await.is_ok() {
            if let Some(decrypted) = try_decrypt_once(room, enc_raw).await {
                return Some(decrypted);
            }
        }
    }

    // Wait briefly for in-flight to-device Megolm room key shares to land.
    for &delay_ms in ENCRYPTED_CALL_RETRY_DELAYS_MS {
        tokio::time::sleep(Duration::from_millis(delay_ms)).await;
        if let Some(decrypted) = try_decrypt_once(room, enc_raw).await {
            return Some(decrypted);
        }
    }

    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_plaintext_call_invite_with_event_id_and_origin_ts() {
        let raw = serde_json::json!({
            "type": "m.call.invite",
            "event_id": "$ev1:example.com",
            "origin_server_ts": 1735400000123_i64,
            "sender": "@alice:example.com",
            "content": {
                "call_id": "call-1",
                "party_id": "party-1",
                "version": "1",
                "lifetime": 60000,
                "offer": {"type": "offer", "sdp": "v=0\r\nm=audio 9\r\n"}
            }
        });

        let payload = extract_call_payload_value(
            &raw,
            "!room:example.com",
            "@bob:example.com",
            None,
            None,
            None,
        )
        .expect("should extract invite");

        assert_eq!(payload["room_id"], "!room:example.com");
        assert_eq!(payload["sender_id"], "@alice:example.com");
        assert_eq!(payload["event_type"], "m.call.invite");
        assert_eq!(payload["event_id"], "$ev1:example.com");
        assert_eq!(payload["origin_server_ts"], 1735400000123_i64);
        assert_eq!(payload["content"]["call_id"], "call-1");
    }

    #[test]
    fn ignores_own_sender_call_events() {
        let raw = serde_json::json!({
            "type": "m.call.invite",
            "event_id": "$ev2:example.com",
            "origin_server_ts": 1735400000123_i64,
            "sender": "@bob:example.com",
            "content": {"call_id": "call-2"}
        });

        let payload = extract_call_payload_value(
            &raw,
            "!room:example.com",
            "@bob:example.com",
            None,
            None,
            None,
        );
        assert!(payload.is_none());
    }

    #[test]
    fn ignores_non_call_events_and_malformed_content() {
        let msg = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$m1:example.com",
            "origin_server_ts": 1735400000000_i64,
            "sender": "@alice:example.com",
            "content": {"msgtype": "m.text", "body": "hello"}
        });
        assert!(
            extract_call_payload_value(&msg, "!r:example.com", "@bob:example.com", None, None, None)
                .is_none()
        );

        let bad_content = serde_json::json!({
            "type": "m.call.hangup",
            "sender": "@alice:example.com",
            "content": null
        });
        assert!(
            extract_call_payload_value(
                &bad_content,
                "!r:example.com",
                "@bob:example.com",
                None,
                None,
                None,
            )
            .is_none()
        );

        assert!(extract_call_sink_message_from_str("{not-json", "!r:example.com", "@b:e").is_none());
    }

    #[test]
    fn decrypted_call_inherits_encrypted_envelope_metadata() {
        let outer = serde_json::json!({
            "type": "m.room.encrypted",
            "event_id": "$enc42:example.com",
            "origin_server_ts": 1735400099999_i64,
            "sender": "@alice:example.com",
            "content": {
                "algorithm": "m.megolm.v1.aes-sha2",
                "ciphertext": "abc"
            }
        });
        let env = extract_encrypted_envelope(&outer).expect("should extract encrypted envelope");
        assert_eq!(env.event_id.as_deref(), Some("$enc42:example.com"));
        assert_eq!(env.origin_server_ts, Some(1735400099999_i64));
        assert_eq!(env.sender.as_deref(), Some("@alice:example.com"));

        // Decrypted inner payload omits outer event_id/origin_server_ts/sender.
        let inner = serde_json::json!({
            "type": "m.call.invite",
            "content": {
                "call_id": "call-enc-1",
                "party_id": "p-1",
                "version": "1",
                "lifetime": 60000
            }
        });
        let payload = extract_call_payload_value(
            &inner,
            "!dm:example.com",
            "@bob:example.com",
            env.event_id.as_deref(),
            env.origin_server_ts,
            env.sender.as_deref(),
        )
        .expect("should inherit outer envelope metadata");

        assert_eq!(payload["sender_id"], "@alice:example.com");
        assert_eq!(payload["event_id"], "$enc42:example.com");
        assert_eq!(payload["origin_server_ts"], 1735400099999_i64);
        assert_eq!(payload["event_type"], "m.call.invite");
        assert_eq!(payload["content"]["call_id"], "call-enc-1");
    }

    #[test]
    fn extract_sink_message_prefixes_call_channel() {
        let raw = r#"{"type":"m.call.candidates","event_id":"$c1","origin_server_ts":1700000000000,"sender":"@alice:e","content":{"call_id":"c1","candidates":[]}}"#;
        let msg = extract_call_sink_message_from_str(raw, "!r:e", "@bob:e")
            .expect("should produce sink message");
        assert!(msg.starts_with("call:"));
        let parsed: serde_json::Value =
            serde_json::from_str(&msg["call:".len()..]).expect("valid JSON");
        assert_eq!(parsed["event_id"], "$c1");
        assert_eq!(parsed["origin_server_ts"], 1700000000000_i64);
    }

    #[test]
    fn encrypted_retry_schedule_is_bounded() {
        assert!(!ENCRYPTED_CALL_RETRY_DELAYS_MS.is_empty());
        let total_ms: u64 = ENCRYPTED_CALL_RETRY_DELAYS_MS.iter().sum();
        assert!(total_ms <= 5000, "retry budget should stay well under invite lifetime");
    }

    #[test]
    fn outer_envelope_overrides_spoofed_inner_call_metadata() {
        let spoofed_inner = serde_json::json!({
            "type": "m.call.invite",
            "sender": "@mallory:example.com",
            "event_id": "$spoofed:example.com",
            "origin_server_ts": 1111111111111_i64,
            "content": { "call_id": "c-spoof", "party_id": "p", "version": "1" }
        });
        let payload = extract_call_payload_value(
            &spoofed_inner,
            "!dm:example.com",
            "@bob:example.com",
            Some("$real:example.com"),
            Some(1735400099999_i64),
            Some("@alice:example.com"),
        )
        .expect("should accept decrypted invite");
        assert_eq!(payload["sender_id"], "@alice:example.com");
        assert_eq!(payload["event_id"], "$real:example.com");
        assert_eq!(payload["origin_server_ts"], 1735400099999_i64);
    }

    #[test]
    fn historical_encrypted_events_skip_late_decryption_retry() {
        let now_ms = 1_735_400_500_000_i64;
        assert!(is_recent_encrypted_call_candidate(Some(now_ms - 5_000), now_ms));
        assert!(is_recent_encrypted_call_candidate(Some(now_ms - 179_000), now_ms));
        assert!(!is_recent_encrypted_call_candidate(Some(now_ms - 181_000), now_ms));
        assert!(!is_recent_encrypted_call_candidate(Some(now_ms - 86_400_000), now_ms));
        assert!(!is_recent_encrypted_call_candidate(None, now_ms));
    }
}
