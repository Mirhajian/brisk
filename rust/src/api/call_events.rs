use std::collections::HashMap;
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

/// Returns `true` for call termination/answer signals that must also be
/// forwarded when sent by our own user ID (from another logged-in device) so
/// cross-device hangup/reject/answer immediately dismisses ringing and
/// suppresses notifications on this device.
pub(crate) fn is_cross_device_own_call_event_type(ev_type: &str) -> bool {
    matches!(
        ev_type,
        "m.call.hangup" | "m.call.reject" | "m.call.answer" | "m.call.select_answer"
    )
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
/// Returns `None` if the event is not `m.call.*`, lacks a valid JSON object
/// `content`, or was sent by [my_user_id] for non-termination/non-answer
/// signaling types (e.g. own `m.call.invite` / `m.call.candidates` /
/// `m.call.negotiate`). Own-sender termination/answer events (`m.call.hangup`,
/// `m.call.reject`, `m.call.answer`, `m.call.select_answer`) are forwarded with
/// `"is_own_sender": true` so cross-device actions dismiss ringing immediately.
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

    let is_own_sender = sender == my_user_id;
    if is_own_sender && !is_cross_device_own_call_event_type(ev_type) {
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
        if is_own_sender {
            obj.insert("is_own_sender".to_string(), serde_json::Value::Bool(true));
        }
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

/// A correlated Matrix VoIP call synthesized from `m.call.invite` plus any
/// matching `m.call.answer`, `m.call.hangup`, and `m.call.reject` events.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct SynthesizedCall {
    pub invite_event_id: String,
    pub sender_id: String,
    pub timestamp_ms: i64,
    pub is_own: bool,
    pub call_id: String,
    /// One of `"incoming"`, `"outgoing"`, `"missed"`, `"declined"`, `"cancelled"`.
    pub call_kind: String,
    pub call_video: bool,
    pub call_duration_ms: Option<i64>,
}

/// Correlates decrypted `m.call.invite`, `m.call.answer`, `m.call.hangup`, and
/// `m.call.reject` raw JSON timeline events by `content.call_id`, returning a
/// map keyed by each call's `m.call.invite` `$event_id`.
pub(crate) fn correlate_call_timeline_events(
    raw_events: &[&str],
    my_user_id: &str,
    now_ms: i64,
) -> HashMap<String, SynthesizedCall> {
    struct InviteRecord {
        event_id: String,
        sender_id: String,
        timestamp_ms: i64,
        lifetime_ms: i64,
        call_video: bool,
    }

    #[derive(Default)]
    struct CallAccumulator {
        invite: Option<InviteRecord>,
        answer_ts: Option<i64>,
        reject_ts: Option<i64>,
        hangups: Vec<(i64, String, Option<String>)>,
    }

    let mut by_call_id: HashMap<String, CallAccumulator> = HashMap::new();

    for raw in raw_events {
        let Ok(val) = serde_json::from_str::<serde_json::Value>(raw) else {
            continue;
        };
        let Some(ev_type) = val.get("type").and_then(|v| v.as_str()) else {
            continue;
        };
        if !matches!(
            ev_type,
            "m.call.invite" | "m.call.answer" | "m.call.hangup" | "m.call.reject"
        ) {
            continue;
        }
        let Some(content) = val.get("content").and_then(|v| v.as_object()) else {
            continue;
        };
        let Some(call_id) = content
            .get("call_id")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let sender = val
            .get("sender")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .unwrap_or_default();
        let ts = val
            .get("origin_server_ts")
            .and_then(|v| v.as_i64())
            .unwrap_or(0);

        let entry = by_call_id.entry(call_id.to_string()).or_default();
        match ev_type {
            "m.call.invite" => {
                let Some(event_id) = val
                    .get("event_id")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                else {
                    continue;
                };
                if sender.is_empty() {
                    continue;
                }
                let lifetime_ms = content
                    .get("lifetime")
                    .and_then(|v| v.as_i64())
                    .unwrap_or(60_000);
                let call_video = content
                    .get("offer")
                    .and_then(|o| o.get("sdp"))
                    .and_then(|s| s.as_str())
                    .is_some_and(|sdp| sdp.contains("m=video"));
                let replace = match &entry.invite {
                    None => true,
                    Some(prev) => ts < prev.timestamp_ms,
                };
                if replace {
                    entry.invite = Some(InviteRecord {
                        event_id: event_id.to_string(),
                        sender_id: sender.to_string(),
                        timestamp_ms: ts,
                        lifetime_ms,
                        call_video,
                    });
                }
            }
            "m.call.answer" => {
                entry.answer_ts = Some(match entry.answer_ts {
                    Some(prev) => prev.min(ts),
                    None => ts,
                });
            }
            "m.call.reject" => {
                entry.reject_ts = Some(match entry.reject_ts {
                    Some(prev) => prev.min(ts),
                    None => ts,
                });
            }
            "m.call.hangup" => {
                let reason = content
                    .get("reason")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned);
                entry.hangups.push((ts, sender.to_string(), reason));
            }
            _ => {}
        }
    }

    let mut result: HashMap<String, SynthesizedCall> = HashMap::new();
    for (call_id, mut acc) in by_call_id {
        let Some(invite) = acc.invite else {
            continue;
        };
        acc.hangups.sort_by_key(|(ts, _, _)| *ts);
        let is_own = invite.sender_id == my_user_id;

        let (call_kind, call_duration_ms) = if let Some(answer_ts) = acc.answer_ts {
            let kind = if is_own { "outgoing" } else { "incoming" };
            let hangup_ts = acc
                .hangups
                .iter()
                .find(|(ts, _, _)| *ts >= answer_ts)
                .or_else(|| acc.hangups.first())
                .map(|(ts, _, _)| *ts);
            let duration = hangup_ts.map(|ht| (ht - answer_ts).max(0));
            (kind, duration)
        } else if acc.reject_ts.is_some() {
            ("declined", None)
        } else if let Some((_, h_sender, h_reason)) = acc.hangups.first() {
            let kind = if h_reason.as_deref() == Some("invite_timeout") {
                "missed"
            } else if h_sender == &invite.sender_id {
                if is_own { "cancelled" } else { "missed" }
            } else {
                "declined"
            };
            (kind, None)
        } else {
            let timeout_ms = invite.lifetime_ms.max(60_000);
            let kind = if now_ms.saturating_sub(invite.timestamp_ms) > timeout_ms {
                "missed"
            } else if is_own {
                "outgoing"
            } else {
                "incoming"
            };
            (kind, None)
        };

        result.insert(
            invite.event_id.clone(),
            SynthesizedCall {
                invite_event_id: invite.event_id,
                sender_id: invite.sender_id,
                timestamp_ms: invite.timestamp_ms,
                is_own,
                call_id,
                call_kind: call_kind.to_string(),
                call_video: invite.call_video,
                call_duration_ms,
            },
        );
    }

    result
}

pub(crate) fn format_call_summary_body(call: &SynthesizedCall) -> String {
    let media = if call.call_video { "video" } else { "voice" };
    match call.call_kind.as_str() {
        "outgoing" => format!("Outgoing {media} call"),
        "incoming" => format!("Incoming {media} call"),
        "missed" => format!("Missed {media} call"),
        "declined" => format!("Declined {media} call"),
        "cancelled" => format!("Cancelled {media} call"),
        _ => format!("Call ({media})"),
    }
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

    #[test]
    fn forwards_own_sender_termination_and_answer_signals_with_flag_and_filters_others() {
        for allowed in [
            "m.call.hangup",
            "m.call.reject",
            "m.call.answer",
            "m.call.select_answer",
        ] {
            let raw = serde_json::json!({
                "type": allowed,
                "event_id": "$ev_own",
                "origin_server_ts": 1735400000500_i64,
                "sender": "@bob:example.com",
                "content": {"call_id": "call-x", "party_id": "other-dev"}
            });
            let payload = extract_call_payload_value(
                &raw,
                "!room:example.com",
                "@bob:example.com",
                None,
                None,
                None,
            )
            .unwrap_or_else(|| panic!("own-sender {allowed} should be forwarded"));
            assert_eq!(payload["event_type"], allowed);
            assert_eq!(payload["sender_id"], "@bob:example.com");
            assert_eq!(payload["is_own_sender"], serde_json::json!(true));
        }

        for filtered in [
            "m.call.invite",
            "m.call.candidates",
            "m.call.negotiate",
            "m.call.sdp_stream_metadata_changed",
            "m.call.reaction",
        ] {
            let raw = serde_json::json!({
                "type": filtered,
                "event_id": "$ev_own_filt",
                "origin_server_ts": 1735400000500_i64,
                "sender": "@bob:example.com",
                "content": {"call_id": "call-x", "party_id": "other-dev"}
            });
            assert!(
                extract_call_payload_value(
                    &raw,
                    "!room:example.com",
                    "@bob:example.com",
                    None,
                    None,
                    None,
                )
                .is_none(),
                "own-sender {filtered} must stay filtered"
            );
        }
    }

    #[test]
    fn f9_correlates_answered_outgoing_video_and_incoming_audio_with_duration() {
        let out_invite = r#"{"type":"m.call.invite","event_id":"$inv_out","sender":"@me:e","origin_server_ts":10000,"content":{"call_id":"c-out","lifetime":60000,"offer":{"type":"offer","sdp":"v=0\r\nm=audio 9\r\nm=video 9\r\n"}}}"#;
        let out_answer = r#"{"type":"m.call.answer","event_id":"$ans_out","sender":"@bob:e","origin_server_ts":12000,"content":{"call_id":"c-out"}}"#;
        let out_hangup = r#"{"type":"m.call.hangup","event_id":"$hng_out","sender":"@me:e","origin_server_ts":77000,"content":{"call_id":"c-out"}}"#;

        let in_invite = r#"{"type":"m.call.invite","event_id":"$inv_in","sender":"@bob:e","origin_server_ts":200000,"content":{"call_id":"c-in","lifetime":60000,"offer":{"type":"offer","sdp":"v=0\r\nm=audio 9\r\n"}}}"#;
        let in_answer = r#"{"type":"m.call.answer","event_id":"$ans_in","sender":"@me:e","origin_server_ts":205000,"content":{"call_id":"c-in"}}"#;
        let in_hangup = r#"{"type":"m.call.hangup","event_id":"$hng_in","sender":"@bob:e","origin_server_ts":235000,"content":{"call_id":"c-in"}}"#;

        let map = correlate_call_timeline_events(
            &[out_invite, out_answer, out_hangup, in_invite, in_answer, in_hangup],
            "@me:e",
            500_000,
        );

        let out_call = map.get("$inv_out").expect("outgoing call");
        assert!(out_call.is_own);
        assert_eq!(out_call.call_id, "c-out");
        assert_eq!(out_call.call_kind, "outgoing");
        assert!(out_call.call_video);
        assert_eq!(out_call.call_duration_ms, Some(65_000));

        let in_call = map.get("$inv_in").expect("incoming call");
        assert!(!in_call.is_own);
        assert_eq!(in_call.call_id, "c-in");
        assert_eq!(in_call.call_kind, "incoming");
        assert!(!in_call.call_video);
        assert_eq!(in_call.call_duration_ms, Some(30_000));
    }

    #[test]
    fn f9_correlates_missed_declined_and_cancelled_calls() {
        let rej_inv = r#"{"type":"m.call.invite","event_id":"$inv_rej","sender":"@bob:e","origin_server_ts":1000,"content":{"call_id":"c-rej","lifetime":60000,"offer":{"sdp":"m=audio 9"}}}"#;
        let rej_ev = r#"{"type":"m.call.reject","event_id":"$rej","sender":"@me:e","origin_server_ts":3000,"content":{"call_id":"c-rej"}}"#;

        let cancel_inv = r#"{"type":"m.call.invite","event_id":"$inv_can","sender":"@me:e","origin_server_ts":5000,"content":{"call_id":"c-can","lifetime":60000,"offer":{"sdp":"m=audio 9"}}}"#;
        let cancel_hng = r#"{"type":"m.call.hangup","event_id":"$hng_can","sender":"@me:e","origin_server_ts":9000,"content":{"call_id":"c-can"}}"#;

        let peer_hangup_inv = r#"{"type":"m.call.invite","event_id":"$inv_missed1","sender":"@bob:e","origin_server_ts":10000,"content":{"call_id":"c-m1","lifetime":60000,"offer":{"sdp":"m=audio 9"}}}"#;
        let peer_hangup = r#"{"type":"m.call.hangup","event_id":"$hng_m1","sender":"@bob:e","origin_server_ts":15000,"content":{"call_id":"c-m1"}}"#;

        let timeout_inv = r#"{"type":"m.call.invite","event_id":"$inv_missed2","sender":"@bob:e","origin_server_ts":20000,"content":{"call_id":"c-m2","lifetime":60000,"offer":{"sdp":"m=video 9"}}}"#;

        let map = correlate_call_timeline_events(
            &[rej_inv, rej_ev, cancel_inv, cancel_hng, peer_hangup_inv, peer_hangup, timeout_inv],
            "@me:e",
            200_000,
        );

        assert_eq!(map["$inv_rej"].call_kind, "declined");
        assert_eq!(map["$inv_rej"].call_duration_ms, None);

        assert_eq!(map["$inv_can"].call_kind, "cancelled");
        assert!(map["$inv_can"].is_own);

        assert_eq!(map["$inv_missed1"].call_kind, "missed");
        assert!(!map["$inv_missed1"].is_own);

        assert_eq!(map["$inv_missed2"].call_kind, "missed");
        assert!(map["$inv_missed2"].call_video);
    }
}
