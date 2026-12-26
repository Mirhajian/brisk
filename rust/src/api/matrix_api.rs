use std::collections::{HashMap, HashSet};
use std::time::Duration;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::attachment::AttachmentConfig;
use matrix_sdk::authentication::SessionTokens;
use matrix_sdk::authentication::matrix::MatrixSession;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::encryption::recovery::RecoveryError;
use matrix_sdk::encryption::secret_storage::{ImportError, SecretStorageError};
use matrix_sdk::media::{MediaFormat, MediaRequestParameters};
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::api::client::account::register::v3::Request as RegistrationRequest;
use matrix_sdk::ruma::api::error::ErrorKind;
use matrix_sdk::ruma::api::client::receipt::create_receipt::v3::ReceiptType;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::api::client::uiaa;
use matrix_sdk::ruma::events::AnySyncMessageLikeEvent;
use matrix_sdk::ruma::events::InitialStateEvent;
use matrix_sdk::ruma::events::presence::PresenceEvent;
use matrix_sdk::ruma::events::reaction::ReactionEventContent;
use matrix_sdk::ruma::events::receipt::ReceiptThread;
use matrix_sdk::ruma::events::relation::Annotation;
use matrix_sdk::ruma::events::room::MediaSource;
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::{
    MessageType, Relation, RoomMessageEventContent,
};
use matrix_sdk::ruma::events::typing::SyncTypingEvent;
use matrix_sdk::ruma::presence::PresenceState;
use matrix_sdk::ruma::{
    EventId, OwnedDeviceId, OwnedEventId, OwnedRoomId, OwnedRoomOrAliasId, OwnedServerName,
    OwnedUserId, RoomId, UInt,
};
use matrix_sdk::{Client, Room, RoomMemberships, SessionMeta};

use crate::admin::is_admin_room;
use crate::engine;
use crate::frb_generated::StreamSink;

#[derive(Clone, Debug)]
pub struct SessionDto {
    pub user_id: String,
    pub device_id: String,
    pub homeserver_url: String,
    pub server_name: String,
    pub access_token: String,
    pub refresh_token: Option<String>,
}

#[derive(Clone, Debug)]
pub struct RoomSummaryDto {
    pub id: String,
    pub display_name: String,
    pub last_message: String,
    pub unread_count: u64,
    pub is_direct: bool,
    pub is_encrypted: bool,
    pub is_admin_room: bool,
    pub is_pinned: bool,
    pub is_invite: bool,
    pub member_count: u64,
    pub last_timestamp_ms: Option<i64>,
    pub canonical_alias: Option<String>,
    pub topic: Option<String>,
    pub pinned_event_ids: Vec<String>,
    pub avatar_url: Option<String>,
}

#[derive(Clone, Debug)]
pub struct ReactionCountDto {
    pub key: String,
    pub count: u32,
    pub reacted_by_me: bool,
}

#[derive(Clone, Debug)]
pub struct ChatMessageDto {
    pub id: String,
    pub room_id: String,
    pub sender_id: String,
    pub sender_name: String,
    pub body: String,
    pub timestamp_ms: i64,
    pub is_own: bool,
    pub is_read_by_other: bool,
    pub is_notice: bool,
    pub is_edited: bool,
    pub reply_to_event_id: Option<String>,
    pub media_kind: Option<String>,
    pub media_filename: Option<String>,
    pub media_source_json: Option<String>,
    pub reactions: Vec<ReactionCountDto>,
    pub forwarded_from_sender: Option<String>,
    pub forwarded_from_room: Option<String>,
}

#[derive(Clone, Debug)]
pub struct UserPresenceDto {
    pub user_id: String,
    pub state: String,
    pub last_active_ago_ms: Option<i64>,
    pub status_msg: Option<String>,
    pub currently_active: bool,
}

#[derive(Clone, Debug)]
pub struct UserDirectoryEntryDto {
    pub user_id: String,
    pub display_name: Option<String>,
    pub avatar_url: Option<String>,
}

#[derive(Clone, Debug)]
pub struct UserProfileDto {
    pub user_id: String,
    pub display_name: Option<String>,
    pub avatar_url: Option<String>,
    pub exists: bool,
}

#[derive(Clone, Debug)]
pub struct RoomMemberDto {
    pub user_id: String,
    pub display_name: String,
    pub power_level: i64,
    pub role: String,
    pub avatar_url: Option<String>,
}

#[derive(Clone, Debug)]
pub struct MyProfileDto {
    pub user_id: String,
    pub display_name: Option<String>,
    pub avatar_url: Option<String>,
}

#[derive(Clone, Debug)]
pub struct EncryptionStatusDto {
    pub user_id: String,
    pub device_id: String,
    pub recovery_state: String,
    pub backup_state: String,
    pub is_cross_signing_ready: bool,
    pub backup_exists_on_server: bool,
}

#[derive(Clone, Debug)]
pub struct TurnServerDto {
    pub username: String,
    pub password: String,
    pub uris: Vec<String>,
    pub ttl_seconds: u64,
}

#[derive(Clone, Debug)]
pub struct MatrixRtcDiscoveryDto {
    pub supported: bool,
    pub livekit_service_url: Option<String>,
    pub source: String,
    pub detail: String,
}

fn build_http_client() -> Result<reqwest::Client> {
    let builder = reqwest::Client::builder()
        .http1_only()
        .connect_timeout(Duration::from_secs(15))
        .timeout(Duration::from_secs(60));

    #[cfg(target_os = "android")]
    let builder = {
        let mut roots = rustls::RootCertStore::empty();
        roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
        let tls_config = rustls::ClientConfig::builder_with_provider(
            std::sync::Arc::new(rustls::crypto::aws_lc_rs::default_provider()),
        )
        .with_safe_default_protocol_versions()
        .context("failed to configure TLS protocol versions")?
        .with_root_certificates(roots)
        .with_no_client_auth();
        builder.use_preconfigured_tls(tls_config)
    };

    builder
        .build()
        .context("failed to build HTTP/1.1 client")
}

async fn build_client(
    homeserver_url: &str,
    store_path: &str,
    store_passphrase: &str,
) -> Result<Client> {
    let http = build_http_client()?;
    Client::builder()
        .homeserver_url(homeserver_url)
        .http_client(http)
        .sqlite_store(store_path, Some(store_passphrase))
        .build()
        .await
        .context("failed to construct Matrix client")
}

fn normalize_user_id(raw: &str, server_name: &str) -> Result<OwnedUserId> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("Username cannot be empty"));
    }
    let full = if trimmed.starts_with('@') && trimmed.contains(':') {
        trimmed.to_string()
    } else if trimmed.starts_with('@') {
        format!("{trimmed}:{server_name}")
    } else if trimmed.contains(':') {
        format!("@{trimmed}")
    } else {
        format!("@{trimmed}:{server_name}")
    };
    full.parse().context("Invalid Matrix user ID")
}

pub async fn login_password(
    homeserver_url: String,
    username: String,
    password: String,
    store_path: String,
    store_passphrase: String,
) -> Result<SessionDto> {
    let client = build_client(&homeserver_url, &store_path, &store_passphrase).await?;
    let response = client
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name("Brisk macOS")
        .send()
        .await
        .context("Matrix login failed")?;

    let server_name = response.user_id.server_name().to_string();
    let dto = SessionDto {
        user_id: response.user_id.to_string(),
        device_id: response.device_id.to_string(),
        homeserver_url,
        server_name: server_name.clone(),
        access_token: response.access_token,
        refresh_token: response.refresh_token,
    };

    engine::set_client(client, server_name)?;
    Ok(dto)
}

pub async fn register_account(
    homeserver_url: String,
    username: String,
    password: String,
    registration_token: Option<String>,
    store_path: String,
    store_passphrase: String,
) -> Result<SessionDto> {
    let client = build_client(&homeserver_url, &store_path, &store_passphrase).await?;

    let mut req = RegistrationRequest::new();
    req.username = Some(username.trim().to_string());
    req.password = Some(password);
    req.initial_device_display_name = Some("Brisk macOS".to_string());

    let clean_token = registration_token
        .map(|t| t.trim().to_string())
        .filter(|t| !t.is_empty());

    let response = match client.matrix_auth().register(req.clone()).await {
        Ok(res) => res,
        Err(err) => {
            if let Some(uiaa_info) = err.as_uiaa_response() {
                let session = uiaa_info.session.clone();
                let mut auth_req = req.clone();
                auth_req.auth = if let Some(tok) = clean_token {
                    let mut token_auth = uiaa::RegistrationToken::new(tok);
                    token_auth.session = session;
                    Some(uiaa::AuthData::RegistrationToken(token_auth))
                } else {
                    let mut dummy = uiaa::Dummy::new();
                    dummy.session = session;
                    Some(uiaa::AuthData::Dummy(dummy))
                };
                client
                    .matrix_auth()
                    .register(auth_req)
                    .await
                    .context("Matrix registration failed")?
            } else {
                return Err(err).context("Matrix registration failed");
            }
        }
    };

    let access_token = response.access_token.ok_or_else(|| {
        anyhow!("Account created, but server did not return an access token. Please sign in.")
    })?;
    let device_id = response.device_id.ok_or_else(|| {
        anyhow!("Account created, but server did not return a device ID. Please sign in.")
    })?;

    let server_name = response.user_id.server_name().to_string();
    let dto = SessionDto {
        user_id: response.user_id.to_string(),
        device_id: device_id.to_string(),
        homeserver_url,
        server_name: server_name.clone(),
        access_token,
        refresh_token: response.refresh_token,
    };

    engine::set_client(client, server_name)?;
    Ok(dto)
}

pub fn active_user_id() -> Option<String> {
    engine::active_user_id()
}

pub fn activate_account(user_id: String) -> Result<bool> {
    engine::activate_account(&user_id)
}

pub async fn restore_session(
    session: SessionDto,
    store_path: String,
    store_passphrase: String,
) -> Result<()> {
    if engine::try_reuse_client(&session.user_id, &session.access_token, &session.server_name)? {
        return Ok(());
    }

    let client = build_client(&session.homeserver_url, &store_path, &store_passphrase).await?;
    let user_id: OwnedUserId = session
        .user_id
        .parse()
        .context("invalid stored Matrix user_id")?;
    let device_id: OwnedDeviceId = session.device_id.into();

    let matrix_session = MatrixSession {
        meta: SessionMeta { user_id, device_id },
        tokens: SessionTokens {
            access_token: session.access_token,
            refresh_token: session.refresh_token,
        },
    };
    client
        .restore_session(matrix_session)
        .await
        .context("failed to restore Matrix session")?;

    engine::set_client(client, session.server_name)?;
    Ok(())
}

pub async fn start_sync(sink: StreamSink<String>) -> Result<()> {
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
            let state = match ev.content.presence {
                PresenceState::Online => "online",
                PresenceState::Unavailable => "unavailable",
                PresenceState::Offline => "offline",
                _ => "offline",
            };
            let last_active_ago_ms: Option<i64> = ev.content.last_active_ago.map(|d| d.into());
            let payload = serde_json::json!({
                "user_id": ev.sender.to_string(),
                "state": state,
                "last_active_ago_ms": last_active_ago_ms,
                "status_msg": ev.content.status_msg,
            });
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

    let mut settings = SyncSettings::default().timeout(Duration::from_secs(0));
    match client.sync_once(settings.clone()).await {
        Ok(response) => {
            if !engine::is_active(&active_uid, my_epoch) {
                client.remove_event_handler(call_handle);
                client.remove_event_handler(typing_handle);
                client.remove_event_handler(presence_handle);
                return Ok(());
            }
            settings = SyncSettings::default()
                .timeout(Duration::from_secs(20))
                .token(response.next_batch);
            let _ = sink.add("syncing".to_string());
        }
        Err(e) => {
            if !engine::is_active(&active_uid, my_epoch) {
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

    client.remove_event_handler(call_handle);
    client.remove_event_handler(typing_handle);
    client.remove_event_handler(presence_handle);
    Ok(())
}

pub fn stop_sync() -> Result<()> {
    engine::replace_sync_stopper(None)
}

fn format_preview_from_msgtype(msgtype: &MessageType) -> String {
    match msgtype {
        MessageType::Text(t) => t.body.replace('\n', " ").trim().to_string(),
        MessageType::Notice(n) => n.body.replace('\n', " ").trim().to_string(),
        MessageType::Emote(e) => e.body.replace('\n', " ").trim().to_string(),
        MessageType::Image(i) => {
            if i.body.trim().is_empty() || i.body == i.filename() {
                "📷 Photo".to_string()
            } else {
                format!("📷 {}", i.body.replace('\n', " ").trim())
            }
        }
        MessageType::Video(_) => "🎬 Video".to_string(),
        MessageType::Audio(_) => "🎤 Voice message".to_string(),
        MessageType::File(f) => format!("📎 {}", f.filename()),
        _ => msgtype.body().replace('\n', " ").trim().to_string(),
    }
}

async fn resolve_last_preview(
    room: &Room,
    is_direct: bool,
    is_invite: bool,
    my_user_id: &str,
) -> (String, Option<i64>) {
    if is_invite {
        return (
            if is_direct {
                "Wants to chat with you".to_string()
            } else {
                "Group invitation pending".to_string()
            },
            room.latest_event().timestamp().map(|t| t.0.into()),
        );
    }

    let mut latest_ts: Option<i64> = room.latest_event().timestamp().map(|t| t.0.into());

    // Fetch a tiny backward slice so decrypted E2EE DMs always show their real last message.
    let mut opts = MessagesOptions::backward();
    opts.limit = UInt::from(8u32);
    let mut saw_encrypted = false;
    if let Ok(resp) = room.messages(opts).await {
        for ev in resp.chunk {
            let Ok(deserialized) = ev.raw().deserialize() else {
                continue;
            };
            let sync_ev: matrix_sdk::ruma::events::AnySyncTimelineEvent = deserialized.into();
            let matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(ml) = sync_ev else {
                continue;
            };
            match ml {
                AnySyncMessageLikeEvent::RoomMessage(msg) => {
                    let Some(orig) = msg.as_original() else {
                        continue;
                    };
                    if let Some(Relation::Replacement(_)) = &orig.content.relates_to {
                        continue;
                    }
                    let preview = format_preview_from_msgtype(&orig.content.msgtype);
                    if preview.is_empty() {
                        continue;
                    }
                    let ts: i64 = orig.origin_server_ts.0.into();
                    latest_ts = Some(latest_ts.map_or(ts, |old| old.max(ts)));

                    let formatted = if !is_direct {
                        let sender_id = orig.sender.to_string();
                        if sender_id == my_user_id {
                            format!("You: {preview}")
                        } else {
                            let short = sender_id
                                .split(':')
                                .next()
                                .unwrap_or(&sender_id)
                                .trim_start_matches('@');
                            format!("{short}: {preview}")
                        }
                    } else {
                        preview
                    };
                    return (formatted, latest_ts);
                }
                AnySyncMessageLikeEvent::RoomEncrypted(enc) => {
                    if let Some(orig) = enc.as_original() {
                        let ts: i64 = orig.origin_server_ts.0.into();
                        latest_ts = Some(latest_ts.map_or(ts, |old| old.max(ts)));
                        saw_encrypted = true;
                    }
                }
                _ => {}
            }
        }
    }

    if saw_encrypted {
        return ("🔒 Encrypted message".to_string(), latest_ts);
    }

    (String::new(), latest_ts)
}

async fn summarize_room(
    room: &Room,
    server_name: &str,
    my_user_id: &str,
    is_invite: bool,
) -> RoomSummaryDto {
    let display_name = room
        .display_name()
        .await
        .map(|d| d.to_string())
        .unwrap_or_else(|_| room.room_id().to_string());

    let canonical_alias = room.canonical_alias().map(|a| a.to_string());
    let topic = room.topic();
    let is_direct = room.is_direct().await.unwrap_or(false);
    let is_encrypted = room
        .latest_encryption_state()
        .await
        .map(|s| s.is_encrypted())
        .unwrap_or(false);
    let unread_count = room.unread_notification_counts().notification_count;
    let member_count = room.joined_members_count();

    let mut avatar_url = room.avatar_url().map(|u| u.to_string());
    let member_ids: Vec<String> = if !is_invite && member_count <= 20 {
        match room.members(RoomMemberships::JOIN).await {
            Ok(list) => {
                if is_direct && avatar_url.is_none() {
                    for m in &list {
                        if m.user_id().as_str() != my_user_id {
                            avatar_url = m.avatar_url().map(|u| u.to_string());
                            break;
                        }
                    }
                }
                list.into_iter().map(|m| m.user_id().to_string()).collect()
            }
            Err(_) => Vec::new(),
        }
    } else {
        Vec::new()
    };

    let admin_flag = is_admin_room(
        &display_name,
        canonical_alias.as_deref(),
        server_name,
        &member_ids,
    );

    let (last_message, last_timestamp_ms) =
        resolve_last_preview(room, is_direct, is_invite, my_user_id).await;
    let pinned_event_ids: Vec<String> = room
        .pinned_event_ids()
        .unwrap_or_default()
        .into_iter()
        .map(|e| e.to_string())
        .collect();

    RoomSummaryDto {
        id: room.room_id().to_string(),
        display_name,
        last_message,
        unread_count: if is_invite { 1 } else { unread_count },
        is_direct,
        is_encrypted,
        is_admin_room: admin_flag,
        is_pinned: admin_flag,
        is_invite,
        member_count,
        last_timestamp_ms,
        canonical_alias,
        topic,
        pinned_event_ids,
        avatar_url,
    }
}

pub async fn load_rooms() -> Result<Vec<RoomSummaryDto>> {
    let (client, server_name) = engine::current_client()?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let invited = client.invited_rooms();
    let joined = client.joined_rooms();
    let mut out = Vec::with_capacity(invited.len() + joined.len());
    for room in invited {
        out.push(summarize_room(&room, &server_name, &my_user_id, true).await);
    }
    for room in joined {
        out.push(summarize_room(&room, &server_name, &my_user_id, false).await);
    }
    Ok(out)
}

pub async fn create_dm(user_id: String) -> Result<String> {
    let (client, server_name) = engine::current_client()?;
    let target = normalize_user_id(&user_id, &server_name)?;
    if let Some(existing) = client.get_dm_room(&target) {
        return Ok(existing.room_id().to_string());
    }
    let room = client
        .create_dm(&target)
        .await
        .context("failed to create DM")?;
    Ok(room.room_id().to_string())
}

pub async fn create_group(
    name: String,
    topic: Option<String>,
    encrypted: bool,
    invite_users: Vec<String>,
) -> Result<String> {
    let (client, server_name) = engine::current_client()?;
    let trimmed_name = name.trim();
    if trimmed_name.is_empty() {
        return Err(anyhow!("Group name cannot be empty"));
    }

    let mut req = CreateRoomRequest::new();
    req.name = Some(trimmed_name.to_string());
    req.topic = topic.map(|t| t.trim().to_string()).filter(|t| !t.is_empty());
    req.preset = Some(RoomPreset::PrivateChat);

    let mut invites = Vec::new();
    for raw in invite_users {
        if !raw.trim().is_empty() {
            invites.push(normalize_user_id(&raw, &server_name)?);
        }
    }
    req.invite = invites;

    if encrypted {
        req.initial_state = vec![
            InitialStateEvent::with_empty_state_key(
                RoomEncryptionEventContent::with_recommended_defaults(),
            )
            .to_raw_any(),
        ];
    }

    let room = client
        .create_room(req)
        .await
        .context("failed to create group")?;
    Ok(room.room_id().to_string())
}

pub async fn join_room(room_id_or_alias: String) -> Result<String> {
    let (client, server_name) = engine::current_client()?;
    let raw = room_id_or_alias.trim();
    if raw.is_empty() {
        return Err(anyhow!("Room ID or alias cannot be empty"));
    }
    let parsed: OwnedRoomOrAliasId = raw
        .parse()
        .context("Invalid room ID or alias (expected #name:server or !id:server)")?;
    let mut servers: Vec<OwnedServerName> = Vec::new();
    if let Ok(via) = server_name.parse::<OwnedServerName>() {
        servers.push(via);
    }
    let room = client
        .join_room_by_id_or_alias(&parsed, &servers)
        .await
        .context("failed to join room")?;
    Ok(room.room_id().to_string())
}

pub async fn accept_invite(room_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("invite not found: {room_id}"))?;
    room.join().await.context("failed to accept invite")?;
    Ok(())
}

pub async fn decline_invite(room_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("invite not found: {room_id}"))?;
    room.leave().await.context("failed to decline invite")?;
    Ok(())
}

fn extract_msg_fields(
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

pub async fn load_messages(room_id: String, limit: u32) -> Result<Vec<ChatMessageDto>> {
    let (client, _) = engine::current_client()?;
    let owned_id: OwnedRoomId = room_id.parse().context("invalid room_id")?;
    let room = client
        .get_room(&owned_id)
        .ok_or_else(|| anyhow!("room not found: {owned_id}"))?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    let target_limit = limit.max(1).min(500) as usize;
    const MAX_PAGES: usize = 4;

    let mut msgs: Vec<ChatMessageDto> = Vec::new();
    let mut seen_event_ids: HashSet<String> = HashSet::new();
    let mut reactions_map: HashMap<String, HashMap<String, HashSet<String>>> = HashMap::new();
    let mut edits_map: HashMap<String, (i64, String)> = HashMap::new();
    let mut tried_key_backup = false;

    loop {
        let mut next_from: Option<String> = None;
        let mut saw_encrypted = false;

        for page in 0..MAX_PAGES {
            let mut last_err = None;
            let mut fetched = None;
            for attempt in 0..2 {
                let mut options = MessagesOptions::backward();
                options.limit = UInt::from(target_limit as u32);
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
                let Ok(deserialized) = event.raw().deserialize() else {
                    continue;
                };
                let sync_ev: matrix_sdk::ruma::events::AnySyncTimelineEvent = deserialized.into();
                let matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(ml) = sync_ev else {
                    continue;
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
                                    edits_map
                                        .entry(target)
                                        .and_modify(|(existing_ts, existing_body)| {
                                            if edit_ts >= *existing_ts {
                                                *existing_ts = edit_ts;
                                                *existing_body = new_body.clone();
                                            }
                                        })
                                        .or_insert((edit_ts, new_body));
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

                        let (body, is_notice, media_kind, media_filename, media_source_json) =
                            extract_msg_fields(&orig.content.msgtype);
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
                            body,
                            timestamp_ms: orig.origin_server_ts.0.into(),
                            is_notice,
                            is_edited: false,
                            reply_to_event_id: reply_to,
                            media_kind,
                            media_filename,
                            media_source_json,
                            reactions: Vec::new(),
                            forwarded_from_sender,
                            forwarded_from_room,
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
                seen_event_ids.clear();
                reactions_map.clear();
                edits_map.clear();
                continue;
            }
        }

        break;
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

    for (target_id, (_, new_body)) in edits_map {
        if let Some(&idx) = index_by_id.get(&target_id) {
            msgs[idx].body = new_body;
            msgs[idx].is_edited = true;
        }
    }

    for (target_id, by_key) in reactions_map {
        if let Some(&idx) = index_by_id.get(&target_id) {
            let mut list: Vec<ReactionCountDto> = by_key
                .into_iter()
                .map(|(key, senders)| ReactionCountDto {
                    key,
                    count: senders.len() as u32,
                    reacted_by_me: senders.contains(&my_user_id),
                })
                .collect();
            list.sort_by(|a, b| b.count.cmp(&a.count).then(a.key.cmp(&b.key)));
            msgs[idx].reactions = list;
        }
    }

    let mut max_other_read_ts: Option<i64> = None;
    let mut read_event_ids: HashSet<String> = HashSet::new();
    if let Ok(members) = room.members(RoomMemberships::JOIN).await {
        for member in members {
            if member.user_id().as_str() == my_user_id {
                continue;
            }
            if let Ok(Some((ev_id, receipt))) = room
                .load_user_receipt(
                    matrix_sdk::ruma::events::receipt::ReceiptType::Read,
                    &ReceiptThread::Unthreaded,
                    member.user_id(),
                )
                .await
            {
                read_event_ids.insert(ev_id.to_string());
                if let Some(ts) = receipt.ts {
                    let ts_ms: i64 = ts.0.into();
                    max_other_read_ts = Some(max_other_read_ts.map_or(ts_ms, |prev| prev.max(ts_ms)));
                }
            }
        }
    }

    for msg in &mut msgs {
        if msg.is_own {
            msg.is_read_by_other = read_event_ids.contains(&msg.id)
                || max_other_read_ts.is_some_and(|rts| rts >= msg.timestamp_ms);
        }
    }

    Ok(msgs)
}

pub async fn send_text_message(room_id: String, body: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    room.send(RoomMessageEventContent::text_plain(body))
        .await
        .context("failed to send message")?;
    Ok(())
}

pub async fn send_reply_message(
    room_id: String,
    reply_to_event_id: String,
    body: String,
) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: OwnedEventId = reply_to_event_id.parse().context("invalid reply event_id")?;
    let reply_content = RoomMessageEventContent::text_plain(body);
    let reply_meta = matrix_sdk::ruma::events::room::message::Relation::Reply(
        matrix_sdk::ruma::events::relation::Reply::new(
            matrix_sdk::ruma::events::relation::InReplyTo::new(target_id),
        ),
    );
    let mut final_content = reply_content;
    final_content.relates_to = Some(reply_meta);
    room.send(final_content)
        .await
        .context("failed to send reply")?;
    Ok(())
}

pub async fn edit_message(room_id: String, event_id: String, new_body: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: OwnedEventId = event_id.parse().context("invalid event_id")?;
    let new_content = RoomMessageEventContent::text_plain(new_body);
    let replacement = RoomMessageEventContent::text_plain(format!("* {}", new_content.body()))
        .make_replacement(matrix_sdk::ruma::events::room::message::ReplacementMetadata::new(
            target_id, None,
        ));
    room.send(replacement)
        .await
        .context("failed to edit message")?;
    Ok(())
}

pub async fn delete_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.redact(target_id, None, None)
        .await
        .context("failed to delete message")?;
    Ok(())
}

pub async fn send_reaction(room_id: String, event_id: String, emoji: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let my_user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    let mut options = MessagesOptions::backward();
    options.limit = UInt::from(150u32);
    let mut existing_reaction_ids: Vec<OwnedEventId> = Vec::new();
    if let Ok(response) = room.messages(options).await {
        for event in response.chunk {
            let Ok(deserialized) = event.raw().deserialize() else {
                continue;
            };
            let sync_ev: matrix_sdk::ruma::events::AnySyncTimelineEvent = deserialized.into();
            if let matrix_sdk::ruma::events::AnySyncTimelineEvent::MessageLike(
                AnySyncMessageLikeEvent::Reaction(react),
            ) = sync_ev
            {
                let Some(orig) = react.as_original() else {
                    continue;
                };
                if orig.sender.as_str() == my_user_id
                    && orig.content.relates_to.event_id.as_str() == event_id
                    && orig.content.relates_to.key == emoji
                {
                    existing_reaction_ids.push(orig.event_id.clone());
                }
            }
        }
    }

    if !existing_reaction_ids.is_empty() {
        for reaction_id in existing_reaction_ids {
            room.redact(&reaction_id, None, None)
                .await
                .context("failed to remove reaction")?;
        }
        return Ok(());
    }

    let target_id: OwnedEventId = event_id.parse().context("invalid event_id")?;
    let content = ReactionEventContent::new(Annotation::new(target_id, emoji));
    room.send(content)
        .await
        .context("failed to send reaction")?;
    Ok(())
}

pub async fn pin_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.pin_event(target_id)
        .await
        .context("failed to pin message")?;
    Ok(())
}

pub async fn unpin_message(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let target_id: &EventId = event_id.as_str().try_into().context("invalid event_id")?;
    room.unpin_event(target_id)
        .await
        .context("failed to unpin message")?;
    Ok(())
}

pub async fn send_typing(room_id: String, typing: bool) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    if let Some(room) = client.get_room(rid) {
        let _ = room.typing_notice(typing).await;
    }
    Ok(())
}

pub async fn mark_read(room_id: String, event_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let target_id: OwnedEventId = event_id.parse().context("invalid event_id")?;
    if let Some(room) = client.get_room(rid) {
        let _ = room
            .send_single_receipt(ReceiptType::Read, ReceiptThread::Unthreaded, target_id)
            .await;
    }
    Ok(())
}

pub async fn send_file_attachment(
    room_id: String,
    file_path: String,
    filename: String,
    mime_type: String,
) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;

    let data = std::fs::read(&file_path).context("failed to read selected file")?;
    // Enforce example.com 50 MB server limit client-side for immediate feedback.
    if data.len() > 50_000_000 {
        return Err(anyhow!("File exceeds server upload limit of 50 MB"));
    }

    let parsed_mime: mime::Mime = mime_type
        .parse()
        .unwrap_or(mime::APPLICATION_OCTET_STREAM);

    room.send_queue()
        .send_attachment(filename, parsed_mime, data, AttachmentConfig::new())
        .await
        .context("failed to queue attachment upload")?;
    Ok(())
}

pub async fn download_media_bytes(media_source_json: String) -> Result<Vec<u8>> {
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
    Ok(bytes)
}

pub async fn load_room_members(room_id: String) -> Result<Vec<RoomMemberDto>> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = room_id.as_str().try_into().context("invalid room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {room_id}"))?;
    let members = room
        .members(RoomMemberships::JOIN)
        .await
        .context("failed to load room members")?;

    let mut out: Vec<RoomMemberDto> = members
        .into_iter()
        .map(|m| {
            let pl = m.power_level();
            let role = match pl {
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Infinite => "Creator",
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Int(i) => {
                    let v: i64 = i.into();
                    if v >= 100 {
                        "Admin"
                    } else if v >= 50 {
                        "Mod"
                    } else {
                        "Member"
                    }
                }
                _ => "Member",
            };
            let pl_num: i64 = match pl {
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Infinite => 1000,
                matrix_sdk::ruma::events::room::power_levels::UserPowerLevel::Int(i) => i.into(),
                _ => 0,
            };
            let user_id = m.user_id().to_string();
            let display_name = m
                .display_name()
                .map(|s| s.to_string())
                .unwrap_or_else(|| user_id.clone());
            let avatar_url = m.avatar_url().map(|u| u.to_string());
            RoomMemberDto {
                user_id,
                display_name,
                power_level: pl_num,
                role: role.to_string(),
                avatar_url,
            }
        })
        .collect();

    out.sort_by(|a, b| b.power_level.cmp(&a.power_level).then(a.display_name.cmp(&b.display_name)));
    Ok(out)
}

pub async fn get_encryption_status() -> Result<EncryptionStatusDto> {
    let (client, _) = engine::current_client()?;
    let user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let device_id = client.device_id().map(|d| d.to_string()).unwrap_or_default();
    let recovery_state = format!("{:?}", client.encryption().recovery().state());
    let backup_state = format!("{:?}", client.encryption().backups().state());
    let is_cross_signing_ready = client.encryption().cross_signing_status().await.is_some();
    let backup_exists_on_server = client
        .encryption()
        .backups()
        .fetch_exists_on_server()
        .await
        .unwrap_or(false);

    Ok(EncryptionStatusDto {
        user_id,
        device_id,
        recovery_state,
        backup_state,
        is_cross_signing_ready,
        backup_exists_on_server,
    })
}

const BACKUP_EXISTS_ERROR: &str = "BACKUP_EXISTS_ON_SERVER: A key backup already exists on this account (e.g. from Element or another device). Use 'Restore with Recovery Key' with your existing recovery key, or use Export / Import Room Keys.";

fn format_recovery_error(err: &RecoveryError) -> anyhow::Error {
    let details = format!("{err:#}");
    match err {
        RecoveryError::BackupExistsOnServer => anyhow!(BACKUP_EXISTS_ERROR),
        RecoveryError::SecretStorage(SecretStorageError::MissingKeyInfo { key_id: None }) => {
            anyhow!(
                "NO_SECRET_STORAGE: No recovery key/secret storage is set up on the server for this account yet. Enable Key Backup from your trusted device first, or use Export / Import Room Keys."
            )
        }
        RecoveryError::SecretStorage(SecretStorageError::MissingKeyInfo { key_id: Some(id) }) => {
            anyhow!(
                "MISSING_SECRET_STORAGE_KEY: Secret storage references key '{id}', but its key info event is missing on the server. Enable/reset Key Backup from your trusted device first, or use Export / Import Room Keys. Details: {details}"
            )
        }
        RecoveryError::SecretStorage(
            SecretStorageError::SecretStorageKey(_) | SecretStorageError::Decryption(_),
        ) => anyhow!(
            "INVALID_RECOVERY_KEY: That recovery key or passphrase didn't match this account's encrypted backup. Check for typos or try your Element passphrase/security key. Details: {details}"
        ),
        RecoveryError::SecretStorage(SecretStorageError::InconsistentBackupDecryptionKey) => {
            anyhow!(
                "INCONSISTENT_BACKUP_KEY: Your recovery key unlocked secret storage, but the stored key backup decryption key does not match the latest backup version on the server. Your server backup was NOT modified or deleted. Use Export / Import Room Keys from a trusted device if needed. Details: {details}"
            )
        }
        RecoveryError::SecretStorage(SecretStorageError::MissingOrInvalidBackupDecryptionKey) => {
            anyhow!(
                "MISSING_BACKUP_KEY: Your recovery key unlocked secret storage, but the key backup decryption key is missing or unreadable in secret storage. Your server backup was NOT modified or deleted. Use Export / Import Room Keys from a trusted device if needed. Details: {details}"
            )
        }
        RecoveryError::SecretStorage(SecretStorageError::ImportError {
            name,
            error: ImportError::Decryption(_),
        }) => anyhow!(
            "INVALID_RECOVERY_KEY: That recovery key or passphrase didn't match the encrypted secret '{name}' in this account's backup. Check for typos or try your Element passphrase/security key. Details: {details}"
        ),
        RecoveryError::SecretStorage(SecretStorageError::ImportError { name, .. }) => anyhow!(
            "SECRET_IMPORT_FAILED: Failed to import encrypted secret '{name}': {details}"
        ),
        RecoveryError::SecretStorage(SecretStorageError::Json(_)) => anyhow!(
            "NO_SECRET_STORAGE: Secret storage metadata on the server is empty, disabled, or invalid (this can happen if recovery was previously disabled). Enable Key Backup from your trusted device first, or use Export / Import Room Keys. Details: {details}"
        ),
        other => anyhow!("Failed to recover encryption keys: {other:#}"),
    }
}

pub async fn enable_key_backup(passphrase: Option<String>) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let backups = client.encryption().backups();
    let secret_storage = client.encryption().secret_storage();

    let local_backups_enabled = backups.are_enabled().await;
    let backup_exists_on_server = backups
        .fetch_exists_on_server()
        .await
        .map_err(|err| anyhow!("Failed to check existing key backup on server: {err:#}"))?;
    let secret_storage_enabled = secret_storage
        .is_enabled()
        .await
        .map_err(|err| anyhow!("Failed to check secret storage status on server: {err:#}"))?;

    if backup_exists_on_server && !local_backups_enabled {
        return Err(anyhow!(BACKUP_EXISTS_ERROR));
    }

    let recovery = client.encryption().recovery();
    let clean_passphrase = passphrase
        .map(|p| p.trim().to_string())
        .filter(|p| !p.is_empty());

    let recovery_key = match clean_passphrase.as_deref() {
        Some(pass) => recovery.enable().with_passphrase(pass).await,
        None => recovery.enable().await,
    }
    .map_err(|err| match err {
        RecoveryError::BackupExistsOnServer => anyhow!(BACKUP_EXISTS_ERROR),
        other if secret_storage_enabled && !local_backups_enabled => anyhow!(
            "Failed to enable key backup (secret storage was already enabled on this account): {other:#}"
        ),
        other => anyhow!("Failed to enable key backup: {other:#}"),
    })?;

    // `recovery.enable()` and `wait_for_steady_state()` both trigger backup
    // upload internally; bound the wait so a slow upload never fails creation.
    let _ = tokio::time::timeout(
        Duration::from_secs(15),
        backups.wait_for_steady_state(),
    )
    .await;

    Ok(recovery_key)
}

pub async fn restore_key_backup(recovery_key: String) -> Result<bool> {
    let (client, _) = engine::current_client()?;
    let trimmed = recovery_key.trim().to_string();
    if trimmed.is_empty() {
        return Err(anyhow!("Recovery key cannot be empty"));
    }
    let compact: String = trimmed.split_whitespace().collect();

    let recovery = client.encryption().recovery();
    if let Err(err) = recovery.recover(&trimmed).await {
        let is_decode_or_mac = matches!(
            &err,
            RecoveryError::SecretStorage(
                SecretStorageError::SecretStorageKey(_) | SecretStorageError::Decryption(_)
            )
        );
        if is_decode_or_mac && !compact.is_empty() && compact != trimmed {
            if let Err(compact_err) = recovery.recover(&compact).await {
                return Err(format_recovery_error(&compact_err));
            }
        } else {
            return Err(format_recovery_error(&err));
        }
    }

    let backups = client.encryption().backups();
    let backups_enabled = backups.are_enabled().await;
    let backup_exists_on_server = backups.fetch_exists_on_server().await.unwrap_or(false);
    if backups_enabled {
        for room in client.joined_rooms() {
            let is_encrypted = room
                .latest_encryption_state()
                .await
                .map(|s| s.is_encrypted())
                .unwrap_or(false);
            if is_encrypted {
                let _ = backups.download_room_keys_for_room(room.room_id()).await;
            }
        }
        Ok(true)
    } else if backup_exists_on_server {
        Err(anyhow!(
            "BACKUP_KEY_NOT_LOADED: Your recovery key unlocked secret storage, but the server-side key backup could not be activated on this device (the backup decryption key may be missing or stored separately). Your server backup was NOT modified or deleted. Use Export / Import Room Keys if older messages remain undecrypted."
        ))
    } else {
        Ok(false)
    }
}

pub async fn export_room_keys(path: String, passphrase: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let trimmed_path = path.trim();
    if trimmed_path.is_empty() {
        return Err(anyhow!("Export path cannot be empty"));
    }
    if passphrase.is_empty() {
        return Err(anyhow!("Passphrase cannot be empty"));
    }

    client
        .encryption()
        .export_room_keys(std::path::PathBuf::from(trimmed_path), &passphrase, |_| true)
        .await
        .map_err(|err| anyhow!("Failed to export room keys: {err:#}"))?;
    Ok(())
}

pub async fn import_room_keys(path: String, passphrase: String) -> Result<u64> {
    let (client, _) = engine::current_client()?;
    let trimmed_path = path.trim();
    if trimmed_path.is_empty() {
        return Err(anyhow!("Import path cannot be empty"));
    }
    if passphrase.is_empty() {
        return Err(anyhow!("Passphrase cannot be empty"));
    }

    let result = client
        .encryption()
        .import_room_keys(std::path::PathBuf::from(trimmed_path), &passphrase)
        .await
        .map_err(|err| anyhow!("Failed to import room keys: {err:#}"))?;
    Ok(result.imported_count as u64)
}

pub async fn download_room_keys(room_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let owned_id: OwnedRoomId = room_id
        .parse()
        .map_err(|err| anyhow!("Invalid room_id: {err:#}"))?;
    if client.encryption().backups().are_enabled().await {
        client
            .encryption()
            .backups()
            .download_room_keys_for_room(&owned_id)
            .await
            .map_err(|err| anyhow!("Failed to download room keys: {err:#}"))?;
    }
    Ok(())
}

pub async fn fetch_turn_server() -> Result<TurnServerDto> {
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

pub async fn send_call_event(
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

pub async fn check_matrix_rtc_support() -> Result<MatrixRtcDiscoveryDto> {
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

pub async fn download_avatar_bytes(mxc_url: String) -> Result<Vec<u8>> {
    let (client, _) = engine::current_client()?;
    let mxc_uri: matrix_sdk::ruma::OwnedMxcUri = mxc_url.into();
    let source = MediaSource::Plain(mxc_uri);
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
        .context("failed to download avatar")?;
    Ok(bytes)
}

pub async fn get_my_profile() -> Result<MyProfileDto> {
    let (client, _) = engine::current_client()?;
    let user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let display_name = client.account().get_display_name().await.ok().flatten();
    let avatar_url = client
        .account()
        .get_avatar_url()
        .await
        .ok()
        .flatten()
        .map(|u| u.to_string());
    Ok(MyProfileDto {
        user_id,
        display_name,
        avatar_url,
    })
}

pub async fn set_my_display_name(display_name: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let trimmed = display_name.trim();
    client
        .account()
        .set_display_name(if trimmed.is_empty() { None } else { Some(trimmed) })
        .await
        .context("failed to update display name")?;
    Ok(())
}

pub async fn set_my_avatar(file_path: String, mime_type: String) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let data = std::fs::read(&file_path).context("failed to read avatar image")?;
    if data.len() > 10_000_000 {
        return Err(anyhow!("Avatar image exceeds 10 MB limit"));
    }
    let parsed_mime: mime::Mime = mime_type.parse().unwrap_or(mime::IMAGE_PNG);
    let response = client
        .media()
        .upload(&parsed_mime, data, None)
        .await
        .context("failed to upload avatar image")?;
    let uri = response.content_uri.clone();
    client
        .account()
        .set_avatar_url(Some(&uri))
        .await
        .context("failed to set profile avatar URL")?;
    Ok(uri.to_string())
}

pub async fn remove_my_avatar() -> Result<()> {
    let (client, _) = engine::current_client()?;
    client
        .account()
        .set_avatar_url(None)
        .await
        .context("failed to remove profile avatar")?;
    Ok(())
}

pub async fn logout() -> Result<()> {
    if let Some(client) = engine::take_client()? {
        let _ = client.matrix_auth().logout().await;
    }
    Ok(())
}

fn is_unsupported_or_forbidden_error(err: &matrix_sdk::HttpError) -> bool {
    if matches!(
        err.client_api_error_kind(),
        Some(ErrorKind::NotFound | ErrorKind::Forbidden | ErrorKind::Unrecognized)
    ) {
        return true;
    }
    if let Some(api_err) = err.as_client_api_error() {
        let code = api_err.status_code.as_u16();
        return matches!(code, 403 | 404 | 405 | 501);
    }
    false
}

fn is_not_found_error(err: &matrix_sdk::HttpError) -> bool {
    if matches!(err.client_api_error_kind(), Some(ErrorKind::NotFound)) {
        return true;
    }
    if let Some(api_err) = err.as_client_api_error() {
        return api_err.status_code.as_u16() == 404;
    }
    false
}

pub async fn get_user_presence(user_id: String) -> Result<Option<UserPresenceDto>> {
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

pub async fn set_my_presence(state: String, status_msg: Option<String>) -> Result<()> {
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

pub async fn search_users(query: String, limit: u32) -> Result<Vec<UserDirectoryEntryDto>> {
    let (client, _) = engine::current_client()?;
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    let mut req = matrix_sdk::ruma::api::client::user_directory::search_users::v3::Request::new(
        trimmed.to_string(),
    );
    req.limit = UInt::from(limit.clamp(1, 50));
    let res = client
        .send(req)
        .await
        .context("failed to search user directory")?;
    Ok(res
        .results
        .into_iter()
        .map(|u| UserDirectoryEntryDto {
            user_id: u.user_id.to_string(),
            display_name: u.display_name,
            avatar_url: u.avatar_url.map(|m| m.to_string()),
        })
        .collect())
}

pub async fn get_user_profile(user_id: String) -> Result<UserProfileDto> {
    let (client, server_name) = engine::current_client()?;
    let target = normalize_user_id(&user_id, &server_name)?;
    let req = matrix_sdk::ruma::api::client::profile::get_profile::v3::Request::new(target.clone());
    match client.send(req).await {
        Ok(res) => {
            let display_name = res
                .get("displayname")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string());
            let avatar_url = res
                .get("avatar_url")
                .and_then(|v| v.as_str())
                .map(|s| s.to_string());
            Ok(UserProfileDto {
                user_id: target.to_string(),
                display_name,
                avatar_url,
                exists: true,
            })
        }
        Err(err) => {
            if is_not_found_error(&err) {
                Ok(UserProfileDto {
                    user_id: target.to_string(),
                    display_name: None,
                    avatar_url: None,
                    exists: false,
                })
            } else {
                Err(err).context("failed to fetch user profile")
            }
        }
    }
}

pub async fn forward_message(
    target_room_id: String,
    body: String,
    source_sender: String,
    source_room: Option<String>,
    media_kind: Option<String>,
    media_filename: Option<String>,
    media_source_json: Option<String>,
) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let rid: &RoomId = target_room_id
        .as_str()
        .try_into()
        .context("invalid target_room_id")?;
    let room = client
        .get_room(rid)
        .ok_or_else(|| anyhow!("room not found: {target_room_id}"))?;

    let mut forwarded_meta = serde_json::Map::new();
    forwarded_meta.insert(
        "from_sender".to_string(),
        serde_json::Value::String(source_sender),
    );
    if let Some(src_room) = source_room.filter(|s| !s.trim().is_empty()) {
        forwarded_meta.insert("from_room".to_string(), serde_json::Value::String(src_room));
    }

    let mut content = serde_json::Map::new();
    let clean_filename = media_filename
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());

    if let Some(src_json) = media_source_json
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let source: MediaSource =
            serde_json::from_str(src_json).context("invalid media source JSON")?;
        let msgtype = match media_kind
            .as_deref()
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
            body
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
        content.insert("body".to_string(), serde_json::Value::String(body));
    }

    content.insert(
        "io.github.mirhajian.brisk.forwarded".to_string(),
        serde_json::Value::Object(forwarded_meta),
    );

    room.send_raw("m.room.message", serde_json::Value::Object(content))
        .await
        .context("failed to forward message")?;
    Ok(())
}
