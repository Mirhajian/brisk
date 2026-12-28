//! Integration test verifying `Recovery::reset_key()` rotates the secret
//! storage recovery key **without** deleting or recreating the server key
//! backup, against a local throwaway Conduit 0.10.12 server.
//!
//! Marked `#[ignore]` so regular `cargo test` runs without Docker.

use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::Client;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::room::message::{MessageType, RoomMessageEventContent};
use matrix_sdk::ruma::events::AnySyncMessageLikeEvent;
use matrix_sdk::ruma::events::EmptyStateKey;
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::InitialStateEvent;
use matrix_sdk::ruma::events::AnySyncTimelineEvent;

fn server_url() -> String {
    std::env::var("BRISK_RECOVERY_TEST_URL")
        .unwrap_or_else(|_| "http://127.0.0.1:18018".to_string())
}

fn unique_suffix() -> String {
    let ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    format!("{}_{}", std::process::id(), ns)
}

fn make_temp_dir(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("brisk_rot_int_{label}_{}", unique_suffix()));
    std::fs::create_dir_all(&dir).expect("create temp dir");
    dir
}

async fn wait_for_server(url: &str) -> Result<()> {
    let http = reqwest::Client::builder()
        .timeout(Duration::from_secs(2))
        .build()?;
    let target = format!("{}/_matrix/client/versions", url.trim_end_matches('/'));
    for _ in 0..60 {
        if let Ok(resp) = http.get(&target).send().await {
            if resp.status().is_success() {
                return Ok(());
            }
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    Err(anyhow!("server did not become ready at {target}"))
}

async fn build_sqlite_client(url: &str, store_path: &Path, passphrase: &str) -> Result<Client> {
    Client::builder()
        .homeserver_url(url)
        .sqlite_store(store_path, Some(passphrase))
        .build()
        .await
        .context("build sqlite client")
}

async fn fetch_backup_version(url: &str, access_token: &str) -> Result<String> {
    let http = reqwest::Client::new();
    let endpoint = format!(
        "{}/_matrix/client/v3/room_keys/version",
        url.trim_end_matches('/')
    );
    let resp = http
        .get(&endpoint)
        .bearer_auth(access_token)
        .send()
        .await
        .context("GET room_keys/version")?;
    let status = resp.status();
    let body = resp.text().await?;
    if !status.is_success() {
        return Err(anyhow!("room_keys/version failed ({status}): {body}"));
    }
    let val: serde_json::Value = serde_json::from_str(&body)?;
    val.get("version")
        .and_then(|v| v.as_str())
        .map(|s| s.to_string())
        .ok_or_else(|| anyhow!("missing version in room_keys/version response: {body}"))
}

async fn sync_until_room_visible(client: &Client, room_id: &matrix_sdk::ruma::RoomId) -> Result<()> {
    for _ in 0..20 {
        let _ = client.sync_once(SyncSettings::default()).await?;
        if client.get_room(room_id).is_some() {
            return Ok(());
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    Err(anyhow!("room {room_id} did not appear in sync"))
}

#[tokio::test]
#[ignore = "requires local throwaway Conduit server at BRISK_RECOVERY_TEST_URL"]
async fn recovery_key_rotation_preserves_backup_and_restores_old_and_new_messages() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let username = format!("rot_{suffix}");
    let password = format!("pw_{suffix}");

    let dir_a = make_temp_dir("dev_a");
    let dir_b = make_temp_dir("dev_b");

    // 1. Device A: register throwaway user, bootstrap cross-signing, create encrypted room.
    let client_a = build_sqlite_client(&url, &dir_a, "pass_a").await?;
    let reg = matrix_sdk::ruma::api::client::account::register::v3::Request::new();
    let _ = reg; // using client_a.matrix_auth().register()
    let reg_req = {
        let mut r = matrix_sdk::ruma::api::client::account::register::v3::Request::new();
        r.username = Some(username.clone());
        r.password = Some(password.clone());
        r.auth = Some(matrix_sdk::ruma::api::client::uiaa::AuthData::Dummy(
            matrix_sdk::ruma::api::client::uiaa::Dummy::new(),
        ));
        r
    };
    let _ = client_a.matrix_auth().register(reg_req).await.context("register throwaway user")?;
    let token_a = client_a
        .session_tokens()
        .map(|t| t.access_token)
        .ok_or_else(|| anyhow!("missing access token on device A"))?;

    client_a.sync_once(SyncSettings::default()).await?;

    // Bootstrap cross-signing keys on Device A (using password UIAA if Conduit requests it).
    if let Err(_) = client_a.encryption().bootstrap_cross_signing(None).await {
        let user_id = client_a
            .user_id()
            .ok_or_else(|| anyhow!("missing user id on device A"))?;
        let mut pw_auth = matrix_sdk::ruma::api::client::uiaa::Password::new(
            matrix_sdk::ruma::api::client::uiaa::UserIdentifier::Matrix(
                matrix_sdk::ruma::api::client::uiaa::MatrixUserIdentifier::new(
                    user_id.to_string(),
                ),
            ),
            password.clone(),
        );
        pw_auth.session = None;
        client_a
            .encryption()
            .bootstrap_cross_signing(Some(matrix_sdk::ruma::api::client::uiaa::AuthData::Password(
                pw_auth,
            )))
            .await
            .context("bootstrap cross-signing on device A")?;
    }

    // Create an E2EE room on Device A and send OLD message M1.
    let mut create_req = CreateRoomRequest::new();
    create_req.preset = Some(RoomPreset::PrivateChat);
    create_req.name = Some("Rotation Test Room".to_string());
    create_req.initial_state = vec![
        InitialStateEvent::new(EmptyStateKey, RoomEncryptionEventContent::with_recommended_defaults())
            .to_raw_any(),
    ];
    let room_a = client_a.create_room(create_req).await.context("create e2ee room")?;
    let room_id = room_a.room_id().to_owned();
    sync_until_room_visible(&client_a, &room_id).await?;

    let m1_text = format!("OLD_SECRET_MSG_{suffix}");
    room_a
        .send(RoomMessageEventContent::text_plain(&m1_text))
        .await
        .context("send old message M1")?;

    // Enable recovery + key backup -> Key1, backup version V1.
    let key1 = client_a
        .encryption()
        .recovery()
        .enable()
        .wait_for_backups_to_upload()
        .await
        .context("enable initial recovery and backup")?;
    let _ = tokio::time::timeout(
        Duration::from_secs(15),
        client_a.encryption().backups().wait_for_steady_state(),
    )
    .await;

    let version_before = fetch_backup_version(&url, &token_a).await?;
    let cs_status = client_a.encryption().cross_signing_status().await;
    assert!(
        cs_status.as_ref().is_some_and(|s| s.is_complete()),
        "Device A must hold complete cross-signing keys before rotation"
    );
    assert!(
        client_a.encryption().backups().are_enabled().await,
        "Device A must have local backups enabled before rotation"
    );

    // 2. Rotate recovery key with Recovery::reset_key() -> Key2.
    let key2 = client_a
        .encryption()
        .recovery()
        .reset_key()
        .await
        .context("rotate recovery key")?;
    assert_ne!(key1, key2, "rotated recovery key must differ from old key");

    // Verify server backup version was NOT deleted or recreated.
    let version_after = fetch_backup_version(&url, &token_a).await?;
    assert_eq!(
        version_before, version_after,
        "server key backup version must remain unchanged across recovery key rotation"
    );

    // 3. Send NEW encrypted message M2 after rotation and wait for upload.
    let m2_text = format!("NEW_SECRET_MSG_{suffix}");
    room_a
        .send(RoomMessageEventContent::text_plain(&m2_text))
        .await
        .context("send new message M2")?;
    let _ = tokio::time::timeout(
        Duration::from_secs(15),
        client_a.encryption().backups().wait_for_steady_state(),
    )
    .await;

    // 4. Fresh Device B: log in, confirm Key1 is REJECTED and Key2 RESTORES M1 + M2.
    let client_b = build_sqlite_client(&url, &dir_b, "pass_b").await?;
    client_b
        .matrix_auth()
        .login_username(&username, &password)
        .send()
        .await
        .context("login fresh device B")?;
    sync_until_room_visible(&client_b, &room_id).await?;

    let old_attempt = client_b.encryption().recovery().recover(&key1).await;
    assert!(
        old_attempt.is_err(),
        "old recovery key Key1 MUST be rejected after rotation"
    );

    client_b
        .encryption()
        .recovery()
        .recover(&key2)
        .await
        .context("new recovery key Key2 MUST succeed")?;
    assert!(
        client_b.encryption().backups().are_enabled().await,
        "backups must be enabled on fresh Device B after recover(Key2)"
    );

    client_b
        .encryption()
        .backups()
        .download_room_keys_for_room(&room_id)
        .await
        .context("download room keys on Device B")?;

    let room_b = client_b
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("room missing on Device B"))?;
    let msgs = room_b
        .messages(matrix_sdk::room::MessagesOptions::backward())
        .await
        .context("fetch room messages on Device B")?;

    let mut saw_m1 = false;
    let mut saw_m2 = false;
    for event in msgs.chunk {
        if let Ok(AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(ev))) =
            event.raw().deserialize()
        {
            if let Some(orig) = ev.as_original() {
                if let MessageType::Text(t) = &orig.content.msgtype {
                    if t.body == m1_text {
                        saw_m1 = true;
                    }
                    if t.body == m2_text {
                        saw_m2 = true;
                    }
                }
            }
        }
    }

    let _ = std::fs::remove_dir_all(&dir_a);
    let _ = std::fs::remove_dir_all(&dir_b);

    assert!(saw_m1, "fresh Device B must decrypt OLD message M1 with Key2");
    assert!(saw_m2, "fresh Device B must decrypt NEW message M2 with Key2");
    Ok(())
}
