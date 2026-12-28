use anyhow::{Context, Result, anyhow};
use matrix_sdk::authentication::SessionTokens;
use matrix_sdk::authentication::matrix::MatrixSession;
use matrix_sdk::ruma::api::client::account::register::v3::Request as RegistrationRequest;
use matrix_sdk::ruma::api::client::uiaa;
use matrix_sdk::ruma::{OwnedDeviceId, OwnedUserId, UInt};
use matrix_sdk::SessionMeta;

use crate::engine;

use super::matrix_api::{
    MyProfileDto, SessionDto, UserDirectoryEntryDto, UserProfileDto, build_client,
    is_not_found_error, normalize_user_id,
};

pub(crate) async fn login_password(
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

    super::saved_messages::clear_cached_room_id(&dto.user_id);
    crate::cache::apply_policy_for_client(&client, &store_path).await;
    super::send_queue::activate_client_send_queue(&client).await;
    engine::set_client(client, server_name, store_path)?;
    Ok(dto)
}

pub(crate) async fn register_account(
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

    super::saved_messages::clear_cached_room_id(&dto.user_id);
    crate::cache::apply_policy_for_client(&client, &store_path).await;
    super::send_queue::activate_client_send_queue(&client).await;
    engine::set_client(client, server_name, store_path)?;
    Ok(dto)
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
