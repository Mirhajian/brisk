use std::time::Duration;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::Client;
use crate::frb_generated::StreamSink;
use matrix_sdk::ruma::api::error::ErrorKind;
use matrix_sdk::ruma::OwnedUserId;


pub struct SessionDto {
    pub user_id: String,
    pub device_id: String,
    pub homeserver_url: String,
    pub server_name: String,
    pub access_token: String,
    pub refresh_token: Option<String>,
}

#[derive(Clone, Debug)]
pub struct SavedMessageTagsDto {
    pub event_id: String,
    pub tags: Vec<String>,
}

#[derive(Clone, Debug)]
pub struct RoomSummaryDto {
    pub id: String,
    pub display_name: String,
    pub last_message: String,
    pub unread_count: u64,
    pub is_direct: bool,
    pub is_encrypted: bool,
    /// `"encrypted"`, `"not_encrypted"`, or `"unknown"` — never conflates unknown with encrypted.
    pub encryption_state: String,
    pub is_admin_room: bool,
    pub is_pinned: bool,
    pub pin_order: Option<f64>,
    pub is_invite: bool,
    pub member_count: u64,
    pub last_timestamp_ms: Option<i64>,
    pub canonical_alias: Option<String>,
    pub topic: Option<String>,
    pub pinned_event_ids: Vec<String>,
    pub avatar_url: Option<String>,
    pub direct_peer_user_id: Option<String>,
    pub can_pin_messages: bool,
    pub can_redact_others: bool,
    pub own_last_read_event_id: Option<String>,
    pub is_marked_unread: bool,
    pub is_archived: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReadReceiptDto {
    pub user_id: String,
    pub display_name: String,
    pub avatar_url: Option<String>,
    pub timestamp_ms: Option<i64>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReactionCountDto {
    pub key: String,
    pub count: u32,
    pub reacted_by_me: bool,
    pub senders: Vec<String>,
}

#[derive(Clone, Debug)]
pub struct PendingSendDto {
    pub room_id: String,
    pub transaction_id: String,
    pub body: String,
    pub reply_to_event_id: Option<String>,
    pub status: String,
    pub error: Option<String>,
    pub is_media: bool,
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
    pub read_receipts: Vec<ReadReceiptDto>,
    pub call_id: Option<String>,
    pub call_kind: Option<String>,
    pub call_video: Option<bool>,
    pub call_duration_ms: Option<i64>,
    pub system_event_kind: Option<String>,
    pub system_target_event_id: Option<String>,
    pub delivery_status: Option<String>,
    pub is_local_echo: bool,
    pub send_error: Option<String>,
    pub media_width: Option<u32>,
    pub media_height: Option<u32>,
    pub media_blurhash: Option<String>,
    pub media_duration_ms: Option<u64>,
    pub is_voice_message: Option<bool>,
    pub voice_waveform: Option<Vec<u16>>,
    pub formatted_body: Option<String>,
    pub poll_json: Option<String>,
    pub is_silent: Option<bool>,
    pub location_geo_uri: Option<String>,
    pub contact_card_json: Option<String>,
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

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SasEmojiDto {
    pub symbol: String,
    pub description: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SasVerificationStateDto {
    pub flow_id: String,
    pub other_user_id: String,
    pub other_device_id: Option<String>,
    /// `"requested" | "ready" | "started" | "emojis" | "confirmed" | "done" | "cancelled"`
    pub phase: String,
    pub emojis: Vec<SasEmojiDto>,
    pub cancel_reason: Option<String>,
    pub is_incoming: bool,
}

#[derive(Clone, Debug)]
pub struct TurnServerDto {
    pub username: String,
    pub password: String,
    pub uris: Vec<String>,
    pub ttl_seconds: u64,
}

#[derive(Clone, Debug)]
pub struct RoomCacheUsageDto {
    pub room_id: String,
    pub total_bytes: u64,
    pub item_count: u32,
}

pub struct CacheUsageDto {
    pub total_bytes: u64,
    pub messages_bytes: u64,
    pub images_bytes: u64,
    pub videos_bytes: u64,
    pub audio_bytes: u64,
    pub files_bytes: u64,
    pub avatars_bytes: u64,
    pub other_media_bytes: u64,
    pub max_cache_size_mb: u64,
    pub expiry_days: u32,
    pub by_room: Vec<RoomCacheUsageDto>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RoomPermissionsDto {
    pub own_power_level: i64,
    pub can_change_name: bool,
    pub can_change_topic: bool,
    pub can_change_avatar: bool,
    pub can_invite: bool,
    pub can_kick: bool,
    pub can_ban: bool,
    pub can_change_power_levels: bool,
    pub can_redact_others: bool,
    pub can_pin: bool,
}

#[derive(Clone, Debug)]
pub struct SearchIndexEntryDto {
    pub room_id: String,
    pub event_id: String,
    pub sender_id: String,
    pub sender_name: String,
    pub body: String,
    pub timestamp_ms: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GlobalSearchHitDto {
    pub room_id: String,
    pub event_id: String,
    pub sender_id: String,
    pub sender_name: String,
    pub body: String,
    pub snippet: String,
    pub timestamp_ms: i64,
}

pub struct MatrixRtcDiscoveryDto {
    pub supported: bool,
    pub livekit_service_url: Option<String>,
    pub source: String,
    pub detail: String,
}

pub(crate) fn build_http_client() -> Result<reqwest::Client> {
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

pub(crate) async fn build_client(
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

pub(crate) fn normalize_user_id(raw: &str, server_name: &str) -> Result<OwnedUserId> {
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

pub(crate) fn is_unsupported_or_forbidden_error(err: &matrix_sdk::HttpError) -> bool {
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

pub(crate) fn is_not_found_error(err: &matrix_sdk::HttpError) -> bool {
    if matches!(err.client_api_error_kind(), Some(ErrorKind::NotFound)) {
        return true;
    }
    if let Some(api_err) = err.as_client_api_error() {
        return api_err.status_code.as_u16() == 404;
    }
    false
}

pub async fn login_password(
    homeserver_url: String,
    username: String,
    password: String,
    store_path: String,
    store_passphrase: String,
) -> Result<SessionDto> {
    super::auth::login_password(homeserver_url, username, password, store_path, store_passphrase).await
}

pub async fn register_account(
    homeserver_url: String,
    username: String,
    password: String,
    registration_token: Option<String>,
    store_path: String,
    store_passphrase: String,
) -> Result<SessionDto> {
    super::auth::register_account(homeserver_url, username, password, registration_token, store_path, store_passphrase).await
}

pub fn active_user_id() -> Option<String> {
    super::auth::active_user_id()
}

pub fn activate_account(user_id: String) -> Result<bool> {
    super::auth::activate_account(user_id)
}

pub async fn restore_session(
    session: SessionDto,
    store_path: String,
    store_passphrase: String,
) -> Result<()> {
    super::auth::restore_session(session, store_path, store_passphrase).await
}

pub async fn change_password(
    current_password: String,
    new_password: String,
    logout_devices: bool,
) -> Result<()> {
    super::auth::change_password(current_password, new_password, logout_devices).await
}

pub async fn get_my_profile() -> Result<MyProfileDto> {
    super::auth::get_my_profile().await
}

pub async fn set_my_display_name(display_name: String) -> Result<()> {
    super::auth::set_my_display_name(display_name).await
}

pub async fn set_my_avatar(file_path: String, mime_type: String) -> Result<String> {
    super::auth::set_my_avatar(file_path, mime_type).await
}

pub async fn remove_my_avatar() -> Result<()> {
    super::auth::remove_my_avatar().await
}

pub async fn logout() -> Result<()> {
    super::auth::logout().await
}

pub async fn search_users(query: String, limit: u32) -> Result<Vec<UserDirectoryEntryDto>> {
    super::auth::search_users(query, limit).await
}

pub async fn get_user_profile(user_id: String) -> Result<UserProfileDto> {
    super::auth::get_user_profile(user_id).await
}

pub async fn get_encryption_status() -> Result<EncryptionStatusDto> {
    super::crypto::get_encryption_status().await
}

pub async fn enable_key_backup(passphrase: Option<String>) -> Result<String> {
    super::crypto::enable_key_backup(passphrase).await
}

pub async fn reset_recovery_key() -> Result<String> {
    super::crypto::reset_recovery_key().await
}

pub async fn restore_key_backup(recovery_key: String) -> Result<bool> {
    super::crypto::restore_key_backup(recovery_key).await
}

pub async fn export_room_keys(path: String, passphrase: String) -> Result<()> {
    super::crypto::export_room_keys(path, passphrase).await
}

pub async fn import_room_keys(path: String, passphrase: String) -> Result<u64> {
    super::crypto::import_room_keys(path, passphrase).await
}

pub async fn download_room_keys(room_id: String) -> Result<()> {
    super::crypto::download_room_keys(room_id).await
}

pub async fn start_sas_verification(
    user_id: String,
    device_id: Option<String>,
) -> Result<SasVerificationStateDto> {
    super::crypto::start_sas_verification(user_id, device_id).await
}

pub async fn get_sas_verification_state(
    user_id: String,
    flow_id: String,
) -> Result<Option<SasVerificationStateDto>> {
    super::crypto::get_sas_verification_state(user_id, flow_id).await
}

pub async fn accept_sas_verification(
    user_id: String,
    flow_id: String,
) -> Result<SasVerificationStateDto> {
    super::crypto::accept_sas_verification(user_id, flow_id).await
}

pub async fn confirm_sas_verification(
    user_id: String,
    flow_id: String,
) -> Result<SasVerificationStateDto> {
    super::crypto::confirm_sas_verification(user_id, flow_id).await
}

pub async fn cancel_sas_verification(
    user_id: String,
    flow_id: String,
    mismatch: bool,
) -> Result<()> {
    super::crypto::cancel_sas_verification(user_id, flow_id, mismatch).await
}

pub async fn list_pending_verifications() -> Result<Vec<SasVerificationStateDto>> {
    super::crypto::list_pending_verifications().await
}

pub async fn load_rooms() -> Result<Vec<RoomSummaryDto>> {
    super::rooms::load_rooms().await
}

pub async fn create_dm(user_id: String) -> Result<String> {
    super::rooms::create_dm(user_id).await
}

pub async fn create_group(
    name: String,
    topic: Option<String>,
    encrypted: bool,
    invite_users: Vec<String>,
) -> Result<String> {
    super::rooms::create_group(name, topic, encrypted, invite_users).await
}

pub async fn join_room(room_id_or_alias: String) -> Result<String> {
    super::rooms::join_room(room_id_or_alias).await
}

pub async fn accept_invite(room_id: String) -> Result<()> {
    super::rooms::accept_invite(room_id).await
}

pub async fn decline_invite(room_id: String) -> Result<()> {
    super::rooms::decline_invite(room_id).await
}

pub async fn set_room_pinned(
    room_id: String,
    pinned: bool,
    order: Option<f64>,
) -> Result<()> {
    super::rooms::set_room_pinned(room_id, pinned, order).await
}

pub async fn set_room_marked_unread(room_id: String, unread: bool) -> Result<()> {
    super::rooms::set_room_marked_unread(room_id, unread).await
}

pub async fn set_room_archived(room_id: String, archived: bool) -> Result<()> {
    super::rooms::set_room_archived(room_id, archived).await
}

pub async fn get_ignored_users() -> Result<Vec<String>> {
    super::auth::get_ignored_users().await
}

pub async fn ignore_user(user_id: String) -> Result<()> {
    super::auth::ignore_user(user_id).await
}

pub async fn unignore_user(user_id: String) -> Result<()> {
    super::auth::unignore_user(user_id).await
}

pub async fn load_room_members(room_id: String) -> Result<Vec<RoomMemberDto>> {
    super::rooms::load_room_members(room_id).await
}

pub async fn download_avatar_bytes(mxc_url: String, room_id: Option<String>) -> Result<Vec<u8>> {
    super::rooms::download_avatar_bytes(mxc_url, room_id).await
}

pub async fn start_sync(sink: StreamSink<String>) -> Result<()> {
    super::sync::start_sync(sink).await
}

pub fn stop_sync() -> Result<()> {
    super::sync::stop_sync()
}

pub async fn fetch_turn_server() -> Result<TurnServerDto> {
    super::sync::fetch_turn_server().await
}

pub async fn send_call_event(
    room_id: String,
    event_type: String,
    content_json: String,
) -> Result<()> {
    super::sync::send_call_event(room_id, event_type, content_json).await
}

pub async fn check_matrix_rtc_support() -> Result<MatrixRtcDiscoveryDto> {
    super::sync::check_matrix_rtc_support().await
}

pub async fn get_user_presence(user_id: String) -> Result<Option<UserPresenceDto>> {
    super::sync::get_user_presence(user_id).await
}

pub async fn set_my_presence(state: String, status_msg: Option<String>) -> Result<()> {
    super::sync::set_my_presence(state, status_msg).await
}

pub async fn load_messages(room_id: String, limit: u32) -> Result<Vec<ChatMessageDto>> {
    super::timeline::load_messages(room_id, limit).await
}

pub async fn fetch_room_event(
    room_id: String,
    event_id: String,
) -> Result<Option<ChatMessageDto>> {
    super::timeline::fetch_room_event(room_id, event_id).await
}

pub async fn send_text_message(room_id: String, body: String) -> Result<String> {
    super::timeline::send_text_message(room_id, body).await
}

pub async fn send_reply_message(
    room_id: String,
    reply_to_event_id: String,
    body: String,
) -> Result<String> {
    super::timeline::send_reply_message(room_id, reply_to_event_id, body).await
}

pub async fn edit_message(room_id: String, event_id: String, new_body: String) -> Result<String> {
    super::timeline::edit_message(room_id, event_id, new_body).await
}

pub async fn delete_message(room_id: String, event_id: String) -> Result<()> {
    super::timeline::delete_message(room_id, event_id).await
}

pub async fn send_reaction(room_id: String, event_id: String, emoji: String) -> Result<()> {
    super::timeline::send_reaction(room_id, event_id, emoji).await
}

pub async fn pin_message(room_id: String, event_id: String) -> Result<()> {
    super::timeline::pin_message(room_id, event_id).await
}

pub async fn unpin_message(room_id: String, event_id: String) -> Result<()> {
    super::timeline::unpin_message(room_id, event_id).await
}

pub async fn send_typing(room_id: String, typing: bool) -> Result<()> {
    super::timeline::send_typing(room_id, typing).await
}

pub async fn mark_read(room_id: String, event_id: String) -> Result<()> {
    super::timeline::mark_read(room_id, event_id).await
}

pub async fn mark_read_up_to(room_id: String, event_id: String) -> Result<()> {
    super::timeline::mark_read_up_to(room_id, event_id).await
}

pub async fn send_file_attachment(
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
    super::timeline::send_file_attachment(
        room_id,
        file_path,
        filename,
        mime_type,
        caption,
        width,
        height,
        blurhash,
        duration_ms,
        is_voice,
        waveform,
    )
    .await
}

pub async fn send_formatted_message(
    room_id: String,
    body: String,
    formatted_body: String,
    reply_to_event_id: Option<String>,
) -> Result<String> {
    super::timeline::send_formatted_message(room_id, body, formatted_body, reply_to_event_id).await
}

pub async fn send_silent_text_message(
    room_id: String,
    body: String,
    reply_to_event_id: Option<String>,
) -> Result<String> {
    super::timeline::send_silent_text_message(room_id, body, reply_to_event_id).await
}

pub async fn send_location_message(
    room_id: String,
    latitude: f64,
    longitude: f64,
    label: String,
) -> Result<String> {
    super::timeline::send_location_message(room_id, latitude, longitude, label).await
}

pub async fn send_contact_card(
    room_id: String,
    contact_user_id: String,
    display_name: String,
) -> Result<String> {
    super::timeline::send_contact_card(room_id, contact_user_id, display_name).await
}

pub async fn send_sticker_attachment(
    room_id: String,
    file_path: String,
    body: String,
    mime_type: String,
    width: Option<u32>,
    height: Option<u32>,
) -> Result<String> {
    super::timeline::send_sticker_attachment(room_id, file_path, body, mime_type, width, height)
        .await
}

pub async fn set_room_notification_mode(room_id: String, mode: String) -> Result<()> {
    super::rooms::set_room_notification_mode(room_id, mode).await
}

pub async fn send_poll_start(
    room_id: String,
    question: String,
    options: Vec<String>,
    disclosed: bool,
) -> Result<String> {
    super::timeline::send_poll_start(room_id, question, options, disclosed).await
}

pub async fn send_poll_response(
    room_id: String,
    poll_start_event_id: String,
    option_ids: Vec<String>,
) -> Result<String> {
    super::timeline::send_poll_response(room_id, poll_start_event_id, option_ids).await
}

pub async fn send_poll_end(
    room_id: String,
    poll_start_event_id: String,
    fallback_text: String,
) -> Result<String> {
    super::timeline::send_poll_end(room_id, poll_start_event_id, fallback_text).await
}

pub async fn download_media_bytes(
    media_source_json: String,
    room_id: Option<String>,
    media_kind: Option<String>,
) -> Result<Vec<u8>> {
    super::timeline::download_media_bytes(media_source_json, room_id, media_kind).await
}

pub async fn forward_message(
    target_room_id: String,
    body: String,
    source_sender: String,
    source_room: Option<String>,
    media_kind: Option<String>,
    media_filename: Option<String>,
    media_source_json: Option<String>,
) -> Result<String> {
    super::timeline::forward_message(target_room_id, body, source_sender, source_room, media_kind, media_filename, media_source_json).await
}

pub async fn list_pending_sends(room_id: String) -> Result<Vec<PendingSendDto>> {
    super::send_queue::list_pending_sends(room_id).await
}

pub async fn retry_pending_send(room_id: String, transaction_id: String) -> Result<()> {
    super::send_queue::retry_pending_send(room_id, transaction_id).await
}

pub async fn cancel_pending_send(room_id: String, transaction_id: String) -> Result<bool> {
    super::send_queue::cancel_pending_send(room_id, transaction_id).await
}

pub async fn count_pending_sends() -> Result<u32> {
    super::send_queue::count_pending_sends().await
}

pub fn set_use_sdk_timeline(enabled: bool) {
    super::sdk_timeline::set_use_sdk_timeline(enabled);
}

pub fn get_use_sdk_timeline() -> bool {
    super::sdk_timeline::get_use_sdk_timeline()
}

pub async fn load_sdk_timeline_messages(room_id: String, limit: u32) -> Result<Vec<ChatMessageDto>> {
    super::sdk_timeline::load_sdk_timeline_messages(room_id, limit).await
}

pub async fn paginate_sdk_timeline_backwards(room_id: String, limit: u32) -> Result<bool> {
    super::sdk_timeline::paginate_sdk_timeline_backwards(room_id, limit).await
}

pub async fn get_saved_messages_room_id() -> Result<Option<String>> {
    super::saved_messages::get_saved_messages_room_id().await
}

pub async fn ensure_saved_messages_room() -> Result<String> {
    super::saved_messages::ensure_saved_messages_room().await
}

pub async fn set_saved_message_tags(
    room_id: String,
    target_event_id: String,
    tags: Vec<String>,
) -> Result<Vec<String>> {
    super::saved_messages::set_saved_message_tags(room_id, target_event_id, tags).await
}

pub async fn load_saved_message_tags(room_id: String) -> Result<Vec<SavedMessageTagsDto>> {
    super::saved_messages::load_saved_message_tags(room_id).await
}

pub async fn get_cache_usage() -> Result<CacheUsageDto> {
    crate::cache::get_cache_usage().await
}

pub async fn set_cache_policy(max_cache_size_mb: u64, expiry_days: u32) -> Result<CacheUsageDto> {
    crate::cache::set_cache_policy(max_cache_size_mb, expiry_days).await
}

pub async fn clear_cache(
    clear_media: bool,
    clear_messages: bool,
    room_id: Option<String>,
) -> Result<CacheUsageDto> {
    crate::cache::clear_cache(clear_media, clear_messages, room_id).await
}

pub async fn close_account_client(user_id: String) -> Result<()> {
    crate::cache::close_account_client(user_id).await
}

pub async fn save_drafts_json(drafts_json: String) -> Result<()> {
    let (client, _) = crate::engine::current_client()?;
    crate::cache::save_drafts_json_for_client(&client, drafts_json).await
}

pub async fn load_drafts_json() -> Result<Option<String>> {
    let (client, _) = crate::engine::current_client()?;
    crate::cache::load_drafts_json_for_client(&client).await
}

pub async fn index_messages_for_search(
    room_id: String,
    messages: Vec<SearchIndexEntryDto>,
) -> Result<()> {
    crate::search_index::index_messages_for_search(room_id, messages).await
}

pub async fn search_global_messages(
    query: String,
    room_id: Option<String>,
    limit: u32,
) -> Result<Vec<GlobalSearchHitDto>> {
    crate::search_index::search_global_messages(query, room_id, limit).await
}

pub async fn clear_global_search_index() -> Result<()> {
    crate::search_index::clear_global_search_index().await
}

pub async fn set_room_name(room_id: String, name: String) -> Result<()> {
    super::group_admin::set_room_name(room_id, name).await
}

pub async fn set_room_topic(room_id: String, topic: String) -> Result<()> {
    super::group_admin::set_room_topic(room_id, topic).await
}

pub async fn set_room_avatar(room_id: String, bytes: Vec<u8>, mime_type: String) -> Result<()> {
    super::group_admin::set_room_avatar(room_id, bytes, mime_type).await
}

pub async fn invite_user_to_room(room_id: String, user_id: String) -> Result<()> {
    super::group_admin::invite_user_to_room(room_id, user_id).await
}

pub async fn kick_user_from_room(
    room_id: String,
    user_id: String,
    reason: Option<String>,
) -> Result<()> {
    super::group_admin::kick_user_from_room(room_id, user_id, reason).await
}

pub async fn ban_user_from_room(
    room_id: String,
    user_id: String,
    reason: Option<String>,
) -> Result<()> {
    super::group_admin::ban_user_from_room(room_id, user_id, reason).await
}

pub async fn set_member_power_level(
    room_id: String,
    user_id: String,
    power_level: i64,
) -> Result<()> {
    super::group_admin::set_member_power_level(room_id, user_id, power_level).await
}

pub async fn get_room_invite_link(room_id: String) -> Result<String> {
    super::group_admin::get_room_invite_link(room_id).await
}

pub async fn get_room_permissions(room_id: String) -> Result<RoomPermissionsDto> {
    super::group_admin::get_room_permissions(room_id).await
}
