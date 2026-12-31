use std::path::Path;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::Client;
use matrix_sdk::SessionMeta;
use matrix_sdk::authentication::SessionTokens;
use matrix_sdk::authentication::matrix::MatrixSession;
use matrix_sdk::ruma::api::client::account::change_password::v3::Request as ChangePasswordRequest;
use matrix_sdk::ruma::api::client::account::register::v3::Request as RegistrationRequest;
use matrix_sdk::ruma::api::client::uiaa;
use matrix_sdk::ruma::{OwnedDeviceId, OwnedUserId, UInt};

use crate::engine;

use super::matrix_api::{
    MyProfileDto, SessionDto, UserDirectoryEntryDto, UserProfileDto, build_client,
    build_http_client, is_not_found_error, normalize_user_id,
};

fn default_device_display_name() -> &'static str {
    if cfg!(target_os = "macos") {
        "Brisk macOS"
    } else if cfg!(target_os = "android") {
        "Brisk Android"
    } else if cfg!(target_os = "ios") {
        "Brisk iOS"
    } else if cfg!(target_os = "windows") {
        "Brisk Windows"
    } else {
        "Brisk"
    }
}

/// Normalizes a user-provided Matrix homeserver input into `(normalized_url, explicit_http)`.
///
/// - Bare domains like `example.org` automatically get `https://` (`explicit_http = false`).
/// - Explicit `http://` is preserved ONLY when typed explicitly (`explicit_http = true`).
/// - Unsupported schemes (e.g. `ftp://`, `javascript:`) and malformed hosts are rejected.
pub(crate) fn normalize_homeserver_input(raw: &str) -> Result<(String, bool)> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("Invalid URL: server address cannot be empty"));
    }
    if trimmed.chars().any(|c| c.is_whitespace()) {
        return Err(anyhow!("Invalid URL: server address contains whitespace"));
    }

    let (candidate, explicit_http) = if let Some(idx) = trimmed.find("://") {
        let scheme = trimmed[..idx].to_ascii_lowercase();
        let rest = &trimmed[idx + 3..];
        match scheme.as_str() {
            "https" => (format!("https://{rest}"), false),
            "http" => (format!("http://{rest}"), true),
            _ => {
                return Err(anyhow!(
                    "Invalid URL: unsupported scheme '{scheme}' (only https:// is supported)"
                ));
            }
        }
    } else {
        // Reject non-hierarchical schemes like `mailto:foo` or `javascript:alert(1)`
        // while allowing `host:port` (where the character after `:` is a digit) and IPv6 literals `[::1]`.
        if !trimmed.starts_with('[') {
            let before_slash = trimmed.split('/').next().unwrap_or(trimmed);
            if let Some(colon_idx) = before_slash.find(':') {
                let after_colon = &before_slash[colon_idx + 1..];
                let looks_like_port = !after_colon.is_empty()
                    && after_colon.chars().all(|c| c.is_ascii_digit());
                if !looks_like_port {
                    let scheme = &before_slash[..colon_idx];
                    return Err(anyhow!(
                        "Invalid URL: unsupported scheme '{scheme}' (only https:// is supported)"
                    ));
                }
            }
        }
        (format!("https://{trimmed}"), false)
    };

    let parsed = reqwest::Url::parse(&candidate)
        .map_err(|e| anyhow!("Invalid URL: {e}"))?;
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(anyhow!("Invalid URL: user info is not allowed in server URL"));
    }
    let host = parsed
        .host_str()
        .ok_or_else(|| anyhow!("Invalid URL: empty host"))?
        .to_ascii_lowercase();
    if host.is_empty() || host.starts_with('.') || host.ends_with('.') || host.contains("..") {
        return Err(anyhow!("Invalid URL: malformed host"));
    }
    let is_local_or_ip = host == "localhost"
        || host.parse::<std::net::IpAddr>().is_ok()
        || (host.starts_with('[') && host.ends_with(']'));
    if !is_local_or_ip && !host.contains('.') {
        return Err(anyhow!("Invalid URL: host must be a valid domain"));
    }

    let normalized = parsed.as_str().trim_end_matches('/').to_string();
    Ok((normalized, explicit_http))
}

/// Validates that a resolved homeserver URL (including after `.well-known` discovery)
/// did not silently downgrade an HTTPS input to plain HTTP.
pub(crate) fn validate_resolved_homeserver_url(
    resolved_url: &str,
    explicit_http: bool,
) -> Result<String> {
    let parsed = reqwest::Url::parse(resolved_url)
        .map_err(|e| anyhow!("Invalid URL: resolved homeserver URL is malformed: {e}"))?;
    match parsed.scheme() {
        "https" => {}
        "http" => {
            if !explicit_http {
                return Err(anyhow!(
                    "https_downgrade: server redirected to insecure HTTP"
                ));
            }
        }
        other => {
            return Err(anyhow!(
                "Invalid URL: unsupported resolved scheme '{other}'"
            ));
        }
    }
    Ok(parsed.as_str().trim_end_matches('/').to_string())
}

/// Builds a store-less ephemeral Matrix client using `.well-known/matrix/client`
/// and `/_matrix/client/versions` discovery for domain names, without writing any
/// SQLite files to disk and without ever silently downgrading HTTPS to HTTP.
///
/// For explicit loopback / literal IP addresses (e.g. `http://127.0.0.1:18008`),
/// connects directly via `.homeserver_url` so local servers advertising an
/// unroutable `server_name` in `.well-known` remain directly reachable.
pub(crate) async fn build_ephemeral_discovery_client(
    homeserver_input: &str,
) -> Result<(Client, String)> {
    let (normalized, explicit_http) = normalize_homeserver_input(homeserver_input)?;
    let parsed = reqwest::Url::parse(&normalized)
        .map_err(|e| anyhow!("Invalid URL: {e}"))?;
    let host = parsed.host_str().unwrap_or_default().to_ascii_lowercase();
    let is_local_or_ip = host == "localhost"
        || host.parse::<std::net::IpAddr>().is_ok()
        || (host.starts_with('[') && host.ends_with(']'));

    let http = build_http_client()?;
    let client = if is_local_or_ip {
        Client::builder()
            .homeserver_url(&normalized)
            .http_client(http)
            .build()
            .await
            .context("failed to connect to Matrix homeserver")?
    } else {
        Client::builder()
            .server_name_or_homeserver_url(&normalized)
            .http_client(http)
            .build()
            .await
            .context("failed to discover Matrix homeserver")?
    };
    let resolved = client.homeserver();
    let canonical_url = validate_resolved_homeserver_url(resolved.as_str(), explicit_http)?;
    Ok((client, canonical_url))
}

/// Sanitizes a canonical Matrix `user_id` into a filesystem-safe suffix matching
/// Dart's `userHint.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')`.
pub(crate) fn sanitize_user_id(user_id: &str) -> String {
    user_id
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect()
}

/// Computes the canonical per-account SQLite store directory for `user_id`
/// from the caller's hinted `store_path`.
///
/// - If `store_path` is a legacy `matrix_store` directory that already exists on disk
///   and belongs to `user_id` (or has no `.owner` marker yet), preserves `store_path`.
/// - If `store_path` is a `matrix_store` (owned by another user or not yet created)
///   or any `matrix_store_*` directory with a parent, computes
///   `<parent>/matrix_store_<sanitize_user_id(user_id)>`.
/// - Otherwise (custom test paths), returns `store_path` directly.
pub(crate) fn canonical_store_path_for_user(store_path: &str, user_id: &str) -> String {
    let path = Path::new(store_path);
    let Some(file_name) = path.file_name().and_then(|n| n.to_str()) else {
        return store_path.to_string();
    };
    let Some(parent) = path.parent() else {
        return store_path.to_string();
    };
    if parent.as_os_str().is_empty() {
        return store_path.to_string();
    }

    if file_name == "matrix_store" {
        if path.exists() {
            let owner = std::fs::read_to_string(path.join(".owner"))
                .ok()
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            if owner.is_none() || owner.as_deref() == Some(user_id) {
                return store_path.to_string();
            }
        }
        return parent
            .join(format!("matrix_store_{}", sanitize_user_id(user_id)))
            .to_string_lossy()
            .into_owned();
    }

    if file_name.starts_with("matrix_store_") {
        return parent
            .join(format!("matrix_store_{}", sanitize_user_id(user_id)))
            .to_string_lossy()
            .into_owned();
    }

    store_path.to_string()
}

/// Removes stale `matrix-sdk-*.sqlite3*` files inside a single account's store directory
/// after a fresh login/registration issued a new `device_id`. Never touches subdirectories
/// or other accounts' directories.
pub(crate) fn wipe_stale_sqlite_store_files(store_dir: &Path) -> Result<()> {
    if !store_dir.exists() {
        return Ok(());
    }
    let entries = std::fs::read_dir(store_dir)
        .with_context(|| format!("failed to read store directory {}", store_dir.display()))?;
    for entry in entries {
        let entry = entry?;
        let file_type = entry.file_type()?;
        if !file_type.is_file() {
            continue;
        }
        let name = entry.file_name();
        let Some(name_str) = name.to_str() else {
            continue;
        };
        if name_str.starts_with("matrix-sdk-") && name_str.contains(".sqlite3") {
            match std::fs::remove_file(entry.path()) {
                Ok(()) => {}
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                Err(e) => {
                    return Err(e).with_context(|| {
                        format!("failed to remove stale SQLite store file {}", entry.path().display())
                    });
                }
            }
        }
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn finalize_fresh_login_session(
    resolved_homeserver_url: &str,
    canonical_store_path: &str,
    store_passphrase: &str,
    user_id: OwnedUserId,
    device_id: OwnedDeviceId,
    access_token: String,
    refresh_token: Option<String>,
    server_name: String,
) -> Result<()> {
    let user_id_str = user_id.to_string();

    // Evict any existing in-memory slot for this exact user_id (leaves all other accounts intact).
    crate::search_index::evict_memory_index(&user_id_str);
    if let Some(old_client) = engine::remove_account_client(&user_id_str)? {
        super::send_queue::abort_all_pending_and_disable(&old_client).await;
        drop(old_client);
    }

    // Safely wipe leftover SQLite files ONLY AFTER auth succeeded, so fresh password login
    // with a brand-new device_id never hits CryptoStoreError::MismatchedAccount.
    let store_dir = Path::new(canonical_store_path);
    wipe_stale_sqlite_store_files(store_dir)?;
    std::fs::create_dir_all(store_dir).context("failed to create per-account store directory")?;
    let _ = std::fs::write(store_dir.join(".owner"), &user_id_str);

    let persistent_client =
        build_client(resolved_homeserver_url, canonical_store_path, store_passphrase).await?;
    let matrix_session = MatrixSession {
        meta: SessionMeta { user_id, device_id },
        tokens: SessionTokens {
            access_token,
            refresh_token,
        },
    };
    persistent_client
        .restore_session(matrix_session)
        .await
        .context("failed to initialize persistent Matrix session")?;

    super::saved_messages::clear_cached_room_id(&user_id_str);
    crate::cache::apply_policy_for_client(&persistent_client, canonical_store_path).await;
    super::send_queue::activate_client_send_queue(&persistent_client).await;
    engine::set_client(
        persistent_client,
        server_name,
        canonical_store_path.to_string(),
    )?;
    Ok(())
}

pub(crate) async fn login_password(
    homeserver_url: String,
    username: String,
    password: String,
    store_path: String,
    store_passphrase: String,
) -> Result<SessionDto> {
    let (ephemeral_client, resolved_homeserver_url) =
        build_ephemeral_discovery_client(&homeserver_url).await?;

    let response = ephemeral_client
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name(default_device_display_name())
        .send()
        .await
        .context("Matrix login failed")?;

    let user_id_str = response.user_id.to_string();
    let device_id_str = response.device_id.to_string();
    let server_name = response.user_id.server_name().to_string();
    let access_token = response.access_token;
    let refresh_token = response.refresh_token;

    drop(ephemeral_client);

    let canonical_store_path = canonical_store_path_for_user(&store_path, &user_id_str);
    finalize_fresh_login_session(
        &resolved_homeserver_url,
        &canonical_store_path,
        &store_passphrase,
        response.user_id,
        response.device_id,
        access_token.clone(),
        refresh_token.clone(),
        server_name.clone(),
    )
    .await?;

    Ok(SessionDto {
        user_id: user_id_str,
        device_id: device_id_str,
        homeserver_url: resolved_homeserver_url,
        server_name,
        access_token,
        refresh_token,
    })
}

pub(crate) async fn register_account(
    homeserver_url: String,
    username: String,
    password: String,
    registration_token: Option<String>,
    store_path: String,
    store_passphrase: String,
) -> Result<SessionDto> {
    let (ephemeral_client, resolved_homeserver_url) =
        build_ephemeral_discovery_client(&homeserver_url).await?;

    let mut req = RegistrationRequest::new();
    req.username = Some(username.trim().to_string());
    req.password = Some(password);
    req.initial_device_display_name = Some(default_device_display_name().to_string());

    let clean_token = registration_token
        .map(|t| t.trim().to_string())
        .filter(|t| !t.is_empty());

    let response = match ephemeral_client.matrix_auth().register(req.clone()).await {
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
                ephemeral_client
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

    let user_id_str = response.user_id.to_string();
    let device_id_str = device_id.to_string();
    let server_name = response.user_id.server_name().to_string();
    let refresh_token = response.refresh_token;

    drop(ephemeral_client);

    let canonical_store_path = canonical_store_path_for_user(&store_path, &user_id_str);
    finalize_fresh_login_session(
        &resolved_homeserver_url,
        &canonical_store_path,
        &store_passphrase,
        response.user_id,
        device_id,
        access_token.clone(),
        refresh_token.clone(),
        server_name.clone(),
    )
    .await?;

    Ok(SessionDto {
        user_id: user_id_str,
        device_id: device_id_str,
        homeserver_url: resolved_homeserver_url,
        server_name,
        access_token,
        refresh_token,
    })
}

/// Changes the active account's Matrix password via raw ruma `change_password::v3::Request`
/// so `logout_devices` is respected explicitly (unlike `client.account().change_password()`,
/// which hardcodes `logout_devices: true`).
///
/// Never logs passwords or session tokens.
pub(crate) async fn change_password(
    current_password: String,
    new_password: String,
    logout_devices: bool,
) -> Result<()> {
    if current_password.is_empty() {
        return Err(anyhow!("M_FORBIDDEN: current password cannot be empty"));
    }
    if new_password.is_empty() {
        return Err(anyhow!("M_WEAK_PASSWORD: new password cannot be empty"));
    }

    let (client, _) = engine::current_client()?;
    let user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Matrix client is missing user_id"))?
        .to_owned();

    let mut req = ChangePasswordRequest::new(new_password.clone());
    req.logout_devices = logout_devices;
    req.auth = None;

    match client.send(req).await {
        Ok(_) => Ok(()),
        Err(err) => {
            if let Some(uiaa_info) = err.as_uiaa_response() {
                let supports_password = uiaa_info.flows.is_empty()
                    || uiaa_info.flows.iter().any(|flow| {
                        flow.stages
                            .iter()
                            .any(|stage| matches!(stage, uiaa::AuthType::Password))
                    });
                if !supports_password {
                    return Err(anyhow!(
                        "M_UNRECOGNIZED: server does not support password UIAA flow for password change"
                    ));
                }

                let mut pw_auth = uiaa::Password::new(
                    uiaa::UserIdentifier::Matrix(uiaa::MatrixUserIdentifier::new(
                        user_id.to_string(),
                    )),
                    current_password,
                );
                pw_auth.session = uiaa_info.session.clone();

                let mut auth_req = ChangePasswordRequest::new(new_password);
                auth_req.logout_devices = logout_devices;
                auth_req.auth = Some(uiaa::AuthData::Password(pw_auth));

                client.send(auth_req).await.map_err(|auth_err| {
                    if let Some(second_uiaa) = auth_err.as_uiaa_response() {
                        if let Some(ref api_err) = second_uiaa.auth_error {
                            let code = match api_err.kind {
                                matrix_sdk::ruma::api::error::ErrorKind::Forbidden => "M_FORBIDDEN",
                                matrix_sdk::ruma::api::error::ErrorKind::WeakPassword => {
                                    "M_WEAK_PASSWORD"
                                }
                                matrix_sdk::ruma::api::error::ErrorKind::LimitExceeded { .. } => {
                                    "M_LIMIT_EXCEEDED"
                                }
                                _ => "",
                            };
                            if !code.is_empty() {
                                return anyhow!("Password change failed ({code}): {}", api_err.message);
                            }
                            return anyhow!(
                                "Password change failed ({:?}): {}",
                                api_err.kind,
                                api_err.message
                            );
                        }
                        return anyhow!("M_FORBIDDEN: invalid password");
                    }
                    anyhow::Error::new(auth_err).context("Matrix password change failed")
                })?;
                Ok(())
            } else {
                Err(err).context("Matrix password change failed")
            }
        }
    }
}

pub(crate) fn active_user_id() -> Option<String> {
    engine::active_user_id()
}

pub(crate) fn activate_account(user_id: String) -> Result<bool> {
    engine::activate_account(&user_id)
}

pub(crate) async fn restore_session(
    session: SessionDto,
    store_path: String,
    store_passphrase: String,
) -> Result<()> {
    if engine::try_reuse_client(&session.user_id, &session.access_token, &session.server_name)? {
        if let Ok((client, _)) = engine::current_client() {
            super::send_queue::activate_client_send_queue(&client).await;
        }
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

    crate::cache::apply_policy_for_client(&client, &store_path).await;
    super::send_queue::activate_client_send_queue(&client).await;
    engine::set_client(client, session.server_name, store_path)?;
    Ok(())
}

pub(crate) async fn get_my_profile() -> Result<MyProfileDto> {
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

pub(crate) async fn set_my_display_name(display_name: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let trimmed = display_name.trim();
    client
        .account()
        .set_display_name(if trimmed.is_empty() { None } else { Some(trimmed) })
        .await
        .context("failed to update display name")?;
    Ok(())
}

pub(crate) async fn set_my_avatar(file_path: String, mime_type: String) -> Result<String> {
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

pub(crate) async fn remove_my_avatar() -> Result<()> {
    let (client, _) = engine::current_client()?;
    client
        .account()
        .set_avatar_url(None)
        .await
        .context("failed to remove profile avatar")?;
    Ok(())
}

pub(crate) async fn logout() -> Result<()> {
    if let Some(client) = engine::take_client()? {
        if let Some(uid) = client.user_id() {
            super::saved_messages::clear_cached_room_id(uid.as_str());
            let _ = crate::search_index::clear_index_for_client(&client, uid.as_str(), None).await;
            crate::search_index::evict_memory_index(uid.as_str());
        }
        super::send_queue::abort_all_pending_and_disable(&client).await;
        let _ = client.matrix_auth().logout().await;
    }
    Ok(())
}

pub(crate) async fn search_users(query: String, limit: u32) -> Result<Vec<UserDirectoryEntryDto>> {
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

pub(crate) async fn get_user_profile(user_id: String) -> Result<UserProfileDto> {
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

pub(crate) async fn get_ignored_users() -> Result<Vec<String>> {
    use matrix_sdk::ruma::events::ignored_user_list::IgnoredUserListEventContent;

    let (client, _) = engine::current_client()?;
    let maybe_raw = client
        .account()
        .account_data::<IgnoredUserListEventContent>()
        .await
        .context("failed to load ignored user list")?;
    let mut users: Vec<String> = match maybe_raw {
        Some(raw) => raw
            .deserialize()
            .context("failed to deserialize ignored user list")?
            .ignored_users
            .keys()
            .map(|u| u.to_string())
            .collect(),
        None => Vec::new(),
    };
    users.sort();
    users.dedup();
    Ok(users)
}

pub(crate) async fn ignore_user(user_id: String) -> Result<()> {
    let (client, server_name) = engine::current_client()?;
    let target = normalize_user_id(&user_id, &server_name)?;
    client
        .account()
        .ignore_user(&target)
        .await
        .context("failed to ignore user")?;
    Ok(())
}

pub(crate) async fn unignore_user(user_id: String) -> Result<()> {
    let (client, server_name) = engine::current_client()?;
    let target = normalize_user_id(&user_id, &server_name)?;
    client
        .account()
        .unignore_user(&target)
        .await
        .context("failed to unignore user")?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn unique_temp_dir(label: &str) -> std::path::PathBuf {
        let ns = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "brisk_auth_unit_{label}_{}_{}",
            std::process::id(),
            ns
        ));
        std::fs::create_dir_all(&dir).expect("create temp dir");
        dir
    }

    #[test]
    fn normalize_homeserver_input_handles_bare_https_explicit_http_and_rejects_bad_schemes() {
        assert_eq!(
            normalize_homeserver_input("example.org").unwrap(),
            ("https://example.org".to_string(), false)
        );
        assert_eq!(
            normalize_homeserver_input("  HTTPS://Example.ORG/  ").unwrap(),
            ("https://example.org".to_string(), false)
        );
        assert_eq!(
            normalize_homeserver_input("matrix.example.org:8448/").unwrap(),
            ("https://matrix.example.org:8448".to_string(), false)
        );
        assert_eq!(
            normalize_homeserver_input("http://127.0.0.1:18008").unwrap(),
            ("http://127.0.0.1:18008".to_string(), true)
        );
        assert_eq!(
            normalize_homeserver_input("HTTP://127.0.0.1:18008/").unwrap(),
            ("http://127.0.0.1:18008".to_string(), true)
        );

        // Unsupported schemes and malformed inputs must be rejected.
        assert!(normalize_homeserver_input("").is_err());
        assert!(normalize_homeserver_input("   ").is_err());
        assert!(normalize_homeserver_input("ftp://example.org").is_err());
        assert!(normalize_homeserver_input("ws://example.org").is_err());
        assert!(normalize_homeserver_input("javascript:alert(1)").is_err());
        assert!(normalize_homeserver_input("brisk ir").is_err());
        assert!(normalize_homeserver_input("user:pass@example.org").is_err());
        assert!(normalize_homeserver_input("singlelabel").is_err());
    }

    #[test]
    fn validate_resolved_homeserver_url_blocks_well_known_https_to_http_downgrade() {
        assert_eq!(
            validate_resolved_homeserver_url("https://matrix.example.org/", false).unwrap(),
            "https://matrix.example.org"
        );

        let downgrade = validate_resolved_homeserver_url("http://matrix.example.org/", false)
            .expect_err("HTTPS input downgraded to HTTP via .well-known must fail");
        assert!(
            downgrade
                .to_string()
                .contains("https_downgrade: server redirected to insecure HTTP"),
            "unexpected error: {downgrade}"
        );

        // Explicit http:// (e.g. local dev / throwaway server) is allowed.
        assert_eq!(
            validate_resolved_homeserver_url("http://127.0.0.1:18008/", true).unwrap(),
            "http://127.0.0.1:18008"
        );
        assert_eq!(
            validate_resolved_homeserver_url("https://127.0.0.1:18448/", true).unwrap(),
            "https://127.0.0.1:18448"
        );
    }

    #[test]
    fn canonical_store_path_matches_dart_naming_and_protects_other_accounts() {
        let base = unique_temp_dir("store_naming");
        let expected_user2 = base
            .join("matrix_store__user2_example_org")
            .to_string_lossy()
            .into_owned();

        // Uppercase username hint, empty host hint, and delegated host hint all map to canonical user_id.
        let uppercase_hint = base.join("matrix_store__User2_example_org");
        assert_eq!(
            canonical_store_path_for_user(
                uppercase_hint.to_str().unwrap(),
                "@user2:example.org"
            ),
            expected_user2
        );
        let empty_host_hint = base.join("matrix_store__user2_");
        assert_eq!(
            canonical_store_path_for_user(
                empty_host_hint.to_str().unwrap(),
                "@user2:example.org"
            ),
            expected_user2
        );
        let delegated_hint = base.join("matrix_store__user2_matrix_example_org");
        assert_eq!(
            canonical_store_path_for_user(
                delegated_hint.to_str().unwrap(),
                "@user2:example.org"
            ),
            expected_user2
        );

        // Legacy `matrix_store` owned by user1 stays user1's, never hijacked by user2.
        let legacy = base.join("matrix_store");
        std::fs::create_dir_all(&legacy).unwrap();
        std::fs::write(legacy.join(".owner"), "@user1:example.org").unwrap();
        assert_eq!(
            canonical_store_path_for_user(legacy.to_str().unwrap(), "@user1:example.org"),
            legacy.to_string_lossy()
        );
        assert_eq!(
            canonical_store_path_for_user(legacy.to_str().unwrap(), "@user2:example.org"),
            expected_user2
        );

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn relogin_over_stale_sqlite_store_succeeds_without_mismatched_account() {
        let base = unique_temp_dir("stale_relogin");
        let user1_dir = base.join("matrix_store__user1_example_org");
        let user2_dir = base.join("matrix_store__user2_example_org");
        std::fs::create_dir_all(&user1_dir).unwrap();
        std::fs::create_dir_all(&user2_dir).unwrap();

        // Plant a sentinel SQLite file for user1 to prove cleanup never touches sibling accounts.
        let user1_sentinel = user1_dir.join("matrix-sdk-crypto.sqlite3");
        std::fs::write(&user1_sentinel, b"user1-db").unwrap();

        let passphrase = "unit-test-passphrase";
        let user2_id: OwnedUserId = "@user2:example.org".parse().unwrap();

        // 1. Seed a real SQLite crypto store for user2 with OLD_DEVICE.
        {
            let old_client = build_client(
                "https://example.org",
                user2_dir.to_str().unwrap(),
                passphrase,
            )
            .await
            .expect("build old client");
            old_client
                .restore_session(MatrixSession {
                    meta: SessionMeta {
                        user_id: user2_id.clone(),
                        device_id: "OLD_DEVICE_001".into(),
                    },
                    tokens: SessionTokens {
                        access_token: "tok_old".to_string(),
                        refresh_token: None,
                    },
                })
                .await
                .expect("restore old session");
        }

        // Confirm the old naive path DOES fail with MismatchedAccount when a new device_id arrives.
        {
            let naive_client = build_client(
                "https://example.org",
                user2_dir.to_str().unwrap(),
                passphrase,
            )
            .await
            .expect("build naive client");
            let err = naive_client
                .restore_session(MatrixSession {
                    meta: SessionMeta {
                        user_id: user2_id.clone(),
                        device_id: "NEW_DEVICE_002".into(),
                    },
                    tokens: SessionTokens {
                        access_token: "tok_new".to_string(),
                        refresh_token: None,
                    },
                })
                .await
                .expect_err("stale SQLite store must reject mismatched device_id before cleanup");
            let msg = format!("{err:#}");
            assert!(
                msg.contains("doesn't match") || msg.contains("MismatchedAccount") || msg.contains("account"),
                "expected mismatched account error, got: {msg}"
            );
        }

        // 2. Now run our fixed finalize_fresh_login_session on the exact same directory with NEW_DEVICE.
        finalize_fresh_login_session(
            "https://example.org",
            user2_dir.to_str().unwrap(),
            passphrase,
            user2_id.clone(),
            "NEW_DEVICE_002".into(),
            "tok_new".to_string(),
            None,
            "example.org".to_string(),
        )
        .await
        .expect("re-login over stale SQLite store must succeed cleanly");

        // Verify .owner marker written and user1's sibling directory untouched.
        assert_eq!(
            std::fs::read_to_string(user2_dir.join(".owner")).unwrap().trim(),
            "@user2:example.org"
        );
        assert!(
            user1_sentinel.exists(),
            "sibling account SQLite store must never be touched"
        );

        // Clean up ENGINE slot for test hygiene.
        let _ = engine::remove_account_client("@user2:example.org");
        let _ = std::fs::remove_dir_all(&base);
    }
}
