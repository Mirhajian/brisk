use std::collections::{BTreeSet, HashMap, HashSet};
use std::time::Duration;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::attachment::{
    AttachmentConfig, AttachmentInfo, BaseAudioInfo, BaseFileInfo, BaseImageInfo, BaseVideoInfo,
};
use matrix_sdk::latest_events::LatestEventValue;
use matrix_sdk::media::{MediaFormat, MediaRequestParameters};
use matrix_sdk::room::{IncludeRelations, MessagesOptions, RelationsOptions};
use matrix_sdk::ruma::api::client::read_marker::set_read_marker::v3::Request as SetReadMarkerRequest;
use matrix_sdk::ruma::api::client::receipt::create_receipt::v3::ReceiptType;
use matrix_sdk::ruma::api::error::ErrorKind;
use matrix_sdk::ruma::events::AnySyncMessageLikeEvent;
use matrix_sdk::ruma::events::AnySyncStateEvent;
use matrix_sdk::ruma::events::TimelineEventType;
use matrix_sdk::ruma::events::poll::start::PollKind;
use matrix_sdk::ruma::events::poll::unstable_end::UnstablePollEndEventContent;
use matrix_sdk::ruma::events::poll::unstable_response::UnstablePollResponseEventContent;
use matrix_sdk::ruma::events::poll::unstable_start::{
    NewUnstablePollStartEventContent, UnstablePollAnswer, UnstablePollAnswers,
    UnstablePollStartContentBlock, UnstablePollStartEventContent,
};
use matrix_sdk::ruma::events::reaction::ReactionEventContent;
use matrix_sdk::ruma::events::receipt::ReceiptThread;
use matrix_sdk::ruma::events::relation::{Annotation, RelationType};
use matrix_sdk::ruma::events::room::MediaSource;
use matrix_sdk::ruma::events::room::member::MembershipState;
use matrix_sdk::ruma::events::room::message::{
    FormattedBody, LocationMessageEventContent, MessageFormat, MessageType, Relation,
    RoomMessageEventContent,
};
use matrix_sdk::ruma::events::sticker::StickerEventContent;
use matrix_sdk::ruma::{EventId, OwnedEventId, OwnedRoomId, RoomId, UInt};
use matrix_sdk::send_queue::{LocalEchoContent, SendHandle};
use matrix_sdk::{Room, RoomMemberships};

use crate::engine;

use super::call_events::{correlate_call_timeline_events, format_call_summary_body};
use super::matrix_api::{ChatMessageDto, ReactionCountDto, ReadReceiptDto};

pub(crate) struct ExtractedMsgFields {
    pub body: String,
    pub is_notice: bool,
    pub media_kind: Option<String>,
    pub media_filename: Option<String>,
    pub media_source_json: Option<String>,
    pub media_width: Option<u32>,
    pub media_height: Option<u32>,
    pub media_blurhash: Option<String>,
    pub media_duration_ms: Option<u64>,
    pub is_voice_message: bool,
    pub voice_waveform: Option<Vec<u16>>,
    pub formatted_body: Option<String>,
    pub is_silent: bool,
    pub location_geo_uri: Option<String>,
    pub contact_card_json: Option<String>,
}

impl ExtractedMsgFields {
    pub(crate) fn plain(body: String, is_notice: bool) -> Self {
        Self {
            body,
            is_notice,
            media_kind: None,
            media_filename: None,
            media_source_json: None,
            media_width: None,
            media_height: None,
            media_blurhash: None,
            media_duration_ms: None,
            is_voice_message: false,
            voice_waveform: None,
            formatted_body: None,
            is_silent: false,
            location_geo_uri: None,
            contact_card_json: None,
        }
    }
}

/// Validates and parses an RFC 5870 `geo:lat,lon[;params]` URI into `(latitude, longitude)`.
pub(crate) fn parse_location_geo_uri(uri: &str) -> Option<(f64, f64)> {
    let trimmed = uri.trim();
    let rest = trimmed
        .strip_prefix("geo:")
        .or_else(|| trimmed.strip_prefix("GEO:"))?;
    let coords_part = rest.split(';').next()?.trim();
    let mut parts = coords_part.split(',');
    let lat: f64 = parts.next()?.trim().parse().ok()?;
    let lon: f64 = parts.next()?.trim().parse().ok()?;
    if !lat.is_finite()
        || !lon.is_finite()
        || !(-90.0..=90.0).contains(&lat)
        || !(-180.0..=180.0).contains(&lon)
    {
        return None;
    }
    Some((lat, lon))
}

/// Formats validated coordinates into a canonical RFC 5870 `geo:lat,lon` URI.
pub(crate) fn format_location_geo_uri(latitude: f64, longitude: f64) -> Result<String> {
    if !latitude.is_finite() || !(-90.0..=90.0).contains(&latitude) {
        return Err(anyhow!("Latitude must be between -90 and 90"));
    }
    if !longitude.is_finite() || !(-180.0..=180.0).contains(&longitude) {
        return Err(anyhow!("Longitude must be between -180 and 180"));
    }
    Ok(format!("geo:{latitude},{longitude}"))
}

fn normalize_contact_card_value(raw: &serde_json::Value) -> Option<String> {
    let obj = raw.as_object()?;
    let user_id = obj
        .get("user_id")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| s.starts_with('@') && s.contains(':'))?;
    let display_name = obj
        .get("display_name")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
        .unwrap_or_else(|| display_name_fallback(user_id));
    Some(
        serde_json::json!({
            "user_id": user_id,
            "display_name": display_name,
        })
        .to_string(),
    )
}

pub(crate) fn extract_sticker_fields(
    sticker: &StickerEventContent,
    raw_json: Option<&str>,
) -> ExtractedMsgFields {
    let media_source: MediaSource = sticker.source.clone().into();
    let is_silent = raw_json
        .and_then(|raw| serde_json::from_str::<serde_json::Value>(raw).ok())
        .and_then(|v| v.get("content")?.get("im.brisk.silent")?.as_bool())
        .unwrap_or(false);
    ExtractedMsgFields {
        body: sticker.body.clone(),
        is_notice: false,
        media_kind: Some("sticker".to_string()),
        media_filename: Some(sticker.body.clone()),
        media_source_json: serde_json::to_string(&media_source).ok(),
        media_width: uint_to_u32(sticker.info.width),
        media_height: uint_to_u32(sticker.info.height),
        media_blurhash: sticker.info.blurhash.clone(),
        media_duration_ms: None,
        is_voice_message: false,
        voice_waveform: None,
        formatted_body: None,
        is_silent,
        location_geo_uri: None,
        contact_card_json: None,
    }
}

fn extract_html_formatted_body(formatted: Option<&FormattedBody>) -> Option<String> {
    formatted
        .filter(|f| f.format == MessageFormat::Html && !f.body.trim().is_empty())
        .map(|f| f.body.clone())
}

fn uint_to_u32(val: Option<UInt>) -> Option<u32> {
    val.and_then(|u| u32::try_from(u64::from(u)).ok())
}

pub(crate) fn extract_msg_fields_full(
    msgtype: &MessageType,
    raw_json: Option<&str>,
) -> ExtractedMsgFields {
    let mut out = match msgtype {
        MessageType::Text(t) => {
            let mut f = ExtractedMsgFields::plain(t.body.clone(), false);
            f.formatted_body = extract_html_formatted_body(t.formatted.as_ref());
            f
        }
        MessageType::Notice(n) => {
            let mut f = ExtractedMsgFields::plain(n.body.clone(), true);
            f.formatted_body = extract_html_formatted_body(n.formatted.as_ref());
            f
        }
        MessageType::Emote(e) => {
            let mut f = ExtractedMsgFields::plain(format!("* {}", e.body), false);
            f.formatted_body = extract_html_formatted_body(e.formatted.as_ref());
            f
        }
        MessageType::Image(i) => ExtractedMsgFields {
            body: i.body.clone(),
            is_notice: false,
            media_kind: Some("image".to_string()),
            media_filename: Some(i.filename().to_string()),
            media_source_json: serde_json::to_string(&i.source).ok(),
            media_width: i.info.as_ref().and_then(|inf| uint_to_u32(inf.width)),
            media_height: i.info.as_ref().and_then(|inf| uint_to_u32(inf.height)),
            media_blurhash: i.info.as_ref().and_then(|inf| inf.blurhash.clone()),
            media_duration_ms: None,
            is_voice_message: false,
            voice_waveform: None,
            formatted_body: extract_html_formatted_body(i.formatted.as_ref()),
            is_silent: false,
            location_geo_uri: None,
            contact_card_json: None,
        },
        MessageType::Video(v) => ExtractedMsgFields {
            body: v.body.clone(),
            is_notice: false,
            media_kind: Some("video".to_string()),
            media_filename: Some(v.filename().to_string()),
            media_source_json: serde_json::to_string(&v.source).ok(),
            media_width: v.info.as_ref().and_then(|inf| uint_to_u32(inf.width)),
            media_height: v.info.as_ref().and_then(|inf| uint_to_u32(inf.height)),
            media_blurhash: v.info.as_ref().and_then(|inf| inf.blurhash.clone()),
            media_duration_ms: v
                .info
                .as_ref()
                .and_then(|inf| inf.duration)
                .map(|d| d.as_millis() as u64),
            is_voice_message: false,
            voice_waveform: None,
            formatted_body: extract_html_formatted_body(v.formatted.as_ref()),
            is_silent: false,
            location_geo_uri: None,
            contact_card_json: None,
        },
        MessageType::Audio(a) => {
            let info_dur = a
                .info
                .as_ref()
                .and_then(|inf| inf.duration)
                .map(|d| d.as_millis() as u64);
            let msc_dur = a.audio.as_ref().map(|aud| aud.duration.as_millis() as u64);
            let waveform = a.audio.as_ref().and_then(|aud| {
                if aud.waveform.is_empty() {
                    None
                } else {
                    Some(
                        aud.waveform
                            .iter()
                            .map(|amp| u64::from(amp.get()).min(1024) as u16)
                            .collect::<Vec<u16>>(),
                    )
                }
            });
            ExtractedMsgFields {
                body: a.body.clone(),
                is_notice: false,
                media_kind: Some("audio".to_string()),
                media_filename: Some(a.filename().to_string()),
                media_source_json: serde_json::to_string(&a.source).ok(),
                media_width: None,
                media_height: None,
                media_blurhash: None,
                media_duration_ms: info_dur.or(msc_dur),
                is_voice_message: a.voice.is_some(),
                voice_waveform: waveform,
                formatted_body: extract_html_formatted_body(a.formatted.as_ref()),
                is_silent: false,
                location_geo_uri: None,
                contact_card_json: None,
            }
        }
        MessageType::File(f) => ExtractedMsgFields {
            body: f.body.clone(),
            is_notice: false,
            media_kind: Some("file".to_string()),
            media_filename: Some(f.filename().to_string()),
            media_source_json: serde_json::to_string(&f.source).ok(),
            media_width: None,
            media_height: None,
            media_blurhash: None,
            media_duration_ms: None,
            is_voice_message: false,
            voice_waveform: None,
            formatted_body: extract_html_formatted_body(f.formatted.as_ref()),
            is_silent: false,
            location_geo_uri: None,
            contact_card_json: None,
        },
        MessageType::Location(loc) => {
            let mut f = ExtractedMsgFields::plain(loc.body.clone(), false);
            let uri = loc.geo_uri().trim();
            if parse_location_geo_uri(uri).is_some() {
                f.location_geo_uri = Some(uri.to_string());
            }
            f
        }
        _ => ExtractedMsgFields::plain(msgtype.body().to_string(), false),
    };

    // Enrich optional fields from raw JSON (e.g., MSC3245 voice marker, MSC1767 waveform,
    // xyz.amorgan.blurhash, or info dimensions) if not already captured by typed ruma fields.
    if let Some(raw) = raw_json {
        if let Ok(val) = serde_json::from_str::<serde_json::Value>(raw) {
            if let Some(content) = val.get("content") {
                if !out.is_voice_message
                    && (content.get("org.matrix.msc3245.voice").is_some()
                        || content.get("m.voice").is_some())
                {
                    out.is_voice_message = true;
                }
                if let Some(msc_audio) = content
                    .get("org.matrix.msc1767.audio")
                    .or_else(|| content.get("m.audio"))
                {
                    if out.media_duration_ms.is_none() {
                        out.media_duration_ms =
                            msc_audio.get("duration").and_then(|v| v.as_u64());
                    }
                    if out.voice_waveform.is_none() {
                        if let Some(arr) = msc_audio.get("waveform").and_then(|v| v.as_array()) {
                            let parsed: Vec<u16> = arr
                                .iter()
                                .filter_map(|v| v.as_u64().map(|n| n.min(1024) as u16))
                                .collect();
                            if !parsed.is_empty() {
                                out.voice_waveform = Some(parsed);
                            }
                        }
                    }
                }
                if let Some(info) = content.get("info") {
                    if out.media_width.is_none() {
                        out.media_width = info
                            .get("w")
                            .and_then(|v| v.as_u64())
                            .and_then(|n| u32::try_from(n).ok());
                    }
                    if out.media_height.is_none() {
                        out.media_height = info
                            .get("h")
                            .and_then(|v| v.as_u64())
                            .and_then(|n| u32::try_from(n).ok());
                    }
                    if out.media_blurhash.is_none() {
                        out.media_blurhash = info
                            .get("xyz.amorgan.blurhash")
                            .and_then(|v| v.as_str())
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(|s| s.to_string());
                    }
                    if out.media_duration_ms.is_none() {
                        out.media_duration_ms = info.get("duration").and_then(|v| v.as_u64());
                    }
                }
                if out.formatted_body.is_none()
                    && content.get("format").and_then(|v| v.as_str())
                        == Some("org.matrix.custom.html")
                {
                    out.formatted_body = content
                        .get("formatted_body")
                        .and_then(|v| v.as_str())
                        .filter(|s| !s.trim().is_empty())
                        .map(|s| s.to_string());
                }
                if content
                    .get("im.brisk.silent")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false)
                {
                    out.is_silent = true;
                }
                if out.location_geo_uri.is_none()
                    && content.get("msgtype").and_then(|v| v.as_str()) == Some("m.location")
                {
                    if let Some(uri) = content
                        .get("geo_uri")
                        .and_then(|v| v.as_str())
                        .map(str::trim)
                        .filter(|u| parse_location_geo_uri(u).is_some())
                    {
                        out.location_geo_uri = Some(uri.to_string());
                    }
                }
                if out.contact_card_json.is_none() {
                    if let Some(contact_val) = content.get("im.brisk.contact") {
                        out.contact_card_json = normalize_contact_card_value(contact_val);
                    }
                }
            }
        }
    }

    out
}

fn extract_msg_fields(
    msgtype: &MessageType,
) -> (String, bool, Option<String>, Option<String>, Option<String>) {
    let f = extract_msg_fields_full(msgtype, None);
    (
        f.body,
        f.is_notice,
        f.media_kind,
        f.media_filename,
        f.media_source_json,
    )
}

pub(crate) fn serialize_poll_json(
    question: &str,
    kind: &str,
    max_selections: u64,
    end_timestamp_ms: Option<i64>,
    options: &[(String, String, Vec<String>)],
    my_user_id: &str,
) -> String {
    let mut total_votes: usize = 0;
    let mut my_votes: Vec<String> = Vec::new();
    let option_values: Vec<serde_json::Value> = options
        .iter()
        .map(|(id, text, voters)| {
            total_votes += voters.len();
            if !my_user_id.is_empty() && voters.iter().any(|u| u == my_user_id) {
                my_votes.push(id.clone());
            }
            serde_json::json!({
                "id": id,
                "text": text,
                "votes": voters.len(),
                "voters": voters,
            })
        })
        .collect();

    serde_json::json!({
        "question": question,
        "kind": kind,
        "max_selections": max_selections,
        "ended": end_timestamp_ms.is_some(),
        "end_timestamp_ms": end_timestamp_ms,
        "total_votes": total_votes,
        "my_votes": my_votes,
        "options": option_values,
    })
    .to_string()
}

pub(crate) struct SynthesizedPoll {
    pub event_id: String,
    pub sender_id: String,
    pub timestamp_ms: i64,
    pub question: String,
    pub poll_json: String,
}

fn parse_poll_start_block(content: &serde_json::Value) -> Option<(String, String, u64, Vec<(String, String)>)> {
    let block = content
        .get("org.matrix.msc3381.poll.start")
        .or_else(|| content.get("m.poll.start"))?;
    let question = block
        .get("question")
        .and_then(|q| {
            q.get("org.matrix.msc1767.text")
                .or_else(|| q.get("m.text"))
                .or_else(|| q.get("body"))
                .and_then(|v| v.as_str())
                .or_else(|| q.as_str())
        })
        .map(str::trim)
        .filter(|s| !s.is_empty())?
        .to_string();

    let raw_kind = block
        .get("kind")
        .and_then(|v| v.as_str())
        .unwrap_or("org.matrix.msc3381.poll.undisclosed");
    let kind = if raw_kind.contains("disclosed") && !raw_kind.contains("undisclosed") {
        "disclosed".to_string()
    } else {
        "undisclosed".to_string()
    };
    let max_selections = block
        .get("max_selections")
        .and_then(|v| v.as_u64())
        .unwrap_or(1)
        .max(1);

    let answers_arr = block.get("answers")?.as_array()?;
    let mut answers = Vec::new();
    for ans in answers_arr {
        let Some(id) = ans.get("id").and_then(|v| v.as_str()) else {
            continue;
        };
        let text = ans
            .get("org.matrix.msc1767.text")
            .or_else(|| ans.get("m.text"))
            .or_else(|| ans.get("body"))
            .and_then(|v| v.as_str())
            .unwrap_or(id);
        answers.push((id.to_string(), text.to_string()));
    }
    if answers.is_empty() {
        return None;
    }
    Some((question, kind, max_selections, answers))
}

pub(crate) fn correlate_poll_timeline_events(
    raw_jsons: &[&str],
    my_user_id: &str,
) -> Vec<SynthesizedPoll> {
    struct StartInfo {
        event_id: String,
        sender_id: String,
        timestamp_ms: i64,
        question: String,
        kind: String,
        max_selections: u64,
        answers: Vec<(String, String)>,
    }
    struct VoteEntry {
        sender_id: String,
        timestamp_ms: i64,
        answers: Vec<String>,
    }

    let mut starts: HashMap<String, StartInfo> = HashMap::new();
    let mut responses: HashMap<String, Vec<VoteEntry>> = HashMap::new();
    let mut ends: HashMap<String, i64> = HashMap::new();

    for raw in raw_jsons {
        let Ok(val) = serde_json::from_str::<serde_json::Value>(raw) else {
            continue;
        };
        let Some(ev_type) = val.get("type").and_then(|v| v.as_str()) else {
            continue;
        };
        let Some(content) = val.get("content") else {
            continue;
        };
        let Some(sender_id) = val.get("sender").and_then(|v| v.as_str()) else {
            continue;
        };
        let ts = val
            .get("origin_server_ts")
            .and_then(|v| v.as_i64())
            .unwrap_or(0);

        if ev_type == "org.matrix.msc3381.poll.start" || ev_type == "m.poll.start" {
            let Some(ev_id) = val.get("event_id").and_then(|v| v.as_str()) else {
                continue;
            };
            if let Some((question, kind, max_selections, answers)) = parse_poll_start_block(content)
            {
                starts.entry(ev_id.to_string()).or_insert(StartInfo {
                    event_id: ev_id.to_string(),
                    sender_id: sender_id.to_string(),
                    timestamp_ms: ts,
                    question,
                    kind,
                    max_selections,
                    answers,
                });
            }
        } else if ev_type == "org.matrix.msc3381.poll.response" || ev_type == "m.poll.response" {
            let Some(target_id) = content
                .get("m.relates_to")
                .and_then(|r| r.get("event_id"))
                .and_then(|v| v.as_str())
            else {
                continue;
            };
            let ans_ids: Vec<String> = content
                .get("org.matrix.msc3381.poll.response")
                .or_else(|| content.get("m.poll.response"))
                .and_then(|b| b.get("answers"))
                .and_then(|a| a.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(|s| s.to_string()))
                        .collect()
                })
                .unwrap_or_default();
            responses
                .entry(target_id.to_string())
                .or_default()
                .push(VoteEntry {
                    sender_id: sender_id.to_string(),
                    timestamp_ms: ts,
                    answers: ans_ids,
                });
        } else if ev_type == "org.matrix.msc3381.poll.end" || ev_type == "m.poll.end" {
            let Some(target_id) = content
                .get("m.relates_to")
                .and_then(|r| r.get("event_id"))
                .and_then(|v| v.as_str())
            else {
                continue;
            };
            ends.entry(target_id.to_string())
                .and_modify(|existing| *existing = (*existing).min(ts))
                .or_insert(ts);
        }
    }

    let mut out = Vec::new();
    for (poll_id, start) in starts {
        let end_ts = ends.get(&poll_id).copied();
        let valid_ids: HashSet<&str> = start.answers.iter().map(|(id, _)| id.as_str()).collect();

        // Latest response per voter strictly at or before end_ts wins (MSC3381).
        let mut latest_by_voter: HashMap<String, (i64, Vec<String>)> = HashMap::new();
        if let Some(votes) = responses.get(&poll_id) {
            for vote in votes {
                if let Some(cutoff) = end_ts {
                    if vote.timestamp_ms > cutoff {
                        continue;
                    }
                }
                let replace = latest_by_voter
                    .get(&vote.sender_id)
                    .is_none_or(|(prev_ts, _)| vote.timestamp_ms >= *prev_ts);
                if replace {
                    let mut filtered: Vec<String> = vote
                        .answers
                        .iter()
                        .filter(|id| valid_ids.contains(id.as_str()))
                        .cloned()
                        .collect();
                    filtered.truncate(start.max_selections as usize);
                    latest_by_voter.insert(vote.sender_id.clone(), (vote.timestamp_ms, filtered));
                }
            }
        }

        let mut voters_by_option: HashMap<String, Vec<String>> = HashMap::new();
        for (voter, (_, chosen)) in latest_by_voter {
            for opt_id in chosen {
                voters_by_option
                    .entry(opt_id)
                    .or_default()
                    .push(voter.clone());
            }
        }

        let options: Vec<(String, String, Vec<String>)> = start
            .answers
            .into_iter()
            .map(|(id, text)| {
                let mut voters = voters_by_option.remove(&id).unwrap_or_default();
                voters.sort();
                voters.dedup();
                (id, text, voters)
            })
            .collect();

        let poll_json = serialize_poll_json(
            &start.question,
            &start.kind,
            start.max_selections,
            end_ts,
            &options,
            my_user_id,
        );
        out.push(SynthesizedPoll {
            event_id: start.event_id,
            sender_id: start.sender_id,
            timestamp_ms: start.timestamp_ms,
            question: start.question,
            poll_json,
        });
    }
    out.sort_by(|a, b| {
        a.timestamp_ms
            .cmp(&b.timestamp_ms)
            .then_with(|| a.event_id.cmp(&b.event_id))
    });
    out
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

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct MemberProfileInfo {
    pub user_id: String,
    pub display_name: String,
    pub avatar_url: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct MemberReadWatermark {
    pub user_id: String,
    pub display_name: String,
    pub avatar_url: Option<String>,
    pub event_id: String,
    pub timestamp_ms: Option<i64>,
}

pub(crate) fn display_name_fallback(user_id: &str) -> String {
    user_id
        .split(':')
        .next()
        .unwrap_or(user_id)
        .trim_start_matches('@')
        .to_string()
}

pub(crate) fn resolve_member_display_name(
    user_id: &str,
    member_profiles: &HashMap<String, MemberProfileInfo>,
) -> String {
    member_profiles
        .get(user_id)
        .map(|p| p.display_name.clone())
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| display_name_fallback(user_id))
}

pub(crate) async fn load_member_receipts_and_profiles(
    room: &Room,
    my_user_id: &str,
) -> (HashMap<String, MemberProfileInfo>, Vec<MemberReadWatermark>) {
    let mut profiles: HashMap<String, MemberProfileInfo> = HashMap::new();
    let mut watermarks: Vec<MemberReadWatermark> = Vec::new();
    let Ok(members) = room.members(RoomMemberships::JOIN).await else {
        return (profiles, watermarks);
    };
    for member in members {
        let uid_str = member.user_id().to_string();
        let display_name = member
            .display_name()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| display_name_fallback(&uid_str));
        let avatar_url = member.avatar_url().map(|u| u.to_string());
        profiles.insert(
            uid_str.clone(),
            MemberProfileInfo {
                user_id: uid_str.clone(),
                display_name: display_name.clone(),
                avatar_url: avatar_url.clone(),
            },
        );
        if uid_str == my_user_id {
            continue;
        }
        for thread in [ReceiptThread::Unthreaded, ReceiptThread::Main] {
            if let Ok(Some((ev_id, receipt))) = room
                .load_user_receipt(
                    matrix_sdk::ruma::events::receipt::ReceiptType::Read,
                    &thread,
                    member.user_id(),
                )
                .await
            {
                watermarks.push(MemberReadWatermark {
                    user_id: uid_str.clone(),
                    display_name: display_name.clone(),
                    avatar_url: avatar_url.clone(),
                    event_id: ev_id.to_string(),
                    timestamp_ms: receipt.ts.map(|t| i64::from(t.0)),
                });
            }
        }
    }
    (profiles, watermarks)
}

/// Applies per-user read receipts strictly by chronological position in
/// `ordered_event_ids` (preserving BUG-004: never compares `receipt.ts` against
/// `msg.timestamp_ms`), preserving real server `Receipt.ts` (`Option<i64>`) or
/// `None` when omitted by the server (never fabricating timestamps).
pub(crate) fn apply_per_user_read_receipts_in_order(
    msgs: &mut [ChatMessageDto],
    ordered_event_ids: &[String],
    member_watermarks: &[MemberReadWatermark],
    exact_event_receipts: &HashMap<String, HashMap<String, Option<i64>>>,
    member_profiles: &HashMap<String, MemberProfileInfo>,
) {
    let mut pos_by_id: HashMap<&str, usize> = HashMap::with_capacity(ordered_event_ids.len());
    for (idx, ev_id) in ordered_event_ids.iter().enumerate() {
        pos_by_id.insert(ev_id.as_str(), idx);
    }

    // Resolve each user's highest watermark strictly by event position in ordered_event_ids.
    struct ResolvedWatermark {
        pos: usize,
        timestamp_ms: Option<i64>,
        display_name: String,
        avatar_url: Option<String>,
    }

    let mut best_by_user: HashMap<String, ResolvedWatermark> = HashMap::new();
    for wm in member_watermarks {
        let Some(&pos) = pos_by_id.get(wm.event_id.as_str()) else {
            continue;
        };
        best_by_user
            .entry(wm.user_id.clone())
            .and_modify(|existing| {
                let take_new = pos > existing.pos
                    || (pos == existing.pos
                        && match (wm.timestamp_ms, existing.timestamp_ms) {
                            (Some(nt), Some(ot)) => nt > ot,
                            (Some(_), None) => true,
                            _ => false,
                        });
                if take_new {
                    existing.pos = pos;
                    existing.timestamp_ms = wm.timestamp_ms;
                    if !wm.display_name.is_empty() {
                        existing.display_name = wm.display_name.clone();
                    }
                    if wm.avatar_url.is_some() {
                        existing.avatar_url = wm.avatar_url.clone();
                    }
                }
            })
            .or_insert(ResolvedWatermark {
                pos,
                timestamp_ms: wm.timestamp_ms,
                display_name: if wm.display_name.is_empty() {
                    resolve_member_display_name(&wm.user_id, member_profiles)
                } else {
                    wm.display_name.clone()
                },
                avatar_url: wm.avatar_url.clone().or_else(|| {
                    member_profiles
                        .get(&wm.user_id)
                        .and_then(|p| p.avatar_url.clone())
                }),
            });
    }

    // Also include exact per-event receipts in best_by_user so an event-attached
    // receipt advances that user's watermark cleanly.
    for (ev_id, by_user) in exact_event_receipts {
        let Some(&pos) = pos_by_id.get(ev_id.as_str()) else {
            continue;
        };
        for (uid, &ts_opt) in by_user {
            let profile = member_profiles.get(uid);
            let display_name = profile
                .map(|p| p.display_name.clone())
                .unwrap_or_else(|| display_name_fallback(uid));
            let avatar_url = profile.and_then(|p| p.avatar_url.clone());
            best_by_user
                .entry(uid.clone())
                .and_modify(|existing| {
                    let take_new = pos > existing.pos
                        || (pos == existing.pos
                            && match (ts_opt, existing.timestamp_ms) {
                                (Some(nt), Some(ot)) => nt > ot,
                                (Some(_), None) => true,
                                _ => false,
                            });
                    if take_new {
                        existing.pos = pos;
                        existing.timestamp_ms = ts_opt;
                    }
                })
                .or_insert(ResolvedWatermark {
                    pos,
                    timestamp_ms: ts_opt,
                    display_name,
                    avatar_url,
                });
        }
    }

    for msg in msgs.iter_mut() {
        let msg_pos = pos_by_id.get(msg.id.as_str()).copied();
        let exact_for_msg = exact_event_receipts.get(&msg.id);
        let mut readers: HashMap<String, ReadReceiptDto> = HashMap::new();

        if let Some(mp) = msg_pos {
            for (uid, wm) in &best_by_user {
                if uid == &msg.sender_id {
                    continue;
                }
                if wm.pos >= mp {
                    let exact_ts = exact_for_msg.and_then(|m| m.get(uid)).copied().flatten();
                    readers.insert(
                        uid.clone(),
                        ReadReceiptDto {
                            user_id: uid.clone(),
                            display_name: wm.display_name.clone(),
                            avatar_url: wm.avatar_url.clone(),
                            timestamp_ms: exact_ts.or(wm.timestamp_ms),
                        },
                    );
                }
            }
        }

        if let Some(exact_map) = exact_for_msg {
            for (uid, &ts_opt) in exact_map {
                if uid == &msg.sender_id {
                    continue;
                }
                readers
                    .entry(uid.clone())
                    .and_modify(|r| {
                        if ts_opt.is_some() {
                            r.timestamp_ms = ts_opt;
                        }
                    })
                    .or_insert_with(|| {
                        let profile = member_profiles.get(uid);
                        ReadReceiptDto {
                            user_id: uid.clone(),
                            display_name: profile
                                .map(|p| p.display_name.clone())
                                .unwrap_or_else(|| display_name_fallback(uid)),
                            avatar_url: profile.and_then(|p| p.avatar_url.clone()),
                            timestamp_ms: ts_opt,
                        }
                    });
            }
        }

        let mut list: Vec<ReadReceiptDto> = readers.into_values().collect();
        list.sort_by(|a, b| {
            match (a.timestamp_ms, b.timestamp_ms) {
                (Some(at), Some(bt)) => bt.cmp(&at),
                (Some(_), None) => std::cmp::Ordering::Less,
                (None, Some(_)) => std::cmp::Ordering::Greater,
                (None, None) => std::cmp::Ordering::Equal,
            }
            .then_with(|| {
                a.display_name
                    .to_lowercase()
                    .cmp(&b.display_name.to_lowercase())
            })
            .then_with(|| a.user_id.cmp(&b.user_id))
        });

        msg.read_receipts = list;
        msg.is_read_by_other = !msg.is_local_echo && msg.is_own && !msg.read_receipts.is_empty();
        if msg.is_read_by_other
            && matches!(msg.delivery_status.as_deref(), None | Some("sent"))
        {
            msg.delivery_status = Some("read".to_string());
        }
    }
}

pub(crate) fn classify_pinned_events_change(
    current_pinned: &[String],
    prev_pinned: Option<&[String]>,
) -> (&'static str, Option<String>) {
    let curr_set: HashSet<&str> = current_pinned.iter().map(String::as_str).collect();
    if let Some(prev) = prev_pinned {
        let prev_set: HashSet<&str> = prev.iter().map(String::as_str).collect();
        let added: Vec<&String> = current_pinned
            .iter()
            .filter(|id| !prev_set.contains(id.as_str()))
            .collect();
        let removed: Vec<&String> = prev
            .iter()
            .filter(|id| !curr_set.contains(id.as_str()))
            .collect();
        if !added.is_empty() && removed.is_empty() {
            return ("pinned_added", added.last().map(|s| (*s).clone()));
        }
        if !removed.is_empty() && added.is_empty() {
            return ("pinned_removed", removed.last().map(|s| (*s).clone()));
        }
        let target = added
            .last()
            .or_else(|| removed.last())
            .map(|s| (*s).clone())
            .or_else(|| current_pinned.last().cloned());
        return ("pinned_changed", target);
    }
    if let Some(last) = current_pinned.last() {
        ("pinned_added", Some(last.clone()))
    } else {
        ("pinned_changed", None)
    }
}

pub(crate) fn format_pin_notice_body(sender_name: &str, kind: &str) -> String {
    match kind {
        "pinned_added" => format!("{sender_name} pinned a message"),
        "pinned_removed" => format!("{sender_name} unpinned a message"),
        _ => format!("{sender_name} updated pinned messages"),
    }
}

/// Classifies Matrix room lifecycle state events into a concise
/// `(system_event_kind, body)` pair for timeline rendering:
/// - `"member_joined"` (body = member display name or user ID fallback)
/// - `"member_left"` (body = member display name or user ID fallback)
/// - `"room_renamed"` (body = new room name)
/// - `"room_avatar_changed"` (body = empty)
/// - `"room_encryption_enabled"` (body = empty)
///
/// Returns `None` for non-lifecycle state events, redacted state events,
/// profile-only `m.room.member` updates (`join -> join`), or invite rejections
/// (`invite -> leave`).
pub(crate) fn classify_room_lifecycle_state_event(
    state_ev: &AnySyncStateEvent,
    member_profiles: &HashMap<String, MemberProfileInfo>,
) -> Option<(&'static str, String)> {
    match state_ev {
        AnySyncStateEvent::RoomMember(member_ev) => {
            let orig = member_ev.as_original()?;
            let prev_membership = orig.unsigned.prev_content.as_ref().map(|pc| &pc.membership);
            let kind = match orig.content.membership {
                MembershipState::Join if prev_membership != Some(&MembershipState::Join) => {
                    "member_joined"
                }
                MembershipState::Leave
                    if matches!(prev_membership, Some(MembershipState::Join) | None) =>
                {
                    "member_left"
                }
                _ => return None,
            };
            let target_label = orig
                .content
                .displayname
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToOwned::to_owned)
                .or_else(|| {
                    orig.unsigned
                        .prev_content
                        .as_ref()
                        .and_then(|pc| pc.displayname.as_deref())
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(ToOwned::to_owned)
                })
                .unwrap_or_else(|| {
                    resolve_member_display_name(orig.state_key.as_str(), member_profiles)
                });
            Some((kind, target_label))
        }
        AnySyncStateEvent::RoomName(name_ev) => {
            let orig = name_ev.as_original()?;
            Some(("room_renamed", orig.content.name.trim().to_string()))
        }
        AnySyncStateEvent::RoomAvatar(avatar_ev) => {
            let _orig = avatar_ev.as_original()?;
            Some(("room_avatar_changed", String::new()))
        }
        AnySyncStateEvent::RoomEncryption(enc_ev) => {
            let _orig = enc_ev.as_original()?;
            Some(("room_encryption_enabled", String::new()))
        }
        _ => None,
    }
}

/// Maps a raw Matrix room lifecycle state event JSON into a [`ChatMessageDto`]
/// for the classic timeline path.
pub(crate) fn map_classic_lifecycle_state_event(
    state_ev: &AnySyncStateEvent,
    room_id: &str,
    my_user_id: &str,
    member_profiles: &HashMap<String, MemberProfileInfo>,
) -> Option<ChatMessageDto> {
    let (kind, body) = classify_room_lifecycle_state_event(state_ev, member_profiles)?;
    let sender_id = state_ev.sender().to_string();
    let sender_name = resolve_member_display_name(&sender_id, member_profiles);
    Some(ChatMessageDto {
        id: state_ev.event_id().to_string(),
        room_id: room_id.to_string(),
        is_own: sender_id == my_user_id,
        is_read_by_other: false,
        sender_id,
        sender_name,
        body,
        timestamp_ms: state_ev.origin_server_ts().0.into(),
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
    })
}

pub(crate) fn extract_pin_notice_from_raw_json(
    raw_json: &str,
) -> Option<(&'static str, Option<String>)> {
    let val: serde_json::Value = serde_json::from_str(raw_json).ok()?;
    let ev_type = val.get("type").and_then(|v| v.as_str())?;
    if ev_type != "m.room.pinned_events" {
        return None;
    }
    let current_pinned: Vec<String> = val
        .get("content")
        .and_then(|c| c.get("pinned"))
        .and_then(|p| p.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(ToOwned::to_owned))
                .collect()
        })
        .unwrap_or_default();
    let prev_pinned: Option<Vec<String>> = val
        .get("unsigned")
        .and_then(|u| u.get("prev_content"))
        .and_then(|pc| pc.get("pinned"))
        .and_then(|p| p.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(ToOwned::to_owned))
                .collect()
        });
    Some(classify_pinned_events_change(
        &current_pinned,
        prev_pinned.as_deref(),
    ))
}

#[cfg(test)]
pub(crate) fn apply_read_receipts_in_order(
    msgs: &mut [ChatMessageDto],
    ordered_event_ids: &[String],
    other_read_event_ids: &HashSet<String>,
) {
    let watermarks: Vec<MemberReadWatermark> = other_read_event_ids
        .iter()
        .enumerate()
        .map(|(i, ev_id)| MemberReadWatermark {
            user_id: format!("@other{i}:example.com"),
            display_name: format!("other{i}"),
            avatar_url: None,
            event_id: ev_id.clone(),
            timestamp_ms: None,
        })
        .collect();
    apply_per_user_read_receipts_in_order(
        msgs,
        ordered_event_ids,
        &watermarks,
        &HashMap::new(),
        &HashMap::new(),
    );
}

pub(crate) fn aggregate_reaction_counts(
    by_key: HashMap<String, HashSet<String>>,
    my_user_id: &str,
) -> Vec<ReactionCountDto> {
    let mut list: Vec<ReactionCountDto> = by_key
        .into_iter()
        .map(|(key, senders)| {
            let mut sorted_senders: Vec<String> = senders.into_iter().collect();
            sorted_senders.sort();
            sorted_senders.dedup();
            ReactionCountDto {
                key,
                count: sorted_senders.len() as u32,
                reacted_by_me: sorted_senders.iter().any(|u| u == my_user_id),
                senders: sorted_senders,
            }
        })
        .collect();
    list.sort_by(|a, b| b.count.cmp(&a.count).then(a.key.cmp(&b.key)));
    list
}

pub(crate) async fn load_messages(room_id: String, limit: u32) -> Result<Vec<ChatMessageDto>> {
    let (client, _) = engine::current_client()?;
    let owned_id: OwnedRoomId = room_id.parse().context("invalid room_id")?;
    let room = client
        .get_room(&owned_id)
        .ok_or_else(|| anyhow!("room not found: {owned_id}"))?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    let target_limit = super::sdk_timeline::normalize_timeline_limit(limit);
    let page_limit = (target_limit as u32).clamp(1, 100);
    let max_pages = target_limit.div_ceil(page_limit as usize).clamp(4, 200);

    let (member_profiles, member_watermarks) =
        load_member_receipts_and_profiles(&room, &my_user_id).await;

    let mut msgs: Vec<ChatMessageDto> = Vec::new();
    let mut ordered_event_ids: Vec<String> = Vec::new();
    let mut seen_order_ids: HashSet<String> = HashSet::new();
    let mut seen_event_ids: HashSet<String> = HashSet::new();
    let mut reactions_map: HashMap<String, HashMap<String, HashSet<String>>> = HashMap::new();
    let mut edits_map: VerifiedEditMap = HashMap::new();
    let mut call_raw_jsons: Vec<String> = Vec::new();
    let mut poll_raw_jsons: Vec<String> = Vec::new();
    let mut tried_key_backup = false;

    loop {
        let mut next_from: Option<String> = None;
        let mut saw_encrypted = false;

        for page in 0..max_pages {
            let mut last_err = None;
            let mut fetched = None;
            for attempt in 0..2 {
                let mut options = MessagesOptions::backward();
                options.limit = UInt::from(page_limit);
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
                let raw_json_str = event.raw().json().get();
                if let Ok(raw_val) = serde_json::from_str::<serde_json::Value>(raw_json_str) {
                    if let Some(ev_type) = raw_val.get("type").and_then(|v| v.as_str()) {
                        if ev_type.starts_with("m.call.") {
                            call_raw_jsons.push(raw_json_str.to_string());
                        } else if ev_type.starts_with("org.matrix.msc3381.poll.")
                            || ev_type.starts_with("m.poll.")
                        {
                            poll_raw_jsons.push(raw_json_str.to_string());
                        }
                    }
                }
                let Ok(deserialized) = event.raw().deserialize() else {
                    continue;
                };
                let sync_ev: matrix_sdk::ruma::events::AnySyncTimelineEvent = deserialized.into();
                let raw_ev_id = sync_ev.event_id().to_string();
                if seen_order_ids.insert(raw_ev_id.clone()) {
                    ordered_event_ids.push(raw_ev_id);
                }
                let ml = match sync_ev {
                    matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(ml) => ml,
                    matrix_sdk::ruma::events::AnySyncTimelineEvent::State(
                        AnySyncStateEvent::RoomPinnedEvents(pin_ev),
                    ) => {
                        let Some(orig) = pin_ev.as_original() else {
                            continue;
                        };
                        let ev_id = orig.event_id.to_string();
                        if !seen_event_ids.insert(ev_id.clone()) {
                            continue;
                        }
                        let current_pinned: Vec<String> =
                            orig.content.pinned.iter().map(|e| e.to_string()).collect();
                        let prev_pinned: Option<Vec<String>> = orig
                            .unsigned
                            .prev_content
                            .as_ref()
                            .and_then(|pc| pc.pinned.as_ref())
                            .map(|list| list.iter().map(|e| e.to_string()).collect());
                        let (kind, target_id) = classify_pinned_events_change(
                            &current_pinned,
                            prev_pinned.as_deref(),
                        );
                        let sender_id = orig.sender.to_string();
                        let sender_name =
                            resolve_member_display_name(&sender_id, &member_profiles);
                        let body = format_pin_notice_body(&sender_name, kind);
                        msgs.push(ChatMessageDto {
                            id: ev_id,
                            room_id: room_id.clone(),
                            is_own: sender_id == my_user_id,
                            is_read_by_other: false,
                            sender_id,
                            sender_name,
                            body,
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
                            read_receipts: Vec::new(),
                            call_id: None,
                            call_kind: None,
                            call_video: None,
                            call_duration_ms: None,
                            system_event_kind: Some(kind.to_string()),
                            system_target_event_id: target_id,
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
                        });
                        continue;
                    }
                    matrix_sdk::ruma::events::AnySyncTimelineEvent::State(state_ev) => {
                        if let Some(dto) = map_classic_lifecycle_state_event(
                            &state_ev,
                            &room_id,
                            &my_user_id,
                            &member_profiles,
                        ) {
                            if seen_event_ids.insert(dto.id.clone()) {
                                msgs.push(dto);
                            }
                        }
                        continue;
                    }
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

                        let fields = extract_msg_fields_full(
                            &orig.content.msgtype,
                            Some(event.raw().json().get()),
                        );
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
                            body: fields.body,
                            timestamp_ms: orig.origin_server_ts.0.into(),
                            is_notice: fields.is_notice,
                            is_edited: false,
                            reply_to_event_id: reply_to,
                            media_kind: fields.media_kind,
                            media_filename: fields.media_filename,
                            media_source_json: fields.media_source_json,
                            reactions: Vec::new(),
                            forwarded_from_sender,
                            forwarded_from_room,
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
                            media_width: fields.media_width,
                            media_height: fields.media_height,
                            media_blurhash: fields.media_blurhash,
                            media_duration_ms: fields.media_duration_ms,
                            is_voice_message: fields.is_voice_message.then_some(true),
                            voice_waveform: fields.voice_waveform,
                            formatted_body: fields.formatted_body,
                            poll_json: None,
                            is_silent: fields.is_silent.then_some(true),
                            location_geo_uri: fields.location_geo_uri,
                            contact_card_json: fields.contact_card_json,
                        });
                    }
                    AnySyncMessageLikeEvent::Sticker(sticker) => {
                        let Some(orig) = sticker.as_original() else {
                            continue;
                        };
                        let ev_id = orig.event_id.to_string();
                        if !seen_event_ids.insert(ev_id.clone()) {
                            continue;
                        }
                        let fields = extract_sticker_fields(
                            &orig.content,
                            Some(event.raw().json().get()),
                        );
                        let sender_id = orig.sender.to_string();
                        let sender_name =
                            resolve_member_display_name(&sender_id, &member_profiles);
                        msgs.push(ChatMessageDto {
                            id: ev_id,
                            room_id: room_id.clone(),
                            is_own: sender_id == my_user_id,
                            is_read_by_other: false,
                            sender_id,
                            sender_name,
                            body: fields.body,
                            timestamp_ms: orig.origin_server_ts.0.into(),
                            is_notice: false,
                            is_edited: false,
                            reply_to_event_id: None,
                            media_kind: fields.media_kind,
                            media_filename: fields.media_filename,
                            media_source_json: fields.media_source_json,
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
                            media_width: fields.media_width,
                            media_height: fields.media_height,
                            media_blurhash: fields.media_blurhash,
                            media_duration_ms: None,
                            is_voice_message: None,
                            voice_waveform: None,
                            formatted_body: None,
                            poll_json: None,
                            is_silent: fields.is_silent.then_some(true),
                            location_geo_uri: None,
                            contact_card_json: None,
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
                call_raw_jsons.clear();
                poll_raw_jsons.clear();
                continue;
            }
        }

        break;
    }

    // Emit correlated m.call.invite events as normal timeline messages with real $event_id.
    if !call_raw_jsons.is_empty() {
        let now_ms = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis() as i64)
            .unwrap_or(0);
        let raw_refs: Vec<&str> = call_raw_jsons.iter().map(String::as_str).collect();
        let correlated = correlate_call_timeline_events(&raw_refs, &my_user_id, now_ms);
        for call in correlated.into_values() {
            if !seen_event_ids.insert(call.invite_event_id.clone()) {
                continue;
            }
            let sender_name = resolve_member_display_name(&call.sender_id, &member_profiles);
            let body = format_call_summary_body(&call);
            msgs.push(ChatMessageDto {
                id: call.invite_event_id,
                room_id: room_id.clone(),
                sender_id: call.sender_id,
                sender_name,
                body,
                timestamp_ms: call.timestamp_ms,
                is_own: call.is_own,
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
                read_receipts: Vec::new(),
                call_id: Some(call.call_id),
                call_kind: Some(call.call_kind),
                call_video: Some(call.call_video),
                call_duration_ms: call.call_duration_ms,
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
            });
        }
    }

    if !poll_raw_jsons.is_empty() {
        let poll_refs: Vec<&str> = poll_raw_jsons.iter().map(String::as_str).collect();
        for poll in correlate_poll_timeline_events(&poll_refs, &my_user_id) {
            if !seen_event_ids.insert(poll.event_id.clone()) {
                continue;
            }
            let sender_name = resolve_member_display_name(&poll.sender_id, &member_profiles);
            let is_own = poll.sender_id == my_user_id;
            msgs.push(ChatMessageDto {
                id: poll.event_id,
                room_id: room_id.clone(),
                sender_id: poll.sender_id,
                sender_name,
                body: poll.question,
                timestamp_ms: poll.timestamp_ms,
                is_own,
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
                poll_json: Some(poll.poll_json),
                is_silent: None,
                location_geo_uri: None,
                contact_card_json: None,
            });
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

    let index_by_id: HashMap<String, usize> = msgs
        .iter()
        .enumerate()
        .map(|(idx, m)| (m.id.clone(), idx))
        .collect();

    apply_verified_edits(&mut msgs, &edits_map);

    for (target_id, by_key) in reactions_map {
        if let Some(&idx) = index_by_id.get(&target_id) {
            msgs[idx].reactions = aggregate_reaction_counts(by_key, &my_user_id);
        }
    }

    // Backward pagination yielded newest -> oldest; reverse to chronological order.
    ordered_event_ids.reverse();

    let mut exact_event_receipts: HashMap<String, HashMap<String, Option<i64>>> = HashMap::new();
    for msg in &msgs {
        if !msg.is_own {
            continue;
        }
        let Ok(ev_id) = msg.id.as_str().try_into() else {
            continue;
        };
        for thread in [ReceiptThread::Unthreaded, ReceiptThread::Main] {
            if let Ok(list) = room
                .load_event_receipts(
                    matrix_sdk::ruma::events::receipt::ReceiptType::Read,
                    &thread,
                    ev_id,
                )
                .await
            {
                for (uid, receipt) in list {
                    let uid_str = uid.to_string();
                    if uid_str == my_user_id {
                        continue;
                    }
                    let ts_opt = receipt.ts.map(|t| i64::from(t.0));
                    exact_event_receipts
                        .entry(msg.id.clone())
                        .or_default()
                        .entry(uid_str)
                        .and_modify(|existing| {
                            if ts_opt.is_some() {
                                *existing = ts_opt;
                            }
                        })
                        .or_insert(ts_opt);
                }
            }
        }
    }

    apply_per_user_read_receipts_in_order(
        &mut msgs,
        &ordered_event_ids,
        &member_watermarks,
        &exact_event_receipts,
        &member_profiles,
    );

    if !my_user_id.is_empty() {
        let _ = crate::search_index::index_chat_messages_for_client(
            &client,
            &my_user_id,
            &room_id,
            &msgs,
        )
        .await;
    }

    Ok(msgs)
}

/// Maps a raw Matrix timeline event JSON (either `AnyTimelineEvent` or
/// `AnySyncTimelineEvent`) into a [`ChatMessageDto`].
///
/// Returns `None` for redacted events, non-message events (reactions,
/// redactions, state events, edits/replacements), or malformed JSON.
pub(crate) fn map_raw_event_to_chat_message(
    raw_json: &str,
    room_id: &str,
    my_user_id: &str,
    member_profiles: &HashMap<String, MemberProfileInfo>,
) -> Option<ChatMessageDto> {
    let sync_ev: matrix_sdk::ruma::events::AnySyncTimelineEvent =
        serde_json::from_str(raw_json).ok()?;
    let ml = match sync_ev {
        matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(ml) => ml,
        _ => return None,
    };

    match ml {
        AnySyncMessageLikeEvent::RoomMessage(msg) => {
            let orig = msg.as_original()?;
            let mut reply_to: Option<String> = None;
            if let Some(rel) = &orig.content.relates_to {
                match rel {
                    Relation::Replacement(_) => return None,
                    Relation::Reply(reply) => {
                        reply_to = Some(reply.in_reply_to.event_id.to_string());
                    }
                    _ => {}
                }
            }
            let fields = extract_msg_fields_full(&orig.content.msgtype, Some(raw_json));
            let (forwarded_from_sender, forwarded_from_room) =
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
                    .unwrap_or((None, None));
            let sender_id = orig.sender.to_string();
            let sender_name = resolve_member_display_name(&sender_id, member_profiles);
            Some(ChatMessageDto {
                id: orig.event_id.to_string(),
                room_id: room_id.to_string(),
                is_own: sender_id == my_user_id,
                is_read_by_other: false,
                sender_id,
                sender_name,
                body: fields.body,
                timestamp_ms: orig.origin_server_ts.0.into(),
                is_notice: fields.is_notice,
                is_edited: false,
                reply_to_event_id: reply_to,
                media_kind: fields.media_kind,
                media_filename: fields.media_filename,
                media_source_json: fields.media_source_json,
                reactions: Vec::new(),
                forwarded_from_sender,
                forwarded_from_room,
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
                media_width: fields.media_width,
                media_height: fields.media_height,
                media_blurhash: fields.media_blurhash,
                media_duration_ms: fields.media_duration_ms,
                is_voice_message: fields.is_voice_message.then_some(true),
                voice_waveform: fields.voice_waveform,
                formatted_body: fields.formatted_body,
                poll_json: None,
                is_silent: fields.is_silent.then_some(true),
                location_geo_uri: fields.location_geo_uri,
                contact_card_json: fields.contact_card_json,
            })
        }
        AnySyncMessageLikeEvent::Sticker(sticker) => {
            let orig = sticker.as_original()?;
            let sender_id = orig.sender.to_string();
            let sender_name = resolve_member_display_name(&sender_id, member_profiles);
            let fields = extract_sticker_fields(&orig.content, Some(raw_json));
            Some(ChatMessageDto {
                id: orig.event_id.to_string(),
                room_id: room_id.to_string(),
                is_own: sender_id == my_user_id,
                is_read_by_other: false,
                sender_id,
                sender_name,
                body: fields.body,
                timestamp_ms: orig.origin_server_ts.0.into(),
                is_notice: false,
                is_edited: false,
                reply_to_event_id: None,
                media_kind: fields.media_kind,
                media_filename: fields.media_filename,
                media_source_json: fields.media_source_json,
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
                media_width: fields.media_width,
                media_height: fields.media_height,
                media_blurhash: fields.media_blurhash,
                media_duration_ms: None,
                is_voice_message: None,
                voice_waveform: None,
                formatted_body: None,
                poll_json: None,
                is_silent: fields.is_silent.then_some(true),
                location_geo_uri: None,
                contact_card_json: None,
            })
        }
        AnySyncMessageLikeEvent::RoomEncrypted(enc) => {
            let orig = enc.as_original()?;
            let sender_id = orig.sender.to_string();
            let sender_name = resolve_member_display_name(&sender_id, member_profiles);
            Some(ChatMessageDto {
                id: orig.event_id.to_string(),
                room_id: room_id.to_string(),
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
            })
        }
        _ => {
            let polls = correlate_poll_timeline_events(&[raw_json], my_user_id);
            let poll = polls.into_iter().next()?;
            let sender_name = resolve_member_display_name(&poll.sender_id, member_profiles);
            let is_own = poll.sender_id == my_user_id;
            Some(ChatMessageDto {
                id: poll.event_id,
                room_id: room_id.to_string(),
                is_own,
                is_read_by_other: false,
                sender_id: poll.sender_id,
                sender_name,
                body: poll.question,
                timestamp_ms: poll.timestamp_ms,
                is_notice: false,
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
                poll_json: Some(poll.poll_json),
                is_silent: None,
                location_geo_uri: None,
                contact_card_json: None,
            })
        }
    }
}

/// Fetches a single room event (used to resolve unloaded reply parents and
/// pinned messages). Checks the local `EventCache` first, falls back to
/// `room.event(eid, None)`, decrypts if still encrypted, resolves the sender's
/// member profile, and returns `Ok(None)` when the event is missing (404) or
/// redacted.
pub(crate) async fn fetch_room_event(
    room_id: String,
    event_id: String,
) -> Result<Option<ChatMessageDto>> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = match room_id.as_str().try_into() {
        Ok(id) => id,
        Err(_) => return Ok(None),
    };
    let eid: OwnedEventId = match event_id.parse() {
        Ok(id) => id,
        Err(_) => return Ok(None),
    };
    let Some(room) = client.get_room(rid) else {
        return Ok(None);
    };
    let my_user_id = client
        .user_id()
        .map(|u| u.to_string())
        .unwrap_or_default();

    // 1. Check local EventCache first (instant, works offline).
    let mut raw_json: Option<String> = None;
    let mut cached_replacements: Vec<String> = Vec::new();
    if let Some(event_cache) = client.event_cache() {
        if let Ok((room_event_cache, _drop_handles)) = event_cache.room(room.room_id()).await {
            if let Ok(Some(cached_ev)) = room_event_cache.find_event(&eid).await {
                raw_json = Some(cached_ev.raw().json().get().to_string());
            }
            if let Ok(rels) = room_event_cache
                .find_event_relations(&eid, Some(vec![RelationType::Replacement]))
                .await
            {
                cached_replacements = rels
                    .into_iter()
                    .map(|e| e.raw().json().get().to_string())
                    .collect();
            }
        }
    }

    // 2. Fallback to homeserver `/event/{eventId}` when not in local EventCache.
    if raw_json.is_none() {
        match room.event(&eid, None).await {
            Ok(timeline_ev) => {
                raw_json = Some(timeline_ev.raw().json().get().to_string());
            }
            Err(err) => {
                let kind = err.client_api_error_kind();
                let err_str = err.to_string();
                if matches!(kind, Some(ErrorKind::NotFound | ErrorKind::Forbidden))
                    || err_str.contains("M_NOT_FOUND")
                    || err_str.contains("404")
                {
                    return Ok(None);
                }
                return Err(anyhow::Error::new(err).context("failed to fetch room event"));
            }
        }
    }

    let mut raw_str = match raw_json {
        Some(s) => s,
        None => return Ok(None),
    };

    // 3. Decrypt if the retrieved event is still `m.room.encrypted`.
    let is_encrypted = serde_json::from_str::<serde_json::Value>(&raw_str)
        .ok()
        .and_then(|v| v.get("type").and_then(|t| t.as_str()).map(|t| t == "m.room.encrypted"))
        .unwrap_or(false);
    if is_encrypted {
        if let Ok(enc_raw) = serde_json::from_str::<
            matrix_sdk::ruma::serde::Raw<
                matrix_sdk::ruma::events::room::encrypted::OriginalSyncRoomEncryptedEvent,
            >,
        >(&raw_str)
        {
            if let Ok(decrypted) = room.decrypt_event(&enc_raw, None).await {
                raw_str = decrypted.raw().json().get().to_string();
            } else if client.encryption().backups().are_enabled().await {
                let owned_rid: OwnedRoomId = room.room_id().to_owned();
                if client
                    .encryption()
                    .backups()
                    .download_room_keys_for_room(&owned_rid)
                    .await
                    .is_ok()
                {
                    if let Ok(decrypted) = room.decrypt_event(&enc_raw, None).await {
                        raw_str = decrypted.raw().json().get().to_string();
                    }
                }
            }
        }
    }

    // 4. Resolve sender member profile cleanly without scanning every member.
    let mut member_profiles: HashMap<String, MemberProfileInfo> = HashMap::new();
    if let Ok(val) = serde_json::from_str::<serde_json::Value>(&raw_str) {
        if let Some(sender_str) = val.get("sender").and_then(|v| v.as_str()) {
            if let Ok(sender_uid) =
                <&matrix_sdk::ruma::UserId>::try_from(sender_str)
            {
                if let Ok(Some(member)) = room.get_member_no_sync(sender_uid).await {
                    let display_name = member
                        .display_name()
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty())
                        .unwrap_or_else(|| display_name_fallback(sender_str));
                    member_profiles.insert(
                        sender_str.to_string(),
                        MemberProfileInfo {
                            user_id: sender_str.to_string(),
                            display_name,
                            avatar_url: member.avatar_url().map(|u| u.to_string()),
                        },
                    );
                }
            }
        }
    }

    let Some(mut dto) =
        map_raw_event_to_chat_message(&raw_str, &room_id, &my_user_id, &member_profiles)
    else {
        return Ok(None);
    };

    // 5. Apply any locally cached verified edit (same sender only).
    if !cached_replacements.is_empty() {
        let mut edits_map: VerifiedEditMap = HashMap::new();
        for edit_raw in cached_replacements {
            if let Ok(matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(
                AnySyncMessageLikeEvent::RoomMessage(msg),
            )) = serde_json::from_str::<matrix_sdk::ruma::events::AnySyncTimelineEvent>(&edit_raw)
            {
                if let Some(orig) = msg.as_original() {
                    if let Some(Relation::Replacement(rep)) = &orig.content.relates_to {
                        let (new_body, _, _, _, _) = extract_msg_fields(&rep.new_content.msgtype);
                        record_edit(
                            &mut edits_map,
                            rep.event_id.to_string(),
                            orig.sender.to_string(),
                            orig.origin_server_ts.0.into(),
                            new_body,
                        );
                    }
                }
            }
        }
        let mut single = vec![dto];
        apply_verified_edits(&mut single, &edits_map);
        dto = single.into_iter().next().unwrap();
    }

    Ok(Some(dto))
}

/// Strips fenced (`` ```...``` ``) and inline (`` `...` ``) code spans from
/// `body`, replacing them with spaces so mention scanning ignores code.
fn strip_markdown_code(body: &str) -> String {
    let bytes = body.as_bytes();
    let len = bytes.len();
    let mut out = String::with_capacity(len);
    let mut i = 0;
    let mut in_fence = false;
    let mut in_inline = false;

    while i < len {
        if !in_inline && i + 2 < len && bytes[i] == b'`' && bytes[i + 1] == b'`' && bytes[i + 2] == b'`' {
            in_fence = !in_fence;
            out.push_str("   ");
            i += 3;
            continue;
        }
        if !in_fence && bytes[i] == b'`' {
            in_inline = !in_inline;
            out.push(' ');
            i += 1;
            continue;
        }
        let ch = body[i..].chars().next().unwrap();
        let ch_len = ch.len_utf8();
        if in_inline && ch == '\n' {
            // Unclosed inline code resets at newline.
            in_inline = false;
            out.push('\n');
        } else if in_fence || in_inline {
            out.push(if ch == '\n' { '\n' } else { ' ' });
        } else {
            out.push(ch);
        }
        i += ch_len;
    }
    out
}

fn is_mention_token_char(c: char) -> bool {
    c.is_ascii_alphanumeric()
        || matches!(c, '.' | '_' | '=' | '-' | '/' | '+' | ':' | '[' | ']')
}

fn is_email_localpart_char(c: char) -> bool {
    c.is_alphanumeric() || matches!(c, '_' | '.' | '+' | '-' | '%')
}

/// Extracts Matrix user IDs mentioned in `body` (matching `@localpart:server`
/// and `@localpart` against known `room_member_ids`), ignoring fenced/inline
/// code spans and email addresses, deduplicated in first-appearance order.
pub(crate) fn extract_mentioned_user_ids(body: &str, room_member_ids: &[String]) -> Vec<String> {
    if !body.contains('@') || room_member_ids.is_empty() {
        return Vec::new();
    }

    let mut by_full_lower: HashMap<String, String> = HashMap::new();
    let mut by_localpart_lower: HashMap<String, Vec<String>> = HashMap::new();
    for uid in room_member_ids {
        let trimmed = uid.trim();
        if !trimmed.starts_with('@') {
            continue;
        }
        let lower_full = trimmed.to_ascii_lowercase();
        by_full_lower
            .entry(lower_full)
            .or_insert_with(|| trimmed.to_string());
        if let Some((local, _server)) = trimmed[1..].split_once(':') {
            if !local.is_empty() {
                let list = by_localpart_lower
                    .entry(local.to_ascii_lowercase())
                    .or_default();
                if !list.iter().any(|u| u == trimmed) {
                    list.push(trimmed.to_string());
                }
            }
        }
    }

    let cleaned = strip_markdown_code(body);
    let mut seen: HashSet<String> = HashSet::new();
    let mut result: Vec<String> = Vec::new();

    for (at_idx, _) in cleaned.match_indices('@') {
        // Guard against email addresses / mid-word `@` (e.g. `alice@example.org`).
        if let Some(prev_char) = cleaned[..at_idx].chars().next_back() {
            if is_email_localpart_char(prev_char) {
                continue;
            }
        }

        let after = &cleaned[at_idx + 1..];
        let mut token_end = 0;
        for (rel_idx, ch) in after.char_indices() {
            if is_mention_token_char(ch) {
                token_end = rel_idx + ch.len_utf8();
            } else {
                break;
            }
        }
        if token_end == 0 {
            continue;
        }

        // Trim trailing sentence punctuation such as `.`, `:`, `-`, `]`.
        let raw_token = &after[..token_end];
        let token = raw_token.trim_end_matches(|c: char| matches!(c, '.' | ':' | '-' | '/' | '+'));
        if token.is_empty() {
            continue;
        }

        if token.contains(':') {
            let candidate_full = format!("@{}", token.to_ascii_lowercase());
            if let Some(canonical) = by_full_lower.get(&candidate_full) {
                if seen.insert(canonical.clone()) {
                    result.push(canonical.clone());
                }
            }
        } else {
            let candidate_local = token.to_ascii_lowercase();
            if let Some(matches) = by_localpart_lower.get(&candidate_local) {
                for canonical in matches {
                    if seen.insert(canonical.clone()) {
                        result.push(canonical.clone());
                    }
                }
            }
        }
    }

    result
}

pub(crate) fn build_mentions_for_body(
    body: &str,
    room_member_ids: &[String],
) -> Option<matrix_sdk::ruma::events::Mentions> {
    let matched = extract_mentioned_user_ids(body, room_member_ids);
    if matched.is_empty() {
        return None;
    }
    let user_ids: BTreeSet<matrix_sdk::ruma::OwnedUserId> = matched
        .into_iter()
        .filter_map(|id| id.try_into().ok())
        .collect();
    if user_ids.is_empty() {
        return None;
    }
    Some(matrix_sdk::ruma::events::Mentions::with_user_ids(user_ids))
}

pub(crate) fn build_text_message_content(
    body: String,
    room_member_ids: &[String],
) -> RoomMessageEventContent {
    let mentions = build_mentions_for_body(&body, room_member_ids);
    let content = RoomMessageEventContent::text_plain(body);
    match mentions {
        Some(m) => content.add_mentions(m),
        None => content,
    }
}

pub(crate) fn build_edit_message_content(
    target_id: OwnedEventId,
    new_body: String,
    room_member_ids: &[String],
) -> RoomMessageEventContent {
    let mentions = build_mentions_for_body(&new_body, room_member_ids);
    let base = RoomMessageEventContent::text_plain(new_body);
    let base_with_mentions = match mentions.clone() {
        Some(m) => base.add_mentions(m),
        None => base,
    };
    let mut replacement = base_with_mentions.make_replacement(
        matrix_sdk::ruma::events::room::message::ReplacementMetadata::new(target_id, None),
    );
    if let Some(m) = mentions {
        replacement = replacement.add_mentions(m);
    }
    replacement
}

async fn collect_joined_member_ids(room: &Room) -> Vec<String> {
    let members = match room.members_no_sync(RoomMemberships::JOIN).await {
        Ok(list) if !list.is_empty() => list,
        _ => room.members(RoomMemberships::JOIN).await.unwrap_or_default(),
    };
    members.into_iter().map(|m| m.user_id().to_string()).collect()
}

pub(crate) async fn send_text_message(room_id: String, body: String) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let member_ids = if body.contains('@') {
        collect_joined_member_ids(&room).await
    } else {
        Vec::new()
    };
    let content = build_text_message_content(body, &member_ids);
    let handle = room
        .send_queue()
        .send(content.into())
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
    let member_ids = if body.contains('@') {
        collect_joined_member_ids(&room).await
    } else {
        Vec::new()
    };
    let mut final_content = build_text_message_content(body, &member_ids);
    let reply_meta = matrix_sdk::ruma::events::room::message::Relation::Reply(
        matrix_sdk::ruma::events::relation::Reply::new(
            matrix_sdk::ruma::events::relation::InReplyTo::new(target_id),
        ),
    );
    final_content.relates_to = Some(reply_meta);
    let handle = room
        .send_queue()
        .send(final_content.into())
        .await
        .context("failed to queue reply")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) fn build_formatted_message_content(
    body: String,
    formatted_body: String,
    room_member_ids: &[String],
    reply_to_event_id: Option<OwnedEventId>,
) -> RoomMessageEventContent {
    let mentions = build_mentions_for_body(&body, room_member_ids);
    let mut content = if formatted_body.trim().is_empty() {
        RoomMessageEventContent::text_plain(body)
    } else {
        RoomMessageEventContent::text_html(body, formatted_body)
    };
    if let Some(m) = mentions {
        content = content.add_mentions(m);
    }
    if let Some(target_id) = reply_to_event_id {
        content.relates_to = Some(Relation::Reply(
            matrix_sdk::ruma::events::relation::Reply::new(
                matrix_sdk::ruma::events::relation::InReplyTo::new(target_id),
            ),
        ));
    }
    content
}

pub(crate) async fn send_formatted_message(
    room_id: String,
    body: String,
    formatted_body: String,
    reply_to_event_id: Option<String>,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let parsed_reply: Option<OwnedEventId> = match reply_to_event_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        Some(ev_id) => Some(ev_id.parse().context("invalid reply event_id")?),
        None => None,
    };
    let member_ids = if body.contains('@') {
        collect_joined_member_ids(&room).await
    } else {
        Vec::new()
    };
    let content = build_formatted_message_content(body, formatted_body, &member_ids, parsed_reply);
    let handle = room
        .send_queue()
        .send(content.into())
        .await
        .context("failed to queue formatted message")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) fn build_poll_start_content(
    question: &str,
    options: &[String],
    disclosed: bool,
) -> Result<UnstablePollStartEventContent> {
    let clean_question = question.trim();
    if clean_question.is_empty() {
        return Err(anyhow!("Poll question cannot be empty"));
    }
    let clean_options: Vec<String> = options
        .iter()
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .collect();
    if clean_options.len() < 2 {
        return Err(anyhow!("Poll must have at least 2 options"));
    }
    if clean_options.len() > 20 {
        return Err(anyhow!("Poll cannot have more than 20 options"));
    }

    let answer_vec: Vec<UnstablePollAnswer> = clean_options
        .iter()
        .enumerate()
        .map(|(i, text)| UnstablePollAnswer::new(format!("opt_{}", i + 1), text.clone()))
        .collect();
    let answers = UnstablePollAnswers::try_from(answer_vec)
        .map_err(|e| anyhow!("invalid poll answers: {e}"))?;

    let mut block = UnstablePollStartContentBlock::new(clean_question.to_string(), answers);
    block.kind = if disclosed {
        PollKind::Disclosed
    } else {
        PollKind::Undisclosed
    };
    block.max_selections = UInt::from(1u32);

    let fallback_lines: Vec<String> = clean_options
        .iter()
        .enumerate()
        .map(|(i, text)| format!("{}. {text}", i + 1))
        .collect();
    let fallback_text = format!("{clean_question}\n{}", fallback_lines.join("\n"));

    Ok(NewUnstablePollStartEventContent::plain_text(fallback_text, block).into())
}

pub(crate) fn build_poll_response_content(
    poll_start_event_id: &str,
    option_ids: Vec<String>,
) -> Result<UnstablePollResponseEventContent> {
    let target_id: OwnedEventId = poll_start_event_id
        .trim()
        .parse()
        .context("invalid poll_start_event_id")?;
    let clean_ids: Vec<String> = option_ids
        .into_iter()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    Ok(UnstablePollResponseEventContent::new(clean_ids, target_id))
}

pub(crate) fn build_poll_end_content(
    poll_start_event_id: &str,
    fallback_text: &str,
) -> Result<UnstablePollEndEventContent> {
    let target_id: OwnedEventId = poll_start_event_id
        .trim()
        .parse()
        .context("invalid poll_start_event_id")?;
    let text = fallback_text.trim();
    let clean_text = if text.is_empty() {
        "Poll ended"
    } else {
        text
    };
    Ok(UnstablePollEndEventContent::new(clean_text, target_id))
}

pub(crate) async fn send_poll_start(
    room_id: String,
    question: String,
    options: Vec<String>,
    disclosed: bool,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let content = build_poll_start_content(&question, &options, disclosed)?;
    let handle = room
        .send_queue()
        .send(content.into())
        .await
        .context("failed to queue poll start")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) async fn send_poll_response(
    room_id: String,
    poll_start_event_id: String,
    option_ids: Vec<String>,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let content = build_poll_response_content(&poll_start_event_id, option_ids)?;
    let handle = room
        .send_queue()
        .send(content.into())
        .await
        .context("failed to queue poll response")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) async fn send_poll_end(
    room_id: String,
    poll_start_event_id: String,
    fallback_text: String,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let content = build_poll_end_content(&poll_start_event_id, &fallback_text)?;
    let handle = room
        .send_queue()
        .send(content.into())
        .await
        .context("failed to queue poll end")?;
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
    let member_ids = if new_body.contains('@') {
        collect_joined_member_ids(&room).await
    } else {
        Vec::new()
    };
    let replacement = build_edit_message_content(target_id, new_body, &member_ids);
    let handle = room
        .send_queue()
        .send(replacement.into())
        .await
        .context("failed to queue message edit")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) async fn delete_message_in_room(room: &Room, event_id: &str) -> Result<()> {
    let target_id: OwnedEventId = event_id.parse().context("invalid event_id")?;
    room.send_queue()
        .redact(target_id, None)
        .await
        .context("failed to queue message deletion")?;
    Ok(())
}

pub(crate) async fn delete_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    delete_message_in_room(&room, &event_id).await?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

const REACTION_RELATIONS_MAX_PAGES: usize = 10;
const REACTION_FALLBACK_MAX_PAGES: usize = 10;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum RelationsFetchError {
    /// Homeserver responded with an API/HTTP error (e.g. 404 / M_UNRECOGNIZED).
    UnsupportedOrApiError,
    /// Transport/network failure (offline, refused, DNS, timeout).
    TransportError,
}

#[derive(Debug, Clone)]
pub(crate) struct RawEventPage {
    pub events: Vec<matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent>>,
    pub next_token: Option<String>,
}

fn classify_relations_error(err: &matrix_sdk::Error) -> RelationsFetchError {
    if let matrix_sdk::Error::Http(http_err) = err {
        if http_err.as_client_api_error().is_some() {
            return RelationsFetchError::UnsupportedOrApiError;
        }
        return RelationsFetchError::TransportError;
    }
    RelationsFetchError::UnsupportedOrApiError
}

fn extract_redaction_target_from_raw(raw_json: &str) -> Option<OwnedEventId> {
    let val = serde_json::from_str::<serde_json::Value>(raw_json).ok()?;
    let target = val
        .get("redacts")
        .or_else(|| val.get("content").and_then(|c| c.get("redacts")))
        .and_then(|v| v.as_str())?;
    target.parse::<OwnedEventId>().ok()
}

fn collect_matching_reactions_from_slice(
    events: &[matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent>],
    target_event_id: &str,
    emoji: &str,
    my_user_id: &str,
    redacted_ids: &mut HashSet<OwnedEventId>,
    out: &mut Vec<OwnedEventId>,
    seen_out: &mut HashSet<OwnedEventId>,
) -> bool {
    let mut saw_target = false;
    for raw_ev in events {
        let Ok(sync_ev) = raw_ev.deserialize() else {
            continue;
        };
        if sync_ev.event_id().as_str() == target_event_id {
            saw_target = true;
        }
        match sync_ev {
            matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(
                AnySyncMessageLikeEvent::RoomRedaction(_),
            ) => {
                if let Some(redacted) = extract_redaction_target_from_raw(raw_ev.json().get()) {
                    redacted_ids.insert(redacted);
                }
            }
            matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(
                AnySyncMessageLikeEvent::Reaction(react),
            ) => {
                let Some(orig) = react.as_original() else {
                    continue;
                };
                if orig.sender.as_str() == my_user_id
                    && orig.content.relates_to.event_id.as_str() == target_event_id
                    && orig.content.relates_to.key == emoji
                    && !redacted_ids.contains(&orig.event_id)
                    && seen_out.insert(orig.event_id.clone())
                {
                    out.push(orig.event_id.clone());
                }
            }
            _ => {}
        }
    }
    saw_target
}

/// Resolves the current user's active (unredacted) reaction event IDs for
/// `(target_event_id, emoji)` without being limited to the latest 150 raw room events:
/// 1. Local `EventCache` relations (instant, works offline and at any age).
/// 2. Server `/relations` endpoint (paginated, authoritative across arbitrary age).
/// 3. Multi-page backward `/messages` fallback when `/relations` returns an API/404 error,
///    stopping early once `target_event_id` is reached.
pub(crate) async fn resolve_existing_user_reaction_ids<
    FetchRel,
    FetchRelFut,
    FetchMsg,
    FetchMsgFut,
>(
    target_event_id: &str,
    emoji: &str,
    my_user_id: &str,
    cached_relations: &[matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent>],
    mut fetch_relations_page: FetchRel,
    mut fetch_messages_page: FetchMsg,
) -> Vec<OwnedEventId>
where
    FetchRel: FnMut(Option<String>) -> FetchRelFut,
    FetchRelFut: std::future::Future<Output = std::result::Result<RawEventPage, RelationsFetchError>>,
    FetchMsg: FnMut(Option<String>) -> FetchMsgFut,
    FetchMsgFut: std::future::Future<Output = Result<RawEventPage>>,
{
    let mut existing_reaction_ids: Vec<OwnedEventId> = Vec::new();
    let mut seen_out: HashSet<OwnedEventId> = HashSet::new();
    let mut redacted_ids: HashSet<OwnedEventId> = HashSet::new();

    // 1. Local EventCache relations (zero network; handles offline & arbitrary history).
    if !cached_relations.is_empty() {
        collect_matching_reactions_from_slice(
            cached_relations,
            target_event_id,
            emoji,
            my_user_id,
            &mut redacted_ids,
            &mut existing_reaction_ids,
            &mut seen_out,
        );
        if !existing_reaction_ids.is_empty() {
            return existing_reaction_ids;
        }
    }

    // 2. Server-side /relations endpoint (paginated).
    let mut next_rel_token: Option<String> = None;
    let mut relations_supported = false;
    for page_idx in 0..REACTION_RELATIONS_MAX_PAGES {
        match fetch_relations_page(next_rel_token.clone()).await {
            Ok(page) => {
                relations_supported = true;
                collect_matching_reactions_from_slice(
                    &page.events,
                    target_event_id,
                    emoji,
                    my_user_id,
                    &mut redacted_ids,
                    &mut existing_reaction_ids,
                    &mut seen_out,
                );
                match page.next_token {
                    Some(tok)
                        if !tok.is_empty() && next_rel_token.as_deref() != Some(tok.as_str()) =>
                    {
                        next_rel_token = Some(tok);
                    }
                    _ => break,
                }
            }
            Err(RelationsFetchError::TransportError) => {
                // Offline / unreachable: avoid a second failing network round-trip.
                return existing_reaction_ids;
            }
            Err(RelationsFetchError::UnsupportedOrApiError) => {
                if page_idx > 0 {
                    // Already received at least one valid /relations page.
                    relations_supported = true;
                }
                break;
            }
        }
    }
    if relations_supported {
        return existing_reaction_ids;
    }

    // 3. Fallback: multi-page backward /messages scan (stops early once target event is reached).
    let mut next_msg_token: Option<String> = None;
    for _ in 0..REACTION_FALLBACK_MAX_PAGES {
        let Ok(page) = fetch_messages_page(next_msg_token.clone()).await else {
            break;
        };
        if page.events.is_empty() {
            break;
        }
        let saw_target = collect_matching_reactions_from_slice(
            &page.events,
            target_event_id,
            emoji,
            my_user_id,
            &mut redacted_ids,
            &mut existing_reaction_ids,
            &mut seen_out,
        );
        if saw_target {
            break;
        }
        match page.next_token {
            Some(tok) if !tok.is_empty() && next_msg_token.as_deref() != Some(tok.as_str()) => {
                next_msg_token = Some(tok);
            }
            _ => break,
        }
    }

    existing_reaction_ids
}

pub(crate) async fn send_reaction_in_room(
    client: &matrix_sdk::Client,
    room: &Room,
    event_id: &str,
    emoji: &str,
) -> Result<()> {
    let target_id: OwnedEventId = event_id.parse().context("invalid event_id")?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    // 0. Check pending SendQueue echoes so toggling a still-queued reaction aborts it cleanly,
    //    and toggling a reaction whose redaction is still queued aborts that pending redaction.
    let mut pending_reaction_handles: Vec<SendHandle> = Vec::new();
    let mut pending_redaction_handles: HashMap<OwnedEventId, SendHandle> = HashMap::new();
    if let Ok((echoes, _rx)) = room.send_queue().subscribe().await {
        for echo in echoes {
            match echo.content {
                LocalEchoContent::Event {
                    serialized_event,
                    send_handle,
                    ..
                } => {
                    if let Ok(matrix_sdk::ruma::events::AnyMessageLikeEventContent::Reaction(
                        react,
                    )) = serialized_event.deserialize()
                    {
                        if react.relates_to.event_id == target_id
                            && react.relates_to.key == emoji
                        {
                            pending_reaction_handles.push(send_handle);
                        }
                    }
                }
                LocalEchoContent::Redaction {
                    redacts,
                    send_handle,
                    ..
                } => {
                    pending_redaction_handles.insert(redacts, send_handle);
                }
                LocalEchoContent::React { .. } => {}
            }
        }
    }

    if !pending_reaction_handles.is_empty() {
        for handle in pending_reaction_handles {
            let _ = handle.abort().await;
        }
        return Ok(());
    }

    // 1. Gather cached annotation relations from EventCache (zero network).
    let mut cached_relations = Vec::new();
    if let Some(event_cache) = client.event_cache() {
        if let Ok((room_event_cache, _drop_handles)) = event_cache.room(room.room_id()).await {
            if let Ok(events) = room_event_cache
                .find_event_relations(&target_id, Some(vec![RelationType::Annotation]))
                .await
            {
                cached_relations = events.into_iter().map(|e| e.into_raw()).collect();
            }
        }
    }

    let allow_network = room.send_queue().is_enabled() && client.send_queue().is_enabled();
    let rel_target_id = target_id.clone();

    let existing_reaction_ids = resolve_existing_user_reaction_ids(
        event_id,
        emoji,
        &my_user_id,
        &cached_relations,
        |from| {
            let tid = rel_target_id.clone();
            async move {
                if !allow_network {
                    return Err(RelationsFetchError::TransportError);
                }
                let opts = RelationsOptions {
                    from,
                    limit: Some(UInt::from(100u32)),
                    include_relations: IncludeRelations::RelationsOfTypeAndEventType(
                        RelationType::Annotation,
                        TimelineEventType::Reaction,
                    ),
                    ..Default::default()
                };
                match room.relations(tid, opts).await {
                    Ok(response) => Ok(RawEventPage {
                        events: response.chunk.into_iter().map(|e| e.into_raw()).collect(),
                        next_token: response.next_batch_token,
                    }),
                    Err(err) => Err(classify_relations_error(&err)),
                }
            }
        },
        |from| async move {
            if !allow_network {
                return Err(anyhow!("send queue disabled / offline"));
            }
            let mut options = MessagesOptions::backward();
            options.limit = UInt::from(150u32);
            options.from = from;
            let response = room.messages(options).await?;
            Ok(RawEventPage {
                events: response.chunk.into_iter().map(|e| e.into_raw()).collect(),
                next_token: response.end,
            })
        },
    )
    .await;

    if !existing_reaction_ids.is_empty() {
        let mut to_redact: Vec<OwnedEventId> = Vec::new();
        let mut pending_to_abort: Vec<SendHandle> = Vec::new();
        for reaction_id in existing_reaction_ids {
            if let Some(handle) = pending_redaction_handles.remove(&reaction_id) {
                pending_to_abort.push(handle);
            } else {
                to_redact.push(reaction_id);
            }
        }
        if to_redact.is_empty() && !pending_to_abort.is_empty() {
            // User toggled off offline and is now toggling the same reaction back on.
            for handle in pending_to_abort {
                let _ = handle.abort().await;
            }
            return Ok(());
        }
        for reaction_id in to_redact {
            room.send_queue()
                .redact(reaction_id, None)
                .await
                .context("failed to queue reaction removal")?;
        }
        return Ok(());
    }

    let content = ReactionEventContent::new(Annotation::new(target_id, emoji.to_string()));
    room.send_queue()
        .send(content.into())
        .await
        .context("failed to queue reaction")?;
    Ok(())
}

pub(crate) async fn send_reaction(room_id: String, event_id: String, emoji: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    send_reaction_in_room(&client, &room, &event_id, &emoji).await?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) fn is_pin_forbidden_error(err: &matrix_sdk::Error) -> bool {
    if let matrix_sdk::Error::Http(http_err) = err {
        if matches!(http_err.client_api_error_kind(), Some(ErrorKind::Forbidden)) {
            return true;
        }
        if let Some(api_err) = http_err.as_client_api_error() {
            if api_err.status_code.as_u16() == 403 {
                return true;
            }
        }
    }
    let lower = err.to_string().to_ascii_lowercase();
    lower.contains("m_forbidden") || lower.contains("403")
}

fn map_pin_error(err: matrix_sdk::Error, action: &str) -> anyhow::Error {
    if is_pin_forbidden_error(&err) {
        anyhow!("M_FORBIDDEN: pin_permission_denied")
    } else {
        anyhow::Error::new(err).context(format!("failed to {action} message"))
    }
}

pub(crate) async fn pin_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    if let Some(uid) = client.user_id() {
        let pl = room.power_levels_or_default().await;
        if !super::rooms::can_user_pin_messages(false, &pl, uid) {
            return Err(anyhow!("M_FORBIDDEN: pin_permission_denied"));
        }
    }
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.pin_event(target_id)
        .await
        .map_err(|e| map_pin_error(e, "pin"))?;
    engine::mark_room_dirty(&room_id);
    Ok(())
}

pub(crate) async fn unpin_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    if let Some(uid) = client.user_id() {
        let pl = room.power_levels_or_default().await;
        if !super::rooms::can_user_pin_messages(false, &pl, uid) {
            return Err(anyhow!("M_FORBIDDEN: pin_permission_denied"));
        }
    }
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.unpin_event(target_id)
        .await
        .map_err(|e| map_pin_error(e, "unpin"))?;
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

pub(crate) fn build_partial_read_receipt_plan(event_id: &str) -> Result<ReadReceiptPlan> {
    let trimmed = event_id.trim();
    if !is_valid_matrix_event_id(trimmed) {
        return Err(anyhow!("invalid event_id"));
    }
    Ok(ReadReceiptPlan {
        target_event_id: trimmed.to_string(),
        send_public_read: true,
        send_fully_read: true,
    })
}

/// Sends `m.read` and `m.fully_read` strictly up to `event_id` WITHOUT advancing
/// to the room head, WITHOUT clearing the MSC2867 manual unread flag, and
/// WITHOUT latching `locally_read_rooms` to 0 (Feature 7 partial scroll read).
pub(crate) async fn mark_read_up_to(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let plan = build_partial_read_receipt_plan(&event_id)?;

    let Some(room) = client.get_room(rid) else {
        return Ok(());
    };

    let target_id: OwnedEventId = plan
        .target_event_id
        .parse()
        .context("resolved invalid target event_id")?;

    let mut req = SetReadMarkerRequest::new(rid.to_owned());
    req.fully_read = Some(target_id.clone());
    req.read_receipt = Some(target_id.clone());

    if let Err(multi_err) = client.send(req).await {
        eprintln!(
            "[BRISK_READ] set_read_marker (partial) failed for {room_id} ({multi_err}); falling back to sequential receipts"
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
            eprintln!("[BRISK_READ] FullyRead (partial) receipt failed for {room_id}: {e}");
        }
        read_res.context("failed to send partial read receipt")?;
    }

    engine::mark_room_dirty(&room_id);
    Ok(())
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

pub(crate) fn build_attachment_config(caption: Option<&str>) -> AttachmentConfig {
    let mut config = AttachmentConfig::new();
    if let Some(raw) = caption {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            config = config.caption(Some(
                matrix_sdk::ruma::events::room::message::TextMessageEventContent::plain(
                    trimmed.to_string(),
                ),
            ));
        }
    }
    config
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn build_attachment_config_with_meta(
    mime_type: &str,
    file_size_bytes: u64,
    caption: Option<&str>,
    width: Option<u32>,
    height: Option<u32>,
    blurhash: Option<&str>,
    duration_ms: Option<u64>,
    is_voice: bool,
    waveform: Option<&[u16]>,
) -> (mime::Mime, AttachmentConfig) {
    let parsed_mime: mime::Mime = mime_type
        .trim()
        .parse()
        .unwrap_or(mime::APPLICATION_OCTET_STREAM);
    let effective_mime = if is_voice && parsed_mime.type_() != mime::AUDIO {
        "audio/ogg".parse().unwrap_or(parsed_mime)
    } else {
        parsed_mime
    };

    let mut config = build_attachment_config(caption);
    let size = Some(UInt::new_saturating(file_size_bytes));
    let clean_blurhash = blurhash
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string());

    if is_voice {
        let waveform_f32 = waveform
            .filter(|w| !w.is_empty())
            .map(|wf| wf.iter().map(|v| ((*v).min(1024) as f32) / 1024.0).collect::<Vec<f32>>());
        let duration = duration_ms.map(Duration::from_millis);
        config = config.info(AttachmentInfo::Voice(BaseAudioInfo {
            duration,
            size,
            waveform: waveform_f32,
        }));

        // Guarantee MSC3245 voice marker & MSC1767 audio block even if only duration
        // or only waveform was supplied.
        let mut extra = serde_json::Map::new();
        extra.insert("org.matrix.msc3245.voice".to_string(), serde_json::json!({}));
        let mut msc_audio = serde_json::Map::new();
        if let Some(dur) = duration_ms {
            msc_audio.insert("duration".to_string(), serde_json::json!(dur));
        }
        if let Some(wf) = waveform.filter(|w| !w.is_empty()) {
            let clamped: Vec<u16> = wf.iter().map(|v| (*v).min(1024)).collect();
            msc_audio.insert("waveform".to_string(), serde_json::json!(clamped));
        }
        if !msc_audio.is_empty() {
            extra.insert(
                "org.matrix.msc1767.audio".to_string(),
                serde_json::Value::Object(msc_audio),
            );
        }
        config = config.extra_content(Some(extra));
    } else if effective_mime.type_() == mime::IMAGE {
        config = config.info(AttachmentInfo::Image(BaseImageInfo {
            height: height.map(UInt::from),
            width: width.map(UInt::from),
            size,
            blurhash: clean_blurhash,
            is_animated: None,
        }));
    } else if effective_mime.type_() == mime::VIDEO {
        config = config.info(AttachmentInfo::Video(BaseVideoInfo {
            duration: duration_ms.map(Duration::from_millis),
            height: height.map(UInt::from),
            width: width.map(UInt::from),
            size,
            blurhash: clean_blurhash,
        }));
    } else if effective_mime.type_() == mime::AUDIO {
        let waveform_f32 = waveform
            .filter(|w| !w.is_empty())
            .map(|wf| wf.iter().map(|v| ((*v).min(1024) as f32) / 1024.0).collect::<Vec<f32>>());
        config = config.info(AttachmentInfo::Audio(BaseAudioInfo {
            duration: duration_ms.map(Duration::from_millis),
            size,
            waveform: waveform_f32,
        }));
    } else {
        config = config.info(AttachmentInfo::File(BaseFileInfo { size }));
    }

    (effective_mime, config)
}

#[allow(clippy::too_many_arguments)]
pub(crate) async fn send_file_attachment(
    room_id: String,
    file_path: String,
    filename: String,
    mime_type: String,
    caption: Option<String>,
    width: Option<u32>,
    height: Option<u32>,
    blurhash: Option<String>,
    duration_ms: Option<u64>,
    is_voice: bool,
    waveform: Option<Vec<u16>>,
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

    let (parsed_mime, config) = build_attachment_config_with_meta(
        &mime_type,
        data.len() as u64,
        caption.as_deref(),
        width,
        height,
        blurhash.as_deref(),
        duration_ms,
        is_voice,
        waveform.as_deref(),
    );
    let handle = room
        .send_queue()
        .send_attachment(filename, parsed_mime, data, config)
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ForwardedMediaAction {
    /// Both source and target are unencrypted; no encryption key material exists.
    KeepPlain,
    /// Source is encrypted and target is unencrypted: decrypt strictly in memory
    /// and re-upload plaintext to a fresh mxc:// URL without copying key material.
    ReuploadPlain,
    /// Target is encrypted (from either encrypted or plain source): download/decrypt
    /// strictly in memory and encrypt with a brand-new random AES-256-CTR key & IV
    /// uploaded to a fresh mxc:// URL.
    ReuploadEncrypted,
}

fn decide_forwarded_media_action(
    source: &MediaSource,
    target_is_encrypted: bool,
) -> ForwardedMediaAction {
    match (source, target_is_encrypted) {
        (_, true) => ForwardedMediaAction::ReuploadEncrypted,
        (MediaSource::Encrypted(_), false) => ForwardedMediaAction::ReuploadPlain,
        (MediaSource::Plain(_), false) => ForwardedMediaAction::KeepPlain,
    }
}

fn infer_forwarded_media_mime(
    media_kind: Option<&str>,
    media_filename: Option<&str>,
    bytes: &[u8],
) -> mime::Mime {
    let kind = media_kind.map(|s| s.trim().to_ascii_lowercase());
    let ext = media_filename
        .and_then(|name| std::path::Path::new(name.trim()).extension())
        .and_then(|e| e.to_str())
        .map(|e| e.to_ascii_lowercase());

    let by_ext: Option<&str> = match ext.as_deref() {
        Some("png") => Some("image/png"),
        Some("jpg") | Some("jpeg") => Some("image/jpeg"),
        Some("webp") => Some("image/webp"),
        Some("gif") => Some("image/gif"),
        Some("heic") => Some("image/heic"),
        Some("avif") => Some("image/avif"),
        Some("svg") => Some("image/svg+xml"),
        Some("mp4") => Some("video/mp4"),
        Some("mov") => Some("video/quicktime"),
        Some("webm") => Some(if kind.as_deref() == Some("audio") {
            "audio/webm"
        } else {
            "video/webm"
        }),
        Some("mkv") => Some("video/x-matroska"),
        Some("mp3") => Some("audio/mpeg"),
        Some("ogg") | Some("opus") => Some("audio/ogg"),
        Some("m4a") => Some("audio/mp4"),
        Some("wav") => Some("audio/wav"),
        Some("flac") => Some("audio/flac"),
        Some("pdf") => Some("application/pdf"),
        Some("txt") => Some("text/plain"),
        Some("json") => Some("application/json"),
        Some("zip") => Some("application/zip"),
        _ => None,
    };

    if let Some(m) = by_ext.and_then(|s| s.parse::<mime::Mime>().ok()) {
        return m;
    }

    // Sniff common binary signatures when filename/extension is missing or generic.
    let by_magic: Option<&str> = if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("image/png")
    } else if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        Some("image/jpeg")
    } else if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        Some("image/gif")
    } else if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        Some("image/webp")
    } else if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WAVE" {
        Some("audio/wav")
    } else if bytes.starts_with(b"%PDF-") {
        Some("application/pdf")
    } else if bytes.starts_with(b"OggS") {
        Some("audio/ogg")
    } else if bytes.starts_with(b"fLaC") {
        Some("audio/flac")
    } else if bytes.len() >= 8 && &bytes[4..8] == b"ftyp" {
        Some(if kind.as_deref() == Some("audio") {
            "audio/mp4"
        } else {
            "video/mp4"
        })
    } else if bytes.starts_with(b"PK\x03\x04") {
        Some("application/zip")
    } else {
        None
    };

    by_magic
        .and_then(|s| s.parse::<mime::Mime>().ok())
        .unwrap_or(mime::APPLICATION_OCTET_STREAM)
}

async fn prepare_forwarded_media_source<DownloadFut, UploadPlainFut, UploadEncFut>(
    source: MediaSource,
    target_is_encrypted: bool,
    media_kind: Option<&str>,
    media_filename: Option<&str>,
    max_upload_bytes: u64,
    download_decrypted: impl FnOnce(MediaSource) -> DownloadFut,
    upload_plain: impl FnOnce(mime::Mime, Vec<u8>) -> UploadPlainFut,
    upload_encrypted: impl FnOnce(Vec<u8>) -> UploadEncFut,
) -> Result<MediaSource>
where
    DownloadFut: std::future::Future<Output = Result<Vec<u8>>>,
    UploadPlainFut: std::future::Future<Output = Result<matrix_sdk::ruma::OwnedMxcUri>>,
    UploadEncFut: std::future::Future<Output = Result<matrix_sdk::ruma::events::room::EncryptedFile>>,
{
    use matrix_sdk::ruma::events::room::EncryptedFileInfo;

    match decide_forwarded_media_action(&source, target_is_encrypted) {
        ForwardedMediaAction::KeepPlain => Ok(source),
        ForwardedMediaAction::ReuploadPlain => {
            let src_url = match &source {
                MediaSource::Encrypted(f) => f.url.clone(),
                MediaSource::Plain(u) => u.clone(),
            };
            // Download and decrypt strictly in memory (never written to disk).
            let bytes = download_decrypted(source).await?;
            validate_media_file_size_bytes(bytes.len() as u64, max_upload_bytes)?;
            let mime_type = infer_forwarded_media_mime(media_kind, media_filename, &bytes);
            let new_uri = upload_plain(mime_type, bytes).await?;
            if new_uri == src_url {
                return Err(anyhow!(
                    "refusing to reuse source encrypted media URI when forwarding to an unencrypted room"
                ));
            }
            Ok(MediaSource::Plain(new_uri))
        }
        ForwardedMediaAction::ReuploadEncrypted => {
            let src_url = match &source {
                MediaSource::Encrypted(f) => f.url.clone(),
                MediaSource::Plain(u) => u.clone(),
            };
            let mut src_v2_material: Option<(Vec<u8>, Vec<u8>)> = match &source {
                MediaSource::Encrypted(f) => match &f.info {
                    EncryptedFileInfo::V2(v2) => {
                        Some((v2.k.as_bytes().to_vec(), v2.iv.as_bytes().to_vec()))
                    }
                    _ => None,
                },
                MediaSource::Plain(_) => None,
            };

            // Download and decrypt strictly in memory (never written to disk).
            let bytes = download_decrypted(source).await?;
            validate_media_file_size_bytes(bytes.len() as u64, max_upload_bytes)?;
            let new_file = upload_encrypted(bytes).await?;

            // Defense-in-depth: never allow reusing source mxc URI, key, or IV.
            if new_file.url == src_url {
                return Err(anyhow!(
                    "refusing to reuse source media URI when forwarding to an encrypted room"
                ));
            }
            if let (Some((mut src_k, mut src_iv)), EncryptedFileInfo::V2(new_v2)) =
                (src_v2_material.take(), &new_file.info)
            {
                let reused = new_v2.k.as_bytes() == src_k.as_slice()
                    || new_v2.iv.as_bytes() == src_iv.as_slice();
                src_k.fill(0);
                src_iv.fill(0);
                if reused {
                    return Err(anyhow!(
                        "refusing to reuse source encryption key or IV when forwarding media"
                    ));
                }
            }
            Ok(MediaSource::Encrypted(Box::new(new_file)))
        }
    }
}

fn build_forwarded_event_content(
    body: &str,
    source_sender: &str,
    source_room: Option<&str>,
    media_kind: Option<&str>,
    media_filename: Option<&str>,
    media_source: Option<MediaSource>,
    target_is_encrypted: bool,
) -> Result<serde_json::Map<String, serde_json::Value>> {
    let mut content = serde_json::Map::new();
    let clean_filename = media_filename.map(str::trim).filter(|s| !s.is_empty());

    if let Some(source) = media_source {
        match (&source, target_is_encrypted) {
            (MediaSource::Encrypted(_), false) => {
                return Err(anyhow!(
                    "refusing to emit encrypted media key material into an unencrypted room"
                ));
            }
            (MediaSource::Plain(_), true) => {
                return Err(anyhow!(
                    "refusing to emit unencrypted media URL into an encrypted room"
                ));
            }
            _ => {}
        }

        let msgtype = match media_kind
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
            body.to_string()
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
        content.insert("body".to_string(), serde_json::Value::String(body.to_string()));
    }

    let clean_sender = source_sender.trim();
    if !clean_sender.is_empty() {
        let mut forwarded_meta = serde_json::Map::new();
        forwarded_meta.insert(
            "from_sender".to_string(),
            serde_json::Value::String(clean_sender.to_string()),
        );
        if let Some(src_room) = source_room.map(str::trim).filter(|s| !s.is_empty()) {
            forwarded_meta.insert(
                "from_room".to_string(),
                serde_json::Value::String(src_room.to_string()),
            );
        }
        content.insert(
            "io.github.mirhajian.brisk.forwarded".to_string(),
            serde_json::Value::Object(forwarded_meta),
        );
    }

    Ok(content)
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
    let encryption_state = super::send_queue::resolve_known_encryption_state(&room).await?;
    let target_is_encrypted = encryption_state.is_encrypted();

    let media_source = if let Some(src_json) = media_source_json
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let source: MediaSource =
            serde_json::from_str(src_json).context("invalid media source JSON")?;
        let max_upload_bytes = if decide_forwarded_media_action(&source, target_is_encrypted)
            == ForwardedMediaAction::KeepPlain
        {
            LOCAL_MAX_UPLOAD_BYTES
        } else {
            fetch_max_upload_bytes(&client).await
        };

        let resolved = prepare_forwarded_media_source(
            source,
            target_is_encrypted,
            media_kind.as_deref(),
            media_filename.as_deref(),
            max_upload_bytes,
            |src| {
                let media_client = client.clone();
                async move {
                    media_client
                        .media()
                        .get_media_content(
                            &MediaRequestParameters {
                                source: src,
                                format: MediaFormat::File,
                            },
                            true,
                        )
                        .await
                        .context("failed to download forwarded media")
                }
            },
            |mime_type, bytes| {
                let media_client = client.clone();
                async move {
                    let resp = media_client
                        .media()
                        .upload(&mime_type, bytes, None)
                        .await
                        .context("failed to upload forwarded media")?;
                    Ok(resp.content_uri)
                }
            },
            |bytes| {
                let enc_client = client.clone();
                async move {
                    // Encrypt strictly in memory with a fresh random AES-256-CTR key & IV
                    // via AttachmentEncryptor inside upload_encrypted_file.
                    let mut cursor = std::io::Cursor::new(bytes);
                    enc_client
                        .upload_encrypted_file(&mut cursor)
                        .await
                        .context("failed to encrypt and upload forwarded media")
                }
            },
        )
        .await?;
        Some(resolved)
    } else {
        None
    };

    let content = build_forwarded_event_content(
        &body,
        &source_sender,
        source_room.as_deref(),
        media_kind.as_deref(),
        media_filename.as_deref(),
        media_source,
        target_is_encrypted,
    )?;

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

pub(crate) fn build_silent_text_message_json(
    body: &str,
    room_member_ids: &[String],
    reply_to_event_id: Option<&OwnedEventId>,
) -> Result<serde_json::Map<String, serde_json::Value>> {
    let mut content = build_text_message_content(body.to_string(), room_member_ids);
    if let Some(target_id) = reply_to_event_id {
        content.relates_to = Some(Relation::Reply(
            matrix_sdk::ruma::events::relation::Reply::new(
                matrix_sdk::ruma::events::relation::InReplyTo::new(target_id.clone()),
            ),
        ));
    }
    let mut map = match serde_json::to_value(&content)
        .context("failed to serialize silent text message")?
    {
        serde_json::Value::Object(m) => m,
        _ => return Err(anyhow!("unexpected non-object message JSON")),
    };
    map.insert("im.brisk.silent".to_string(), serde_json::Value::Bool(true));
    Ok(map)
}

pub(crate) async fn send_silent_text_message(
    room_id: String,
    body: String,
    reply_to_event_id: Option<String>,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let parsed_reply: Option<OwnedEventId> = match reply_to_event_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        Some(ev_id) => Some(ev_id.parse().context("invalid reply event_id")?),
        None => None,
    };
    let member_ids = if body.contains('@') {
        collect_joined_member_ids(&room).await
    } else {
        Vec::new()
    };
    let map = build_silent_text_message_json(&body, &member_ids, parsed_reply.as_ref())?;
    let raw = matrix_sdk::ruma::serde::Raw::new(&serde_json::Value::Object(map))
        .context("failed to encode silent message")?
        .cast_unchecked();
    let handle = room
        .send_queue()
        .send_raw(raw, "m.room.message".to_string())
        .await
        .context("failed to queue silent message")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) fn build_location_message_content(
    latitude: f64,
    longitude: f64,
    label: &str,
) -> Result<RoomMessageEventContent> {
    let geo_uri = format_location_geo_uri(latitude, longitude)?;
    let clean_label = label.trim();
    let body = if clean_label.is_empty() {
        format!("Location ({latitude:.5}, {longitude:.5})")
    } else {
        clean_label.to_string()
    };
    Ok(RoomMessageEventContent::new(MessageType::Location(
        LocationMessageEventContent::new(body, geo_uri),
    )))
}

pub(crate) async fn send_location_message(
    room_id: String,
    latitude: f64,
    longitude: f64,
    label: String,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let content = build_location_message_content(latitude, longitude, &label)?;
    let handle = room
        .send_queue()
        .send(content.into())
        .await
        .context("failed to queue location message")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) fn build_contact_card_json(
    contact_user_id: &str,
    display_name: &str,
) -> Result<serde_json::Map<String, serde_json::Value>> {
    let trimmed_uid = contact_user_id.trim();
    let parsed_uid: matrix_sdk::ruma::OwnedUserId = trimmed_uid
        .parse()
        .context("Invalid contact Matrix user ID")?;
    let canonical_uid = parsed_uid.to_string();
    let clean_name = display_name.trim();
    let resolved_name = if clean_name.is_empty() {
        display_name_fallback(&canonical_uid)
    } else {
        clean_name.to_string()
    };
    let fallback_body = format!("Contact: {resolved_name} ({canonical_uid})");
    let mut map = serde_json::Map::new();
    map.insert(
        "msgtype".to_string(),
        serde_json::Value::String("m.text".to_string()),
    );
    map.insert("body".to_string(), serde_json::Value::String(fallback_body));
    map.insert(
        "im.brisk.contact".to_string(),
        serde_json::json!({
            "user_id": canonical_uid,
            "display_name": resolved_name,
        }),
    );
    Ok(map)
}

pub(crate) async fn send_contact_card(
    room_id: String,
    contact_user_id: String,
    display_name: String,
) -> Result<String> {
    let (client, server_name) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    super::send_queue::ensure_encryption_known(&room).await?;
    let normalized_uid = super::matrix_api::normalize_user_id(&contact_user_id, &server_name)?;
    let map = build_contact_card_json(normalized_uid.as_str(), &display_name)?;
    let raw = matrix_sdk::ruma::serde::Raw::new(&serde_json::Value::Object(map))
        .context("failed to encode contact card")?
        .cast_unchecked();
    let handle = room
        .send_queue()
        .send_raw(raw, "m.room.message".to_string())
        .await
        .context("failed to queue contact card")?;
    engine::mark_room_dirty(&room_id);
    Ok(handle.transaction_id().to_string())
}

pub(crate) fn build_sticker_event_json(
    body: &str,
    mime_type: &str,
    size_bytes: u64,
    width: Option<u32>,
    height: Option<u32>,
    source: MediaSource,
    target_is_encrypted: bool,
) -> Result<serde_json::Map<String, serde_json::Value>> {
    let clean_body = body.trim();
    let resolved_body = if clean_body.is_empty() {
        "Sticker".to_string()
    } else {
        clean_body.to_string()
    };
    let clean_mime = mime_type.trim();
    let resolved_mime = if clean_mime.is_empty() {
        "image/png"
    } else {
        clean_mime
    };

    let mut info = serde_json::Map::new();
    info.insert(
        "mimetype".to_string(),
        serde_json::Value::String(resolved_mime.to_string()),
    );
    info.insert(
        "size".to_string(),
        serde_json::Value::Number(size_bytes.into()),
    );
    if let Some(w) = width.filter(|&v| v > 0) {
        info.insert("w".to_string(), serde_json::Value::Number(w.into()));
    }
    if let Some(h) = height.filter(|&v| v > 0) {
        info.insert("h".to_string(), serde_json::Value::Number(h.into()));
    }

    let mut map = serde_json::Map::new();
    map.insert("body".to_string(), serde_json::Value::String(resolved_body));
    map.insert("info".to_string(), serde_json::Value::Object(info));

    match source {
        MediaSource::Encrypted(file) => {
            if !target_is_encrypted {
                return Err(anyhow!(
                    "refusing to attach encrypted sticker file metadata to unencrypted room"
                ));
            }
            map.insert(
                "file".to_string(),
                serde_json::to_value(file).context("failed to serialize encrypted sticker file")?,
            );
        }
        MediaSource::Plain(url) => {
            if target_is_encrypted {
                return Err(anyhow!(
                    "refusing to send plaintext mxc:// sticker into encrypted room"
                ));
            }
            map.insert(
                "url".to_string(),
                serde_json::Value::String(url.to_string()),
            );
        }
    }

    Ok(map)
}

pub(crate) async fn send_sticker_attachment(
    room_id: String,
    file_path: String,
    body: String,
    mime_type: String,
    width: Option<u32>,
    height: Option<u32>,
) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let encryption_state = super::send_queue::resolve_known_encryption_state(&room).await?;
    let target_is_encrypted = encryption_state.is_encrypted();

    let file_len = std::fs::metadata(&file_path)
        .context("failed to inspect sticker file size")?
        .len();
    let max_bytes = fetch_max_upload_bytes(&client).await;
    validate_media_file_size_bytes(file_len, max_bytes)?;

    let data = std::fs::read(&file_path).context("failed to read sticker file")?;
    let size_bytes = data.len() as u64;
    validate_media_file_size_bytes(size_bytes, max_bytes)?;

    let parsed_mime: mime::Mime = mime_type
        .trim()
        .parse()
        .unwrap_or(mime::IMAGE_PNG);

    let source = if target_is_encrypted {
        let mut cursor = std::io::Cursor::new(data);
        let enc_file = client
            .upload_encrypted_file(&mut cursor)
            .await
            .context("failed to encrypt and upload sticker")?;
        MediaSource::Encrypted(Box::new(enc_file))
    } else {
        let resp = client
            .media()
            .upload(&parsed_mime, data, None)
            .await
            .context("failed to upload sticker")?;
        MediaSource::Plain(resp.content_uri)
    };

    let map = build_sticker_event_json(
        &body,
        parsed_mime.as_ref(),
        size_bytes,
        width,
        height,
        source,
        target_is_encrypted,
    )?;
    let raw = matrix_sdk::ruma::serde::Raw::new(&serde_json::Value::Object(map))
        .context("failed to serialize m.sticker event")?
        .cast_unchecked();
    let handle = room
        .send_queue()
        .send_raw(raw, "m.sticker".to_string())
        .await
        .context("failed to queue sticker")?;
    engine::mark_room_dirty(&room_id);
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

    #[test]
    fn f7_mark_read_up_to_strictly_targets_event_and_rejects_invalid_ids() {
        let plan = build_partial_read_receipt_plan("$mid_event")
            .expect("valid matrix event id must succeed");
        assert_eq!(plan.target_event_id, "$mid_event");
        assert!(plan.send_public_read);
        assert!(plan.send_fully_read);

        assert!(build_partial_read_receipt_plan("").is_err());
        assert!(build_partial_read_receipt_plan("local-123").is_err());
        assert!(build_partial_read_receipt_plan("not-an-event").is_err());
    }

    #[test]
    fn f8_per_user_read_receipts_preserve_real_timestamps_none_sorting_and_call_seen() {
        let mut m1 = make_message("$m1", "@me:example.com", "hello", 1000);
        m1.is_own = true;
        let mut call_msg = make_message("$call_inv", "@me:example.com", "Outgoing voice call", 1500);
        call_msg.is_own = true;
        call_msg.call_id = Some("call-99".to_string());
        call_msg.call_kind = Some("outgoing".to_string());
        call_msg.call_video = Some(false);
        let mut m2 = make_message("$m2", "@me:example.com", "unread tail", 2000);
        m2.is_own = true;

        let mut msgs = vec![m1, call_msg, m2];
        let ordered = vec![
            "$m1".to_string(),
            "$call_inv".to_string(),
            "$m2".to_string(),
        ];

        let mut profiles = HashMap::new();
        profiles.insert(
            "@bob:example.com".to_string(),
            MemberProfileInfo {
                user_id: "@bob:example.com".to_string(),
                display_name: "Bob".to_string(),
                avatar_url: Some("mxc://example.com/bob".to_string()),
            },
        );
        profiles.insert(
            "@carol:example.com".to_string(),
            MemberProfileInfo {
                user_id: "@carol:example.com".to_string(),
                display_name: "Carol".to_string(),
                avatar_url: None,
            },
        );
        profiles.insert(
            "@dave:example.com".to_string(),
            MemberProfileInfo {
                user_id: "@dave:example.com".to_string(),
                display_name: "Dave".to_string(),
                avatar_url: None,
            },
        );

        let watermarks = vec![
            // Bob read up to $call_inv with real timestamp 5000.
            MemberReadWatermark {
                user_id: "@bob:example.com".to_string(),
                display_name: "Bob".to_string(),
                avatar_url: Some("mxc://example.com/bob".to_string()),
                event_id: "$call_inv".to_string(),
                timestamp_ms: Some(5000),
            },
            // Carol read up to $m1 with NO timestamp (server omitted ts -> must remain None!).
            MemberReadWatermark {
                user_id: "@carol:example.com".to_string(),
                display_name: "Carol".to_string(),
                avatar_url: None,
                event_id: "$m1".to_string(),
                timestamp_ms: None,
            },
            // Dave read up to $call_inv with newer timestamp 6000.
            MemberReadWatermark {
                user_id: "@dave:example.com".to_string(),
                display_name: "Dave".to_string(),
                avatar_url: None,
                event_id: "$call_inv".to_string(),
                timestamp_ms: Some(6000),
            },
        ];

        // Exact receipt on $m1 for Bob with earlier timestamp 4200 (must be preferred over 5000 on $m1).
        let mut exact: HashMap<String, HashMap<String, Option<i64>>> = HashMap::new();
        exact
            .entry("$m1".to_string())
            .or_default()
            .insert("@bob:example.com".to_string(), Some(4200));

        apply_per_user_read_receipts_in_order(
            &mut msgs,
            &ordered,
            &watermarks,
            &exact,
            &profiles,
        );

        // m1 read by Dave(6000), Bob(exact 4200), Carol(None) — sorted ts desc, None last.
        assert!(msgs[0].is_read_by_other);
        assert_eq!(msgs[0].read_receipts.len(), 3);
        assert_eq!(msgs[0].read_receipts[0].user_id, "@dave:example.com");
        assert_eq!(msgs[0].read_receipts[0].timestamp_ms, Some(6000));
        assert_eq!(msgs[0].read_receipts[1].user_id, "@bob:example.com");
        assert_eq!(msgs[0].read_receipts[1].timestamp_ms, Some(4200));
        assert_eq!(
            msgs[0].read_receipts[1].avatar_url.as_deref(),
            Some("mxc://example.com/bob")
        );
        assert_eq!(msgs[0].read_receipts[2].user_id, "@carol:example.com");
        assert_eq!(msgs[0].read_receipts[2].timestamp_ms, None);

        // Call message ($call_inv) automatically receives seen status and Bob+Dave receipts.
        assert!(msgs[1].is_read_by_other);
        assert_eq!(msgs[1].read_receipts.len(), 2);
        assert_eq!(msgs[1].read_receipts[0].user_id, "@dave:example.com");
        assert_eq!(msgs[1].read_receipts[1].user_id, "@bob:example.com");
        assert_eq!(msgs[1].read_receipts[1].timestamp_ms, Some(5000));

        // m2 is after everyone's watermark -> unread even though Dave's receipt ts (6000) > m2.ts (2000).
        assert!(!msgs[2].is_read_by_other);
        assert!(msgs[2].read_receipts.is_empty());
    }

    #[test]
    fn f13_classify_and_extract_pinned_events_notices() {
        let added = classify_pinned_events_change(
            &["$e1".to_string(), "$e2".to_string()],
            Some(&["$e1".to_string()]),
        );
        assert_eq!(added, ("pinned_added", Some("$e2".to_string())));

        let removed = classify_pinned_events_change(
            &["$e1".to_string()],
            Some(&["$e1".to_string(), "$e2".to_string()]),
        );
        assert_eq!(removed, ("pinned_removed", Some("$e2".to_string())));

        let changed = classify_pinned_events_change(
            &["$e1".to_string(), "$e3".to_string()],
            Some(&["$e1".to_string(), "$e2".to_string()]),
        );
        assert_eq!(changed, ("pinned_changed", Some("$e3".to_string())));

        let raw = r#"{
            "type": "m.room.pinned_events",
            "event_id": "$pin_ev",
            "sender": "@alice:example.com",
            "content": { "pinned": ["$m1", "$m2"] },
            "unsigned": { "prev_content": { "pinned": ["$m1"] } }
        }"#;
        assert_eq!(
            extract_pin_notice_from_raw_json(raw),
            Some(("pinned_added", Some("$m2".to_string())))
        );
    }

    fn sample_encrypted_file(mxc: &str, key_byte: u8, iv_byte: u8) -> matrix_sdk::ruma::events::room::EncryptedFile {
        use matrix_sdk::ruma::OwnedMxcUri;
        use matrix_sdk::ruma::events::room::{
            EncryptedFile, EncryptedFileHashes, V2EncryptedFileInfo,
        };
        let info = V2EncryptedFileInfo::encode([key_byte; 32], [iv_byte; 16]);
        let hashes = EncryptedFileHashes::with_sha256([0xAB; 32]);
        EncryptedFile::new(OwnedMxcUri::from(mxc), info.into(), hashes)
    }

    #[tokio::test]
    async fn bug_a2_09_encrypted_media_to_unencrypted_room_reuploads_plain_without_key_leak() {
        let src_file = sample_encrypted_file("mxc://example.com/secret-orig", 0x11, 0x22);
        let src_url = src_file.url.to_string();
        let source = MediaSource::Encrypted(Box::new(src_file));
        let plaintext = b"\x89PNG\r\n\x1a\nfake-png-data".to_vec();

        let mut uploaded_plain_bytes: Option<(String, Vec<u8>)> = None;
        let resolved = prepare_forwarded_media_source(
            source,
            false,
            Some("image"),
            Some("photo.png"),
            LOCAL_MAX_UPLOAD_BYTES,
            |_| async { Ok(plaintext.clone()) },
            |mime_type, bytes| {
                uploaded_plain_bytes = Some((mime_type.essence_str().to_string(), bytes));
                async { Ok(matrix_sdk::ruma::OwnedMxcUri::from("mxc://example.com/fresh-plain")) }
            },
            |_| async { Err(anyhow!("must not upload encrypted to unencrypted room")) },
        )
        .await
        .expect("prepare_forwarded_media_source should succeed");

        let content = build_forwarded_event_content(
            "photo.png",
            "Alice",
            Some("Secret Room"),
            Some("image"),
            Some("photo.png"),
            Some(resolved),
            false,
        )
        .expect("build_forwarded_event_content should succeed");

        assert!(
            !content.contains_key("file"),
            "encrypted key material must NEVER be copied into an unencrypted room: {content:?}"
        );
        assert_eq!(
            content.get("url").and_then(|v| v.as_str()),
            Some("mxc://example.com/fresh-plain")
        );
        assert_ne!(
            content.get("url").and_then(|v| v.as_str()),
            Some(src_url.as_str()),
            "must never reuse source encrypted mxc URI in unencrypted target"
        );
        assert_eq!(
            uploaded_plain_bytes,
            Some(("image/png".to_string(), plaintext))
        );
    }

    #[tokio::test]
    async fn bug_a2_09_encrypted_media_to_encrypted_room_reencrypts_with_fresh_key_iv_and_mxc() {
        let src_file = sample_encrypted_file("mxc://example.com/secret-orig", 0x11, 0x22);
        let src_url = src_file.url.to_string();
        let src_json = serde_json::to_value(&src_file).unwrap();
        let src_k = src_json["key"]["k"].as_str().unwrap().to_string();
        let src_iv = src_json["iv"].as_str().unwrap().to_string();

        let source = MediaSource::Encrypted(Box::new(src_file));
        let plaintext = b"top-secret-document-bytes".to_vec();

        let mut uploaded_plaintext: Option<Vec<u8>> = None;
        let resolved = prepare_forwarded_media_source(
            source,
            true,
            Some("file"),
            Some("secret.pdf"),
            LOCAL_MAX_UPLOAD_BYTES,
            |_| async { Ok(plaintext.clone()) },
            |_, _| async { Err(anyhow!("must not upload plain to encrypted room")) },
            |bytes| {
                uploaded_plaintext = Some(bytes);
                async { Ok(sample_encrypted_file("mxc://example.com/fresh-enc", 0x33, 0x44)) }
            },
        )
        .await
        .expect("prepare_forwarded_media_source should succeed");

        let content = build_forwarded_event_content(
            "secret.pdf",
            "Alice",
            Some("Secret Room"),
            Some("file"),
            Some("secret.pdf"),
            Some(resolved),
            true,
        )
        .expect("build_forwarded_event_content should succeed");

        assert!(!content.contains_key("url"));
        let new_file = content.get("file").expect("encrypted room must emit fresh file object");
        assert_ne!(new_file["url"].as_str(), Some(src_url.as_str()));
        assert_ne!(new_file["key"]["k"].as_str(), Some(src_k.as_str()));
        assert_ne!(new_file["iv"].as_str(), Some(src_iv.as_str()));
        assert_eq!(uploaded_plaintext, Some(plaintext));
    }

    #[tokio::test]
    async fn bug_a2_09_plain_media_to_encrypted_room_reencrypts_instead_of_plain_url() {
        let source = MediaSource::Plain(matrix_sdk::ruma::OwnedMxcUri::from(
            "mxc://example.com/public-orig",
        ));
        let plaintext = b"public-photo-bytes".to_vec();

        let resolved = prepare_forwarded_media_source(
            source,
            true,
            Some("image"),
            Some("cat.jpg"),
            LOCAL_MAX_UPLOAD_BYTES,
            |_| async { Ok(plaintext.clone()) },
            |_, _| async { Err(anyhow!("must not upload plain to encrypted room")) },
            |_| async { Ok(sample_encrypted_file("mxc://example.com/fresh-enc-2", 0x55, 0x66)) },
        )
        .await
        .expect("prepare_forwarded_media_source should succeed");

        let content = build_forwarded_event_content(
            "cat.jpg",
            "Alice",
            None,
            Some("image"),
            Some("cat.jpg"),
            Some(resolved),
            true,
        )
        .expect("build_forwarded_event_content should succeed");

        assert!(
            !content.contains_key("url"),
            "encrypted target room must never contain plain url field"
        );
        assert_eq!(
            content["file"]["url"].as_str(),
            Some("mxc://example.com/fresh-enc-2")
        );
    }

    #[test]
    fn bug_a2_09_empty_source_sender_omits_forwarded_metadata_entirely() {
        let content_empty = build_forwarded_event_content(
            "hello",
            "",
            Some("Source Room"),
            None,
            None,
            None,
            false,
        )
        .unwrap();
        assert!(
            !content_empty.contains_key("io.github.mirhajian.brisk.forwarded"),
            "empty source_sender must omit io.github.mirhajian.brisk.forwarded entirely, got: {content_empty:?}"
        );

        let content_ws = build_forwarded_event_content(
            "hello",
            "   \t ",
            Some("Source Room"),
            None,
            None,
            None,
            true,
        )
        .unwrap();
        assert!(
            !content_ws.contains_key("io.github.mirhajian.brisk.forwarded"),
            "whitespace-only source_sender must omit io.github.mirhajian.brisk.forwarded entirely"
        );

        let content_named = build_forwarded_event_content(
            "hello",
            "Bob",
            Some("General"),
            None,
            None,
            None,
            false,
        )
        .unwrap();
        let fwd = content_named
            .get("io.github.mirhajian.brisk.forwarded")
            .expect("non-empty source_sender must include forwarded metadata");
        assert_eq!(fwd["from_sender"].as_str(), Some("Bob"));
        assert_eq!(fwd["from_room"].as_str(), Some("General"));
    }

    #[tokio::test]
    async fn bug_a2_09_plain_media_to_unencrypted_room_keeps_plain_url_without_download() {
        let source = MediaSource::Plain(matrix_sdk::ruma::OwnedMxcUri::from(
            "mxc://example.com/public-plain",
        ));

        let resolved = prepare_forwarded_media_source(
            source,
            false,
            Some("image"),
            Some("pic.jpg"),
            LOCAL_MAX_UPLOAD_BYTES,
            |_| async { Err(anyhow!("should not download when plain->plain")) },
            |_, _| async { Err(anyhow!("should not re-upload when plain->plain")) },
            |_| async { Err(anyhow!("should not encrypt when plain->plain")) },
        )
        .await
        .expect("plain->plain should succeed");

        let content = build_forwarded_event_content(
            "pic.jpg",
            "",
            None,
            Some("image"),
            Some("pic.jpg"),
            Some(resolved),
            false,
        )
        .unwrap();

        assert_eq!(
            content.get("url").and_then(|v| v.as_str()),
            Some("mxc://example.com/public-plain")
        );
        assert!(!content.contains_key("file"));
        assert!(!content.contains_key("io.github.mirhajian.brisk.forwarded"));
    }

    #[tokio::test]
    async fn bug_a2_09_oversized_forwarded_media_rejected_before_upload() {
        let src_file = sample_encrypted_file("mxc://example.com/huge-orig", 0x11, 0x22);
        let source = MediaSource::Encrypted(Box::new(src_file));
        let mut upload_called = false;

        let res = prepare_forwarded_media_source(
            source,
            false,
            Some("file"),
            Some("huge.bin"),
            1024,
            |_| async { Ok(vec![0u8; 2048]) },
            |_, _| {
                upload_called = true;
                async { Ok(matrix_sdk::ruma::OwnedMxcUri::from("mxc://example.com/never")) }
            },
            |_| async { Err(anyhow!("unexpected encrypted upload")) },
        )
        .await;

        assert!(res.is_err(), "oversized media must fail upload limit check");
        assert!(!upload_called, "upload must not run when size exceeds limit");
    }

    #[tokio::test]
    async fn bug_a2_09_defense_in_depth_rejects_reused_key_iv_or_mxc() {
        // Reused key/iv on encrypted -> encrypted
        let src_file = sample_encrypted_file("mxc://example.com/orig", 0xAA, 0xBB);
        let res_reused_key = prepare_forwarded_media_source(
            MediaSource::Encrypted(Box::new(src_file)),
            true,
            Some("file"),
            Some("a.bin"),
            LOCAL_MAX_UPLOAD_BYTES,
            |_| async { Ok(b"hello".to_vec()) },
            |_, _| async { Err(anyhow!("unexpected")) },
            |_| async { Ok(sample_encrypted_file("mxc://example.com/new-uri", 0xAA, 0xCC)) },
        )
        .await;
        assert!(res_reused_key.is_err(), "must reject reused AES key");

        // Reused mxc URI on encrypted -> plain
        let src_file2 = sample_encrypted_file("mxc://example.com/orig2", 0xAA, 0xBB);
        let res_reused_mxc = prepare_forwarded_media_source(
            MediaSource::Encrypted(Box::new(src_file2)),
            false,
            Some("file"),
            Some("a.bin"),
            LOCAL_MAX_UPLOAD_BYTES,
            |_| async { Ok(b"hello".to_vec()) },
            |_, _| async { Ok(matrix_sdk::ruma::OwnedMxcUri::from("mxc://example.com/orig2")) },
            |_| async { Err(anyhow!("unexpected")) },
        )
        .await;
        assert!(res_reused_mxc.is_err(), "must reject reused source mxc URI");

        // Direct mismatch passed to build_forwarded_event_content
        let err_enc_in_plain = build_forwarded_event_content(
            "x",
            "Alice",
            None,
            Some("file"),
            None,
            Some(MediaSource::Encrypted(Box::new(sample_encrypted_file(
                "mxc://example.com/x",
                1,
                2,
            )))),
            false,
        );
        assert!(err_enc_in_plain.is_err());

        let err_plain_in_enc = build_forwarded_event_content(
            "x",
            "Alice",
            None,
            Some("file"),
            None,
            Some(MediaSource::Plain(matrix_sdk::ruma::OwnedMxcUri::from(
                "mxc://example.com/x",
            ))),
            true,
        );
        assert!(err_plain_in_enc.is_err());
    }

    #[test]
    fn bug_a2_09_mime_inference_handles_extensions_magic_and_fallback() {
        assert_eq!(
            infer_forwarded_media_mime(Some("image"), Some("IMG_01.JPG"), b"").essence_str(),
            "image/jpeg"
        );
        assert_eq!(
            infer_forwarded_media_mime(Some("audio"), Some("voice.webm"), b"").essence_str(),
            "audio/webm"
        );
        assert_eq!(
            infer_forwarded_media_mime(Some("video"), Some("clip.webm"), b"").essence_str(),
            "video/webm"
        );
        assert_eq!(
            infer_forwarded_media_mime(Some("image"), Some("Attachment"), b"\x89PNG\r\n\x1a\nrest")
                .essence_str(),
            "image/png"
        );
        assert_eq!(
            infer_forwarded_media_mime(Some("file"), None, b"%PDF-1.7\n").essence_str(),
            "application/pdf"
        );
        assert_eq!(
            infer_forwarded_media_mime(Some("file"), Some("mystery.unknown"), b"raw bytes")
                .essence_str(),
            "application/octet-stream"
        );
    }

    fn raw_timeline_event(
        val: serde_json::Value,
    ) -> matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent> {
        matrix_sdk::ruma::serde::Raw::from_json(
            serde_json::value::RawValue::from_string(val.to_string()).unwrap(),
        )
    }

    fn sample_message_event(
        event_id: &str,
        sender: &str,
        ts: u64,
        body: &str,
    ) -> matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent> {
        raw_timeline_event(serde_json::json!({
            "type": "m.room.message",
            "room_id": "!r:example.org",
            "event_id": event_id,
            "sender": sender,
            "origin_server_ts": ts,
            "content": {
                "msgtype": "m.text",
                "body": body,
            }
        }))
    }

    fn sample_reaction_event(
        event_id: &str,
        sender: &str,
        ts: u64,
        target_event_id: &str,
        emoji: &str,
    ) -> matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent> {
        raw_timeline_event(serde_json::json!({
            "type": "m.reaction",
            "room_id": "!r:example.org",
            "event_id": event_id,
            "sender": sender,
            "origin_server_ts": ts,
            "content": {
                "m.relates_to": {
                    "rel_type": "m.annotation",
                    "event_id": target_event_id,
                    "key": emoji,
                }
            }
        }))
    }

    #[tokio::test]
    async fn bug_a2_10_unreact_beyond_150_raw_events_found_via_relations_and_fallback() {
        let target = "$old_msg:example.org";
        let my_uid = "@alice:example.org";
        let old_reaction = sample_reaction_event("$react_old:example.org", my_uid, 200, target, "👍");

        // Build 180 newer filler messages so the old reaction is past the 150-event window.
        let page0: Vec<_> = (0..150)
            .map(|i| sample_message_event(&format!("$filler_{i}:example.org"), "@bob:example.org", 1000 - i, "hi"))
            .collect();
        let mut page1: Vec<_> = (150..180)
            .map(|i| sample_message_event(&format!("$filler_{i}:example.org"), "@bob:example.org", 1000 - i, "hi"))
            .collect();
        page1.push(old_reaction.clone());
        page1.push(sample_message_event(target, "@bob:example.org", 100, "original"));

        // Case 1: Server supports /relations -> finds reaction directly beyond 150 raw events.
        let rel_clone = old_reaction.clone();
        let page0_clone = page0.clone();
        let page1_clone = page1.clone();
        let found_via_relations = resolve_existing_user_reaction_ids(
            target,
            "👍",
            my_uid,
            &[],
            move |_from| {
                let ev = rel_clone.clone();
                async move {
                    Ok(RawEventPage {
                        events: vec![ev],
                        next_token: None,
                    })
                }
            },
            move |from| {
                let p0 = page0_clone.clone();
                let p1 = page1_clone.clone();
                async move {
                    match from.as_deref() {
                        None => Ok(RawEventPage {
                            events: p0,
                            next_token: Some("page1".to_string()),
                        }),
                        Some("page1") => Ok(RawEventPage {
                            events: p1,
                            next_token: None,
                        }),
                        _ => Ok(RawEventPage {
                            events: Vec::new(),
                            next_token: None,
                        }),
                    }
                }
            },
        )
        .await;
        assert_eq!(
            found_via_relations,
            vec!["$react_old:example.org".parse::<OwnedEventId>().unwrap()],
            "/relations must find user reaction older than 150 raw events"
        );

        // Case 2: Server returns 404/unsupported on /relations -> falls back to paginated messages scan.
        let found_via_fallback = resolve_existing_user_reaction_ids(
            target,
            "👍",
            my_uid,
            &[],
            |_from| async { Err(RelationsFetchError::UnsupportedOrApiError) },
            move |from| {
                let p0 = page0.clone();
                let p1 = page1.clone();
                async move {
                    match from.as_deref() {
                        None => Ok(RawEventPage {
                            events: p0,
                            next_token: Some("page1".to_string()),
                        }),
                        Some("page1") => Ok(RawEventPage {
                            events: p1,
                            next_token: None,
                        }),
                        _ => Ok(RawEventPage {
                            events: Vec::new(),
                            next_token: None,
                        }),
                    }
                }
            },
        )
        .await;
        assert_eq!(
            found_via_fallback,
            vec!["$react_old:example.org".parse::<OwnedEventId>().unwrap()],
            "fallback paginated scan must find user reaction beyond 150 raw events when /relations is unsupported"
        );
    }

    #[tokio::test]
    async fn bug_a2_10_delete_and_reaction_route_through_send_queue_offline() {
        use matrix_sdk::authentication::matrix::MatrixSession;
        use matrix_sdk::ruma::{OwnedDeviceId, OwnedRoomId, OwnedUserId};
        use matrix_sdk::send_queue::LocalEchoContent;
        use matrix_sdk::{Client, RoomInfo, RoomState, SessionMeta, SessionTokens, StateChanges};

        let dir = std::env::temp_dir().join(format!(
            "brisk_tl_sq_test_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();

        let user_id: OwnedUserId = "@bug_a2_10_user:example.org".parse().unwrap();
        let device_id: OwnedDeviceId = "BUG_A2_10_DEV".into();
        let room_id: OwnedRoomId = "!bug_a2_10_room:example.org".parse().unwrap();
        let make_session = || MatrixSession {
            meta: SessionMeta {
                user_id: user_id.clone(),
                device_id: device_id.clone(),
            },
            tokens: SessionTokens {
                access_token: "tok_bug_a2_10".to_string(),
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

        // 1. delete_message_in_room must queue a redaction offline via RoomSendQueue.
        let del_res = delete_message_in_room(&room, "$target_del:example.org").await;
        assert!(
            del_res.is_ok(),
            "delete_message must queue through SendQueue offline, got: {del_res:?}"
        );

        // 2. send_reaction_in_room must queue a reaction offline via RoomSendQueue.
        let react_res =
            send_reaction_in_room(&client, &room, "$target_react:example.org", "🔥").await;
        assert!(
            react_res.is_ok(),
            "send_reaction must queue through SendQueue offline, got: {react_res:?}"
        );

        let (echoes, _rx) = room.send_queue().subscribe().await.unwrap();
        let has_redaction = echoes.iter().any(|e| {
            matches!(
                &e.content,
                LocalEchoContent::Redaction { redacts, .. }
                    if redacts.as_str() == "$target_del:example.org"
            )
        });
        let has_reaction = echoes.iter().any(|e| {
            if let LocalEchoContent::Event { serialized_event, .. } = &e.content {
                matches!(
                    serialized_event.deserialize(),
                    Ok(matrix_sdk::ruma::events::AnyMessageLikeEventContent::Reaction(r))
                        if r.relates_to.event_id.as_str() == "$target_react:example.org"
                            && r.relates_to.key == "🔥"
                )
            } else {
                false
            }
        });

        let _ = std::fs::remove_dir_all(&dir);

        assert!(has_redaction, "expected queued Redaction local echo in RoomSendQueue");
        assert!(has_reaction, "expected queued Reaction local echo in RoomSendQueue");
    }

    #[tokio::test]
    async fn bug_a2_10_reaction_lookup_covers_event_cache_redactions_early_stop_and_offline() {
        let target = "$target_msg:example.org";
        let my_uid = "@alice:example.org";

        // 1. EventCache hit returns immediately without touching network (/relations or /messages).
        let cached = vec![sample_reaction_event(
            "$cached_react:example.org",
            my_uid,
            100,
            target,
            "❤️",
        )];
        let mut rel_calls = 0usize;
        let mut msg_calls = 0usize;
        let from_cache = resolve_existing_user_reaction_ids(
            target,
            "❤️",
            my_uid,
            &cached,
            |_| {
                rel_calls += 1;
                async { Err(RelationsFetchError::UnsupportedOrApiError) }
            },
            |_| {
                msg_calls += 1;
                async { Err(anyhow!("must not call /messages on cache hit")) }
            },
        )
        .await;
        assert_eq!(
            from_cache,
            vec!["$cached_react:example.org".parse::<OwnedEventId>().unwrap()]
        );
        assert_eq!(rel_calls, 0);
        assert_eq!(msg_calls, 0);

        // 2. Redacted reaction (separate redaction event on newer page) & other sender/emoji are skipped,
        //    and fallback pagination stops early as soon as target_event_id is encountered.
        let redaction_ev = raw_timeline_event(serde_json::json!({
            "type": "m.room.redaction",
            "room_id": "!r:example.org",
            "event_id": "$red_1:example.org",
            "sender": my_uid,
            "origin_server_ts": 500,
            "redacts": "$react_removed:example.org",
            "content": {}
        }));
        let removed_react =
            sample_reaction_event("$react_removed:example.org", my_uid, 200, target, "👍");
        let other_sender_react = sample_reaction_event(
            "$react_bob:example.org",
            "@bob:example.org",
            205,
            target,
            "👍",
        );
        let active_react =
            sample_reaction_event("$react_active:example.org", my_uid, 210, target, "👍");
        let target_msg = sample_message_event(target, "@bob:example.org", 100, "hello");

        let mut pages_fetched = 0usize;
        let found = resolve_existing_user_reaction_ids(
            target,
            "👍",
            my_uid,
            &[],
            |_| async { Err(RelationsFetchError::UnsupportedOrApiError) },
            |from| {
                pages_fetched += 1;
                let red = redaction_ev.clone();
                let rem = removed_react.clone();
                let bob = other_sender_react.clone();
                let act = active_react.clone();
                let tgt = target_msg.clone();
                async move {
                    match from.as_deref() {
                        None => Ok(RawEventPage {
                            events: vec![red, bob],
                            next_token: Some("p1".to_string()),
                        }),
                        Some("p1") => Ok(RawEventPage {
                            events: vec![act, rem, tgt],
                            next_token: Some("p2_should_not_fetch".to_string()),
                        }),
                        _ => panic!("fallback scan must stop once target event is seen"),
                    }
                }
            },
        )
        .await;
        assert_eq!(pages_fetched, 2);
        assert_eq!(
            found,
            vec!["$react_active:example.org".parse::<OwnedEventId>().unwrap()]
        );

        // 3. TransportError on /relations (offline) skips /messages fallback cleanly.
        let mut fallback_called_when_offline = false;
        let offline_res = resolve_existing_user_reaction_ids(
            target,
            "👍",
            my_uid,
            &[],
            |_| async { Err(RelationsFetchError::TransportError) },
            |_| {
                fallback_called_when_offline = true;
                async { Ok(RawEventPage { events: vec![], next_token: None }) }
            },
        )
        .await;
        assert!(offline_res.is_empty());
        assert!(!fallback_called_when_offline);
    }

    #[tokio::test]
    async fn bug_a2_10_offline_reaction_toggle_aborts_pending_echo() {
        use matrix_sdk::authentication::matrix::MatrixSession;
        use matrix_sdk::ruma::{OwnedDeviceId, OwnedRoomId, OwnedUserId};
        use matrix_sdk::{Client, RoomInfo, RoomState, SessionMeta, SessionTokens, StateChanges};

        let dir = std::env::temp_dir().join(format!(
            "brisk_tl_react_toggle_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();

        let user_id: OwnedUserId = "@bug_a2_10_toggle:example.org".parse().unwrap();
        let device_id: OwnedDeviceId = "BUG_A2_10_TDEV".into();
        let room_id: OwnedRoomId = "!bug_a2_10_troom:example.org".parse().unwrap();
        let make_session = || MatrixSession {
            meta: SessionMeta {
                user_id: user_id.clone(),
                device_id: device_id.clone(),
            },
            tokens: SessionTokens {
                access_token: "tok_bug_a2_10_t".to_string(),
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

        // First tap offline queues the reaction.
        send_reaction_in_room(&client, &room, "$msg_1:example.org", "🎉")
            .await
            .expect("first offline reaction queues");
        let (echoes_after_add, _) = room.send_queue().subscribe().await.unwrap();
        assert_eq!(echoes_after_add.len(), 1);

        // Second tap offline aborts the still-queued reaction cleanly.
        send_reaction_in_room(&client, &room, "$msg_1:example.org", "🎉")
            .await
            .expect("second offline reaction aborts pending echo");
        let (echoes_after_toggle, _) = room.send_queue().subscribe().await.unwrap();

        let _ = std::fs::remove_dir_all(&dir);
        assert!(
            echoes_after_toggle.is_empty(),
            "toggling an unsent queued reaction must abort it cleanly instead of queuing a duplicate"
        );
    }

    #[test]
    fn bug_a2_07_build_attachment_config_attaches_trimmed_inline_caption() {
        let with_caption = build_attachment_config(Some("  Sunset at the pier  "));
        assert_eq!(
            with_caption.caption.as_ref().map(|c| c.body.as_str()),
            Some("Sunset at the pier")
        );

        let empty = build_attachment_config(Some("   \n\t  "));
        assert!(empty.caption.is_none());

        let none = build_attachment_config(None);
        assert!(none.caption.is_none());
    }

    #[tokio::test]
    async fn bug_a2_07_send_attachment_queues_inline_caption_and_cancels_cleanly() {
        use matrix_sdk::authentication::matrix::MatrixSession;
        use matrix_sdk::authentication::SessionTokens;
        use matrix_sdk::ruma::events::AnyMessageLikeEventContent;
        use matrix_sdk::ruma::{OwnedDeviceId, OwnedRoomId, OwnedUserId};
        use matrix_sdk::send_queue::LocalEchoContent;
        use matrix_sdk::{Client, RoomInfo, RoomState, SessionMeta, StateChanges};

        let dir = std::env::temp_dir().join(format!(
            "brisk_bug_a2_07_attach_{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let user_id: OwnedUserId = "@alice:example.org".try_into().unwrap();
        let device_id: OwnedDeviceId = "DEV_A2_07".into();
        let room_id: OwnedRoomId = "!media_a2_07:example.org".try_into().unwrap();
        let make_session = || MatrixSession {
            meta: SessionMeta {
                user_id: user_id.clone(),
                device_id: device_id.clone(),
            },
            tokens: SessionTokens {
                access_token: "tok_bug_a2_07".to_string(),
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

        let config = build_attachment_config(Some("Sunset at the pier"));
        let handle = room
            .send_queue()
            .send_attachment(
                "photo.jpg".to_string(),
                mime::IMAGE_JPEG,
                vec![0xFF, 0xD8, 0xFF, 0xD9],
                config,
            )
            .await
            .expect("attachment queued offline");
        let txn_id = handle.transaction_id().to_string();
        assert!(!txn_id.is_empty());

        let (echoes, _) = room.send_queue().subscribe().await.unwrap();
        assert_eq!(echoes.len(), 1);
        assert_eq!(echoes[0].transaction_id.as_str(), txn_id);
        match &echoes[0].content {
            LocalEchoContent::Event {
                serialized_event,
                send_handle,
                ..
            } => {
                let ev = serialized_event.deserialize().expect("valid serialized event");
                match ev {
                    AnyMessageLikeEventContent::RoomMessage(msg) => match msg.msgtype {
                        MessageType::Image(img) => {
                            assert_eq!(img.body, "Sunset at the pier");
                            assert_eq!(img.filename(), "photo.jpg");
                        }
                        other => panic!("expected m.image, got {other:?}"),
                    },
                    other => panic!("expected RoomMessage, got {other:?}"),
                }
                let aborted = send_handle.abort().await.expect("abort queued upload");
                assert!(aborted);
            }
            other => panic!("expected LocalEchoContent::Event, got {other:?}"),
        }

        let (echoes_after_cancel, _) = room.send_queue().subscribe().await.unwrap();
        let _ = std::fs::remove_dir_all(&dir);
        assert!(echoes_after_cancel.is_empty());
    }

    #[test]
    fn reaction_count_dto_captures_unique_sorted_senders_classic() {
        let mut by_key: HashMap<String, HashSet<String>> = HashMap::new();
        let mut thumbs = HashSet::new();
        thumbs.insert("@zoe:example.org".to_string());
        thumbs.insert("@alice:example.org".to_string());
        thumbs.insert("@alice:example.org".to_string()); // duplicate ignored by set
        by_key.insert("👍".to_string(), thumbs);

        let mut heart = HashSet::new();
        heart.insert("@bob:example.org".to_string());
        by_key.insert("❤️".to_string(), heart);

        let agg = aggregate_reaction_counts(by_key, "@alice:example.org");
        assert_eq!(agg.len(), 2);
        assert_eq!(agg[0].key, "👍");
        assert_eq!(agg[0].count, 2);
        assert!(agg[0].reacted_by_me);
        assert_eq!(
            agg[0].senders,
            vec!["@alice:example.org".to_string(), "@zoe:example.org".to_string()]
        );
        assert_eq!(agg[1].key, "❤️");
        assert_eq!(agg[1].count, 1);
        assert!(!agg[1].reacted_by_me);
        assert_eq!(agg[1].senders, vec!["@bob:example.org".to_string()]);
    }

    #[test]
    fn map_raw_event_to_chat_message_maps_text_reply_profiles_and_filters_redacted() {
        let mut profiles = HashMap::new();
        profiles.insert(
            "@alice:example.org".to_string(),
            MemberProfileInfo {
                user_id: "@alice:example.org".to_string(),
                display_name: "Alice Wonderland".to_string(),
                avatar_url: None,
            },
        );

        let text_raw = r#"{
            "type": "m.room.message",
            "event_id": "$ev_parent:example.org",
            "room_id": "!room:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 1700000001234,
            "content": {
                "msgtype": "m.text",
                "body": "Original parent message",
                "m.relates_to": {
                    "m.in_reply_to": { "event_id": "$ev_root:example.org" }
                }
            }
        }"#;
        let dto = map_raw_event_to_chat_message(
            text_raw,
            "!room:example.org",
            "@bob:example.org",
            &profiles,
        )
        .expect("expected text message dto");
        assert_eq!(dto.id, "$ev_parent:example.org");
        assert_eq!(dto.room_id, "!room:example.org");
        assert_eq!(dto.sender_id, "@alice:example.org");
        assert_eq!(dto.sender_name, "Alice Wonderland");
        assert_eq!(dto.body, "Original parent message");
        assert_eq!(dto.timestamp_ms, 1700000001234);
        assert!(!dto.is_own);
        assert_eq!(dto.reply_to_event_id.as_deref(), Some("$ev_root:example.org"));

        // Redacted message -> None
        let redacted_raw = r#"{
            "type": "m.room.message",
            "event_id": "$ev_redacted:example.org",
            "room_id": "!room:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 1700000002000,
            "content": {},
            "unsigned": {
                "redacted_because": {
                    "type": "m.room.redaction",
                    "event_id": "$red:example.org",
                    "sender": "@alice:example.org",
                    "origin_server_ts": 1700000002500,
                    "content": {},
                    "redacts": "$ev_redacted:example.org"
                }
            }
        }"#;
        assert!(
            map_raw_event_to_chat_message(
                redacted_raw,
                "!room:example.org",
                "@bob:example.org",
                &profiles,
            )
            .is_none()
        );

        // Replacement/edit event itself -> None
        let edit_raw = r#"{
            "type": "m.room.message",
            "event_id": "$ev_edit:example.org",
            "room_id": "!room:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 1700000003000,
            "content": {
                "msgtype": "m.text",
                "body": "* edited",
                "m.new_content": { "msgtype": "m.text", "body": "edited" },
                "m.relates_to": {
                    "rel_type": "m.replace",
                    "event_id": "$ev_parent:example.org"
                }
            }
        }"#;
        assert!(
            map_raw_event_to_chat_message(
                edit_raw,
                "!room:example.org",
                "@bob:example.org",
                &profiles,
            )
            .is_none()
        );

        // Reaction event -> None
        let reaction_raw = r#"{
            "type": "m.reaction",
            "event_id": "$ev_react:example.org",
            "room_id": "!room:example.org",
            "sender": "@bob:example.org",
            "origin_server_ts": 1700000004000,
            "content": {
                "m.relates_to": {
                    "rel_type": "m.annotation",
                    "event_id": "$ev_parent:example.org",
                    "key": "👍"
                }
            }
        }"#;
        assert!(
            map_raw_event_to_chat_message(
                reaction_raw,
                "!room:example.org",
                "@bob:example.org",
                &profiles,
            )
            .is_none()
        );
    }

    #[test]
    fn extract_mentioned_user_ids_handles_handles_mxids_code_emails_and_dedup() {
        let members = vec![
            "@alice:example.org".to_string(),
            "@bob:matrix.org".to_string(),
            "@sara_dev:example.org".to_string(),
        ];

        // Full MXID, bare localpart, trailing punctuation, Persian context, duplicate mention
        let body = "سلام @sara_dev، please ask @alice:example.org and (@bob) — also @alice again!";
        let found = extract_mentioned_user_ids(body, &members);
        assert_eq!(
            found,
            vec![
                "@sara_dev:example.org".to_string(),
                "@alice:example.org".to_string(),
                "@bob:matrix.org".to_string(),
            ]
        );

        // Ignore inline code, fenced code blocks, emails, and non-members
        let ignored_body = "Email alice@example.org or foo.bob@matrix.org, inline `@alice`, unknown @ghost,\n```\n@bob and @sara_dev\n```\nDone.";
        assert!(extract_mentioned_user_ids(ignored_body, &members).is_empty());

        // Sentence-ending period after full MXID is stripped cleanly
        let sentence = "Ping @alice:example.org.";
        assert_eq!(
            extract_mentioned_user_ids(sentence, &members),
            vec!["@alice:example.org".to_string()]
        );
    }

    #[test]
    fn matrix_mentions_payload_emitted_for_send_and_edit() {
        let members = vec![
            "@alice:example.org".to_string(),
            "@bob:example.org".to_string(),
        ];

        let content = build_text_message_content(
            "Hey @alice and @bob:example.org".to_string(),
            &members,
        );
        let json = serde_json::to_value(&content).unwrap();
        let user_ids = json["m.mentions"]["user_ids"]
            .as_array()
            .expect("expected m.mentions.user_ids array");
        let strs: Vec<&str> = user_ids.iter().filter_map(|v| v.as_str()).collect();
        assert_eq!(strs, vec!["@alice:example.org", "@bob:example.org"]);

        // No mentions -> m.mentions omitted
        let plain = build_text_message_content("No mentions here".to_string(), &members);
        let plain_json = serde_json::to_value(&plain).unwrap();
        assert!(plain_json.get("m.mentions").is_none());

        // Edit message emits m.mentions on replacement payload
        let target: OwnedEventId = "$orig:example.org".parse().unwrap();
        let edit_content = build_edit_message_content(
            target,
            "Updated to ping @bob".to_string(),
            &members,
        );
        let edit_json = serde_json::to_value(&edit_content).unwrap();
        let outer_ids: Vec<&str> = edit_json["m.mentions"]["user_ids"]
            .as_array()
            .expect("expected outer m.mentions.user_ids")
            .iter()
            .filter_map(|v| v.as_str())
            .collect();
        let inner_ids: Vec<&str> = edit_json["m.new_content"]["m.mentions"]["user_ids"]
            .as_array()
            .expect("expected m.new_content.m.mentions.user_ids")
            .iter()
            .filter_map(|v| v.as_str())
            .collect();
        assert_eq!(outer_ids, vec!["@bob:example.org"]);
        assert_eq!(inner_ids, vec!["@bob:example.org"]);
    }

    #[test]
    fn stage_c_voice_and_blurhash_attachment_metadata_build_and_extract() {
        // 1. Voice attachment populates AttachmentInfo::Voice + MSC3245/MSC1767 extra_content.
        let (voice_mime, voice_cfg) = build_attachment_config_with_meta(
            "application/octet-stream",
            12_345,
            None,
            None,
            None,
            None,
            Some(4_250),
            true,
            Some(&[120, 512, 1024, 2048]),
        );
        assert_eq!(voice_mime.type_(), mime::AUDIO);
        assert!(matches!(voice_cfg.info, Some(AttachmentInfo::Voice(_))));
        let extra = voice_cfg.extra_content.expect("expected voice extra_content");
        assert!(extra.contains_key("org.matrix.msc3245.voice"));
        assert_eq!(extra["org.matrix.msc1767.audio"]["duration"], 4_250);
        assert_eq!(
            extra["org.matrix.msc1767.audio"]["waveform"],
            serde_json::json!([120, 512, 1024, 1024])
        );

        // 2. Image attachment populates width, height, and BlurHash.
        let (img_mime, img_cfg) = build_attachment_config_with_meta(
            "image/jpeg",
            98_765,
            Some("Sunset"),
            Some(1920),
            Some(1080),
            Some("LEHV6nWB2yk8pyo0adR*.7kCMdnj"),
            None,
            false,
            None,
        );
        assert_eq!(img_mime.type_(), mime::IMAGE);
        match img_cfg.info {
            Some(AttachmentInfo::Image(info)) => {
                assert_eq!(info.width, Some(UInt::from(1920u32)));
                assert_eq!(info.height, Some(UInt::from(1080u32)));
                assert_eq!(
                    info.blurhash.as_deref(),
                    Some("LEHV6nWB2yk8pyo0adR*.7kCMdnj")
                );
            }
            other => panic!("expected AttachmentInfo::Image, got {other:?}"),
        }

        // 3. Raw voice & image events extract cleanly through map_raw_event_to_chat_message.
        let raw_voice = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$voice1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 5000,
            "content": {
                "msgtype": "m.audio",
                "body": "voice.ogg",
                "url": "mxc://example.org/voice1",
                "info": { "duration": 3800, "mimetype": "audio/ogg" },
                "org.matrix.msc3245.voice": {},
                "org.matrix.msc1767.audio": { "duration": 3800, "waveform": [100, 400, 900] }
            }
        })
        .to_string();
        let mapped_voice = map_raw_event_to_chat_message(
            &raw_voice,
            "!r:example.org",
            "@me:example.org",
            &HashMap::new(),
        )
        .expect("voice event mapped");
        assert_eq!(mapped_voice.is_voice_message, Some(true));
        assert_eq!(mapped_voice.media_duration_ms, Some(3800));
        assert_eq!(mapped_voice.voice_waveform, Some(vec![100, 400, 900]));

        let raw_image = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$img1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 5001,
            "content": {
                "msgtype": "m.image",
                "body": "photo.jpg",
                "url": "mxc://example.org/img1",
                "info": { "w": 1280, "h": 720, "xyz.amorgan.blurhash": "L6PZfSi_.AyE_3t7t7R**0o#DgR4" }
            }
        })
        .to_string();
        let mapped_img = map_raw_event_to_chat_message(
            &raw_image,
            "!r:example.org",
            "@me:example.org",
            &HashMap::new(),
        )
        .expect("image event mapped");
        assert_eq!(mapped_img.media_width, Some(1280));
        assert_eq!(mapped_img.media_height, Some(720));
        assert_eq!(
            mapped_img.media_blurhash.as_deref(),
            Some("L6PZfSi_.AyE_3t7t7R**0o#DgR4")
        );
    }

    #[test]
    fn stage_c_formatted_body_build_with_mentions_reply_and_extract() {
        let members = vec!["@sara:example.org".to_string()];
        let reply_id: OwnedEventId = "$parent1:example.org".parse().unwrap();
        let content = build_formatted_message_content(
            "Hello **@sara**!".to_string(),
            "Hello <strong>@sara</strong>!".to_string(),
            &members,
            Some(reply_id),
        );
        let json = serde_json::to_value(&content).unwrap();
        assert_eq!(json["format"], "org.matrix.custom.html");
        assert_eq!(json["formatted_body"], "Hello <strong>@sara</strong>!");
        assert_eq!(json["m.mentions"]["user_ids"], serde_json::json!(["@sara:example.org"]));
        assert_eq!(
            json["m.relates_to"]["m.in_reply_to"]["event_id"],
            "$parent1:example.org"
        );

        let raw_ev = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$fmt1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 7000,
            "content": json,
        })
        .to_string();
        let dto = map_raw_event_to_chat_message(
            &raw_ev,
            "!r:example.org",
            "@me:example.org",
            &HashMap::new(),
        )
        .expect("formatted event mapped");
        assert_eq!(
            dto.formatted_body.as_deref(),
            Some("Hello <strong>@sara</strong>!")
        );
        assert_eq!(dto.reply_to_event_id.as_deref(), Some("$parent1:example.org"));
    }

    #[test]
    fn stage_c_msc3381_poll_builders_and_aggregation() {
        // Validation rejects empty question or < 2 options.
        assert!(build_poll_start_content("", &["A".into(), "B".into()], true).is_err());
        assert!(build_poll_start_content("Q?", &["Only one".into()], true).is_err());

        let start = build_poll_start_content(
            "Lunch?",
            &["Pizza".into(), "Sushi".into(), "Tacos".into()],
            true,
        )
        .unwrap();
        let start_json = serde_json::to_value(&start).unwrap();
        assert_eq!(
            start_json["org.matrix.msc3381.poll.start"]["question"]["org.matrix.msc1767.text"],
            "Lunch?"
        );
        assert_eq!(
            start_json["org.matrix.msc3381.poll.start"]["kind"],
            "org.matrix.msc3381.poll.disclosed"
        );

        let resp1 = build_poll_response_content("$poll1:example.org", vec!["opt_1".into()]).unwrap();
        let resp2 = build_poll_response_content("$poll1:example.org", vec!["opt_2".into()]).unwrap();
        let end = build_poll_end_content("$poll1:example.org", "Sushi won!").unwrap();

        let ev_start = serde_json::json!({
            "type": "org.matrix.msc3381.poll.start",
            "event_id": "$poll1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 1000,
            "content": start_json,
        })
        .to_string();
        // Bob votes opt_1 at t=1100, then changes vote to opt_2 at t=1200.
        let ev_bob_1 = serde_json::json!({
            "type": "org.matrix.msc3381.poll.response",
            "event_id": "$v1:example.org",
            "sender": "@bob:example.org",
            "origin_server_ts": 1100,
            "content": serde_json::to_value(&resp1).unwrap(),
        })
        .to_string();
        let ev_bob_2 = serde_json::json!({
            "type": "org.matrix.msc3381.poll.response",
            "event_id": "$v2:example.org",
            "sender": "@bob:example.org",
            "origin_server_ts": 1200,
            "content": serde_json::to_value(&resp2).unwrap(),
        })
        .to_string();
        // Me votes opt_1 at t=1250.
        let ev_me = serde_json::json!({
            "type": "org.matrix.msc3381.poll.response",
            "event_id": "$v3:example.org",
            "sender": "@me:example.org",
            "origin_server_ts": 1250,
            "content": serde_json::to_value(&resp1).unwrap(),
        })
        .to_string();
        // Poll ends at t=1300; late vote at t=1400 must be ignored!
        let ev_end = serde_json::json!({
            "type": "org.matrix.msc3381.poll.end",
            "event_id": "$end1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 1300,
            "content": serde_json::to_value(&end).unwrap(),
        })
        .to_string();
        let ev_late = serde_json::json!({
            "type": "org.matrix.msc3381.poll.response",
            "event_id": "$v4:example.org",
            "sender": "@late:example.org",
            "origin_server_ts": 1400,
            "content": serde_json::to_value(&resp1).unwrap(),
        })
        .to_string();

        let correlated = correlate_poll_timeline_events(
            &[&ev_start, &ev_bob_1, &ev_bob_2, &ev_me, &ev_end, &ev_late],
            "@me:example.org",
        );
        assert_eq!(correlated.len(), 1);
        let state: serde_json::Value = serde_json::from_str(&correlated[0].poll_json).unwrap();
        assert_eq!(state["question"], "Lunch?");
        assert_eq!(state["kind"], "disclosed");
        assert_eq!(state["ended"], true);
        assert_eq!(state["total_votes"], 2);
        assert_eq!(state["my_votes"], serde_json::json!(["opt_1"]));
        assert_eq!(state["options"][0]["votes"], 1);
        assert_eq!(state["options"][1]["votes"], 1);
        assert_eq!(state["options"][2]["votes"], 0);
    }

    #[test]
    fn stage_d_16_classic_room_lifecycle_notices_map_all_five_kinds() {
        let mut profiles = HashMap::new();
        profiles.insert(
            "@bob:example.org".to_string(),
            MemberProfileInfo {
                user_id: "@bob:example.org".to_string(),
                display_name: "Bob Builder".to_string(),
                avatar_url: None,
            },
        );

        let parse_state = |json: serde_json::Value| -> AnySyncStateEvent {
            serde_json::from_value(json).expect("valid AnySyncStateEvent")
        };

        // 1. member_joined
        let join_ev = parse_state(serde_json::json!({
            "type": "m.room.member",
            "event_id": "$join1:example.org",
            "sender": "@alice:example.org",
            "state_key": "@alice:example.org",
            "origin_server_ts": 1000,
            "content": { "membership": "join", "displayname": "Alice" }
        }));
        let join_dto = map_classic_lifecycle_state_event(
            &join_ev,
            "!room:example.org",
            "@me:example.org",
            &profiles,
        )
        .expect("member_joined must map");
        assert_eq!(join_dto.system_event_kind.as_deref(), Some("member_joined"));
        assert_eq!(join_dto.body, "Alice");
        assert!(join_dto.is_notice);

        // Profile-only update (join -> join) must NOT emit member_joined.
        let profile_update_ev = parse_state(serde_json::json!({
            "type": "m.room.member",
            "event_id": "$prof1:example.org",
            "sender": "@alice:example.org",
            "state_key": "@alice:example.org",
            "origin_server_ts": 1050,
            "content": { "membership": "join", "displayname": "Alice 2" },
            "unsigned": { "prev_content": { "membership": "join", "displayname": "Alice" } }
        }));
        assert!(
            map_classic_lifecycle_state_event(
                &profile_update_ev,
                "!room:example.org",
                "@me:example.org",
                &profiles,
            )
            .is_none()
        );

        // 2. member_left (resolves profile name when event omits displayname)
        let leave_ev = parse_state(serde_json::json!({
            "type": "m.room.member",
            "event_id": "$leave1:example.org",
            "sender": "@bob:example.org",
            "state_key": "@bob:example.org",
            "origin_server_ts": 1100,
            "content": { "membership": "leave" },
            "unsigned": { "prev_content": { "membership": "join" } }
        }));
        let leave_dto = map_classic_lifecycle_state_event(
            &leave_ev,
            "!room:example.org",
            "@me:example.org",
            &profiles,
        )
        .expect("member_left must map");
        assert_eq!(leave_dto.system_event_kind.as_deref(), Some("member_left"));
        assert_eq!(leave_dto.body, "Bob Builder");
        assert!(leave_dto.is_notice);

        // Invite rejection (invite -> leave) must NOT emit member_left.
        let reject_ev = parse_state(serde_json::json!({
            "type": "m.room.member",
            "event_id": "$rej1:example.org",
            "sender": "@carol:example.org",
            "state_key": "@carol:example.org",
            "origin_server_ts": 1150,
            "content": { "membership": "leave" },
            "unsigned": { "prev_content": { "membership": "invite" } }
        }));
        assert!(
            map_classic_lifecycle_state_event(
                &reject_ev,
                "!room:example.org",
                "@me:example.org",
                &profiles,
            )
            .is_none()
        );

        // 3. room_renamed
        let rename_ev = parse_state(serde_json::json!({
            "type": "m.room.name",
            "event_id": "$name1:example.org",
            "sender": "@alice:example.org",
            "state_key": "",
            "origin_server_ts": 1200,
            "content": { "name": "  Design Crew  " }
        }));
        let rename_dto = map_classic_lifecycle_state_event(
            &rename_ev,
            "!room:example.org",
            "@me:example.org",
            &profiles,
        )
        .expect("room_renamed must map");
        assert_eq!(rename_dto.system_event_kind.as_deref(), Some("room_renamed"));
        assert_eq!(rename_dto.body, "Design Crew");

        // 4. room_avatar_changed
        let avatar_ev = parse_state(serde_json::json!({
            "type": "m.room.avatar",
            "event_id": "$av1:example.org",
            "sender": "@alice:example.org",
            "state_key": "",
            "origin_server_ts": 1300,
            "content": { "url": "mxc://example.org/newavatar" }
        }));
        let avatar_dto = map_classic_lifecycle_state_event(
            &avatar_ev,
            "!room:example.org",
            "@me:example.org",
            &profiles,
        )
        .expect("room_avatar_changed must map");
        assert_eq!(
            avatar_dto.system_event_kind.as_deref(),
            Some("room_avatar_changed")
        );
        assert_eq!(avatar_dto.body, "");

        // 5. room_encryption_enabled
        let enc_ev = parse_state(serde_json::json!({
            "type": "m.room.encryption",
            "event_id": "$enc1:example.org",
            "sender": "@alice:example.org",
            "state_key": "",
            "origin_server_ts": 1400,
            "content": { "algorithm": "m.megolm.v1.aes-sha2" }
        }));
        let enc_dto = map_classic_lifecycle_state_event(
            &enc_ev,
            "!room:example.org",
            "@me:example.org",
            &profiles,
        )
        .expect("room_encryption_enabled must map");
        assert_eq!(
            enc_dto.system_event_kind.as_deref(),
            Some("room_encryption_enabled")
        );
        assert_eq!(enc_dto.body, "");
    }

    #[test]
    fn stage_d_location_geo_uri_validation_build_and_parse() {
        // Valid coordinates format and parse cleanly, including optional RFC 5870 parameters.
        let uri = format_location_geo_uri(35.6892, 51.389).unwrap();
        assert_eq!(uri, "geo:35.6892,51.389");
        assert_eq!(parse_location_geo_uri(&uri), Some((35.6892, 51.389)));
        assert_eq!(
            parse_location_geo_uri("geo:-33.8688,151.2093;u=12"),
            Some((-33.8688, 151.2093))
        );

        // Out-of-range / NaN / malformed coordinates must be rejected.
        assert!(format_location_geo_uri(91.0, 0.0).is_err());
        assert!(format_location_geo_uri(-90.1, 0.0).is_err());
        assert!(format_location_geo_uri(0.0, 181.0).is_err());
        assert!(format_location_geo_uri(f64::NAN, 10.0).is_err());
        assert!(parse_location_geo_uri("https://maps.example.com").is_none());
        assert!(parse_location_geo_uri("geo:95.0,10.0").is_none());
        assert!(parse_location_geo_uri("geo:10.0,200.0").is_none());

        // Build m.location event and verify extraction through map_raw_event_to_chat_message.
        let content = build_location_message_content(48.8566, 2.3522, "Eiffel Tower").unwrap();
        let raw = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$loc1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 5000,
            "content": serde_json::to_value(&content).unwrap(),
        })
        .to_string();
        let dto = map_raw_event_to_chat_message(
            &raw,
            "!room:example.org",
            "@me:example.org",
            &HashMap::new(),
        )
        .expect("m.location must map");
        assert_eq!(dto.body, "Eiffel Tower");
        assert_eq!(dto.location_geo_uri.as_deref(), Some("geo:48.8566,2.3522"));
    }

    #[test]
    fn stage_d_silent_send_and_contact_card_payloads_roundtrip() {
        // Silent text message includes im.brisk.silent: true, m.mentions, and optional reply.
        let reply_id: OwnedEventId = "$parent9:example.org".parse().unwrap();
        let silent_map = build_silent_text_message_json(
            "Hey @bob:example.org quiet ping",
            &["@bob:example.org".to_string()],
            Some(&reply_id),
        )
        .unwrap();
        assert_eq!(
            silent_map.get("im.brisk.silent"),
            Some(&serde_json::Value::Bool(true))
        );
        assert!(silent_map.get("m.mentions").is_some());
        let silent_raw = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$sil1:example.org",
            "sender": "@me:example.org",
            "origin_server_ts": 6000,
            "content": serde_json::Value::Object(silent_map),
        })
        .to_string();
        let silent_dto = map_raw_event_to_chat_message(
            &silent_raw,
            "!room:example.org",
            "@me:example.org",
            &HashMap::new(),
        )
        .expect("silent text message must map");
        assert_eq!(silent_dto.is_silent, Some(true));
        assert_eq!(
            silent_dto.reply_to_event_id.as_deref(),
            Some("$parent9:example.org")
        );

        // Contact card emits graceful plain fallback + im.brisk.contact structured object.
        let contact_map = build_contact_card_json("@sara:example.org", "Sara Ahmadi").unwrap();
        assert_eq!(
            contact_map.get("body").and_then(|v| v.as_str()),
            Some("Contact: Sara Ahmadi (@sara:example.org)")
        );
        let contact_raw = serde_json::json!({
            "type": "m.room.message",
            "event_id": "$card1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 6100,
            "content": serde_json::Value::Object(contact_map),
        })
        .to_string();
        let contact_dto = map_raw_event_to_chat_message(
            &contact_raw,
            "!room:example.org",
            "@me:example.org",
            &HashMap::new(),
        )
        .expect("contact card must map");
        assert_eq!(contact_dto.body, "Contact: Sara Ahmadi (@sara:example.org)");
        let parsed_card: serde_json::Value =
            serde_json::from_str(contact_dto.contact_card_json.as_deref().unwrap()).unwrap();
        assert_eq!(parsed_card["user_id"], "@sara:example.org");
        assert_eq!(parsed_card["display_name"], "Sara Ahmadi");

        // Invalid MXID rejected.
        assert!(build_contact_card_json("not-a-mxid", "Nobody").is_err());
    }

    #[test]
    fn stage_d_sticker_event_json_enforces_encryption_and_roundtrips() {
        let plain_url: matrix_sdk::ruma::OwnedMxcUri = "mxc://example.org/sticker1".into();
        // Plain sticker in unencrypted room succeeds.
        let plain_map = build_sticker_event_json(
            "Happy cat",
            "image/webp",
            12345,
            Some(512),
            Some(512),
            MediaSource::Plain(plain_url.clone()),
            false,
        )
        .unwrap();
        assert_eq!(
            plain_map.get("url").and_then(|v| v.as_str()),
            Some("mxc://example.org/sticker1")
        );
        assert_eq!(plain_map["info"]["w"], 512);

        // Plain sticker in encrypted room MUST fail closed.
        assert!(
            build_sticker_event_json(
                "Happy cat",
                "image/webp",
                12345,
                Some(512),
                Some(512),
                MediaSource::Plain(plain_url),
                true,
            )
            .is_err()
        );

        // Roundtrip m.sticker through map_raw_event_to_chat_message.
        let raw_sticker = serde_json::json!({
            "type": "m.sticker",
            "event_id": "$stk1:example.org",
            "sender": "@alice:example.org",
            "origin_server_ts": 7000,
            "content": serde_json::Value::Object(plain_map),
        })
        .to_string();
        let dto = map_raw_event_to_chat_message(
            &raw_sticker,
            "!room:example.org",
            "@me:example.org",
            &HashMap::new(),
        )
        .expect("m.sticker must map");
        assert_eq!(dto.media_kind.as_deref(), Some("sticker"));
        assert_eq!(dto.body, "Happy cat");
        assert_eq!(dto.media_width, Some(512));
        assert_eq!(dto.media_height, Some(512));
    }
}
