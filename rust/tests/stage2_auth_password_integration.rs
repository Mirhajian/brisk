//! Stage 2 integration tests for:
//! - Item 1: Second-account login with leftover/stale SQLite store (before/after
//!   proof of `CryptoStoreError::MismatchedAccount` fix + strict two-account isolation)
//! - Item 8: `change_password` with `logout_devices = false` and `logout_devices = true`,
//!   verifying E2EE history and server key backup remain intact afterward.
//!
//! Run against local throwaway Conduit 0.10.12 (`http://127.0.0.1:18008`) and
//! Tuwunel 2.1.1 (`http://127.0.0.1:18009`):
//! ```
//! BRISK_STAGE2_SERVER_URL=http://127.0.0.1:18008 \
//!   cargo test --test stage2_auth_password_integration -- --ignored --nocapture --test-threads=1
//! ```

use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use brisk_matrix_core::api::matrix_api;
use matrix_sdk::Client;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::api::client::account::whoami::v3::Request as WhoAmIRequest;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::{MessageType, RoomMessageEventContent};
use matrix_sdk::ruma::events::{AnySyncMessageLikeEvent, AnySyncTimelineEvent, EmptyStateKey, InitialStateEvent};
use once_cell::sync::Lazy;
use tokio::sync::Mutex;

static ENGINE_TEST_LOCK: Lazy<Mutex<()>> = Lazy::new(|| Mutex::new(()));

fn server_url() -> String {
    std::env::var("BRISK_STAGE2_SERVER_URL")
        .or_else(|_| std::env::var("BRISK_SQ_SERVER_URL"))
        .unwrap_or_else(|_| "http://127.0.0.1:18008".to_string())
}

fn unique_suffix() -> String {
    let ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    format!("{}_{}", std::process::id(), ns)
}

fn make_temp_dir(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("brisk_s2_int_{label}_{}", unique_suffix()));
    std::fs::create_dir_all(&dir).expect("create temp dir");
    dir
}

fn sanitize_user_id_for_store(user_id: &str) -> String {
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

async fn build_raw_sqlite_client(url: &str, store_path: &Path, passphrase: &str) -> Result<Client> {
    Client::builder()
        .homeserver_url(url)
        .sqlite_store(store_path, Some(passphrase))
        .build()
        .await
        .context("build raw sqlite client")
}

async fn raw_register_user(url: &str, username: &str, password: &str) -> Result<String> {
    use matrix_sdk::ruma::api::client::account::register::v3::Request as RegisterRequest;
    use matrix_sdk::ruma::api::client::uiaa;

    let client = Client::builder().homeserver_url(url).build().await?;
    let mut req = RegisterRequest::new();
    req.username = Some(username.to_string());
    req.password = Some(password.to_string());
    req.initial_device_display_name = Some("Brisk S2 Seed".to_string());
    let resp = match client.matrix_auth().register(req.clone()).await {
        Ok(r) => r,
        Err(err) => {
            let uiaa_info = err
                .as_uiaa_response()
                .ok_or_else(|| anyhow!("registration failed: {err}"))?;
            let mut dummy = uiaa::Dummy::new();
            dummy.session = uiaa_info.session.clone();
            req.auth = Some(uiaa::AuthData::Dummy(dummy));
            client
                .matrix_auth()
                .register(req)
                .await
                .context("UIAA dummy register failed")?
        }
    };
    Ok(resp.user_id.to_string())
}

async fn raw_login_client(
    url: &str,
    username: &str,
    password: &str,
    store_dir: Option<(&Path, &str)>,
) -> Result<Client> {
    let builder = Client::builder().homeserver_url(url);
    let client = if let Some((dir, pass)) = store_dir {
        builder.sqlite_store(dir, Some(pass)).build().await?
    } else {
        builder.build().await?
    };
    client
        .matrix_auth()
        .login_username(username, password)
        .initial_device_display_name("Brisk S2 Peer Device")
        .send()
        .await
        .context("raw login failed")?;
    Ok(client)
}

async fn sync_client_until_room(client: &Client, room_id: &matrix_sdk::ruma::RoomId) -> Result<()> {
    for _ in 0..20 {
        let _ = client.sync_once(SyncSettings::default()).await?;
        if client.get_room(room_id).is_some() {
            return Ok(());
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    Err(anyhow!("room {room_id} did not appear in sync"))
}

async fn wait_for_device_a_message(room_id: &str, expected_body: &str) -> Result<Vec<matrix_api::ChatMessageDto>> {
    let mut last_msgs = Vec::new();
    for _ in 0..60 {
        let msgs = matrix_api::load_messages(room_id.to_string(), 50).await?;
        if msgs.iter().any(|m| m.body == expected_body) {
            return Ok(msgs);
        }
        last_msgs = msgs;
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    let bodies: Vec<&str> = last_msgs.iter().map(|m| m.body.as_str()).collect();
    Err(anyhow!(
        "Device A never saw decrypted message `{expected_body}` in room {room_id}; loaded bodies: {bodies:?}"
    ))
}

async fn fetch_decrypted_room_bodies(
    client: &Client,
    room_id: &matrix_sdk::ruma::RoomId,
) -> Result<Vec<String>> {
    let room = client
        .get_room(room_id)
        .ok_or_else(|| anyhow!("missing room {room_id}"))?;
    let mut opts = matrix_sdk::room::MessagesOptions::backward();
    opts.limit = matrix_sdk::ruma::UInt::from(50u32);
    let msgs = room.messages(opts).await.context("load room messages")?;
    let mut bodies = Vec::new();
    for timeline_ev in msgs.chunk {
        if let Ok(AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(ev))) =
            timeline_ev.raw().deserialize()
        {
            if let Some(orig) = ev.as_original() {
                if let MessageType::Text(t) = &orig.content.msgtype {
                    bodies.push(t.body.clone());
                }
            }
        }
    }
    Ok(bodies)
}

#[tokio::test]
#[ignore = "requires local throwaway Conduit/Tuwunel server at BRISK_STAGE2_SERVER_URL"]
async fn stage2_01_second_account_login_over_stale_store_and_account_isolation() -> Result<()> {
    let _guard = ENGINE_TEST_LOCK.lock().await;
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let root = make_temp_dir("acct2");
    let pass = "stage2-store-passphrase".to_string();

    let u1_name = format!("s2acct1_{suffix}");
    let u2_name = format!("s2acct2_{suffix}");
    let pw1 = format!("Pass1_{suffix}!");
    let pw2 = format!("Pass2_{suffix}!");

    // 1. Register & activate Account 1 via Brisk API.
    let u1_hint = root
        .join(format!("matrix_store__s2acct1_{suffix}"))
        .to_string_lossy()
        .into_owned();
    let s1 = matrix_api::register_account(
        url.clone(),
        u1_name.clone(),
        pw1.clone(),
        None,
        u1_hint,
        pass.clone(),
    )
    .await
    .context("register Account 1")?;
    assert_eq!(matrix_api::active_user_id().as_deref(), Some(s1.user_id.as_str()));

    let r1_id = matrix_api::create_group(
        format!("Account1 Only {suffix}"),
        None,
        false,
        vec![],
    )
    .await?;

    // 2. Pre-create Account 2 on the server AND plant a stale SQLite store on disk
    //    at Account 2's canonical store directory (simulating leftover store from a
    //    prior login/sign-out/failed attempt with an old device_id).
    let u2_id = raw_register_user(&url, &u2_name, &pw2).await?;
    let u2_canonical_dir = root.join(format!("matrix_store_{}", sanitize_user_id_for_store(&u2_id)));
    std::fs::create_dir_all(&u2_canonical_dir)?;
    {
        let stale_client = raw_login_client(&url, &u2_name, &pw2, Some((&u2_canonical_dir, &pass))).await?;
        let _ = stale_client.sync_once(SyncSettings::default()).await?;
    }

    // 3. BEFORE-FIX PROOF: Opening SQLite BEFORE login_username on that leftover store
    //    fails with CryptoStoreError::MismatchedAccount ("account doesn't match").
    {
        let naive_client = build_raw_sqlite_client(&url, &u2_canonical_dir, &pass).await?;
        let err = naive_client
            .matrix_auth()
            .login_username(&u2_name, &pw2)
            .send()
            .await
            .expect_err("BEFORE-FIX: naive login onto stale SQLite store must fail");
        let msg = format!("{err:#}");
        assert!(
            msg.contains("doesn't match") || msg.contains("MismatchedAccount") || msg.contains("account"),
            "expected MismatchedAccount failure on naive path, got: {msg}"
        );
    }

    // 4. AFTER-FIX PROOF: Calling Brisk's fixed login_password for Account 2
    //    (even with an uppercase/mismatched pre-login store hint!) succeeds cleanly,
    //    writes canonical store + .owner, and never breaks Account 1.
    let u2_bad_hint = root
        .join(format!("matrix_store__S2ACCT2_{suffix}_wronghost"))
        .to_string_lossy()
        .into_owned();
    let s2 = matrix_api::login_password(
        url.clone(),
        u2_name.clone(),
        pw2.clone(),
        u2_bad_hint,
        pass.clone(),
    )
    .await
    .context("AFTER-FIX: second-account login over stale store must succeed")?;
    assert_eq!(s2.user_id, u2_id);
    assert_eq!(s2.homeserver_url, url.trim_end_matches('/'));
    assert_eq!(matrix_api::active_user_id().as_deref(), Some(s2.user_id.as_str()));
    assert_eq!(
        std::fs::read_to_string(u2_canonical_dir.join(".owner"))?.trim(),
        s2.user_id
    );

    let r2_id = matrix_api::create_group(
        format!("Account2 Only {suffix}"),
        None,
        false,
        vec![],
    )
    .await?;

    // 5. Verify strict Account 1 <-> Account 2 switching & zero cross-account data leak.
    assert!(matrix_api::activate_account(s1.user_id.clone())?);
    assert_eq!(matrix_api::active_user_id().as_deref(), Some(s1.user_id.as_str()));
    let s1_rooms = matrix_api::load_rooms().await?;
    assert!(
        s1_rooms.iter().any(|r| r.id == r1_id),
        "Account 1 must still have its own room"
    );
    assert!(
        !s1_rooms.iter().any(|r| r.id == r2_id),
        "Account 1 must NOT see Account 2's room"
    );

    assert!(matrix_api::activate_account(s2.user_id.clone())?);
    assert_eq!(matrix_api::active_user_id().as_deref(), Some(s2.user_id.as_str()));
    let s2_rooms = matrix_api::load_rooms().await?;
    assert!(
        s2_rooms.iter().any(|r| r.id == r2_id),
        "Account 2 must have its own room"
    );
    assert!(
        !s2_rooms.iter().any(|r| r.id == r1_id),
        "Account 2 must NOT see Account 1's room"
    );

    // Clean up engine slots + temp files.
    let _ = matrix_api::close_account_client(s1.user_id).await;
    let _ = matrix_api::close_account_client(s2.user_id).await;
    let _ = std::fs::remove_dir_all(&root);
    Ok(())
}

#[tokio::test]
#[ignore = "requires local throwaway Conduit/Tuwunel server at BRISK_STAGE2_SERVER_URL"]
async fn stage2_02_change_password_keep_devices_preserves_e2ee_and_backup() -> Result<()> {
    let _guard = ENGINE_TEST_LOCK.lock().await;
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let root = make_temp_dir("pw_keep");
    let pass = "stage2-pw-keep-pass".to_string();
    let username = format!("s2pwkeep_{suffix}");
    let old_pw = format!("OldPass_{suffix}!1");
    let new_pw = format!("NewPass_{suffix}!2");

    // 1. Register Device A via Brisk API.
    let dev_a_dir = root.join("matrix_store_dev_a");
    let s_a = matrix_api::register_account(
        url.clone(),
        username.clone(),
        old_pw.clone(),
        None,
        dev_a_dir.to_string_lossy().into_owned(),
        pass.clone(),
    )
    .await?;

    // 2. Sign in Device B (separate client) before password change.
    let dev_b_dir = root.join("dev_b");
    let dev_b = raw_login_client(&url, &username, &old_pw, Some((&dev_b_dir, &pass))).await?;
    dev_b.send(WhoAmIRequest::new()).await.context("Device B initial whoami")?;

    // 3. On Device A, create an encrypted room, enable key backup, and send M_BEFORE.
    let room_id_str = matrix_api::create_group(
        format!("E2EE Keep {suffix}"),
        None,
        true,
        vec![],
    )
    .await?;
    let m_before = format!("SECRET_BEFORE_PW_CHANGE_{suffix}");
    let _ = matrix_api::send_text_message(room_id_str.clone(), m_before.clone()).await?;
    let _ = wait_for_device_a_message(&room_id_str, &m_before).await?;
    let recovery_key = matrix_api::enable_key_backup(None)
        .await
        .context("enable key backup before password change")?;
    assert!(!recovery_key.trim().is_empty());
    // Allow key backup upload to settle.
    tokio::time::sleep(Duration::from_millis(1200)).await;

    // 4. Wrong current password must fail cleanly.
    let wrong_err = matrix_api::change_password(
        "WrongPassword_123!".to_string(),
        new_pw.clone(),
        false,
    )
    .await
    .expect_err("wrong current password must fail");
    let wrong_msg = format!("{wrong_err:#}").to_lowercase();
    assert!(
        wrong_msg.contains("m_forbidden")
            || wrong_msg.contains("forbidden")
            || wrong_msg.contains("invalid password")
            || wrong_msg.contains("password change failed"),
        "expected auth error for wrong current password, got: {wrong_msg}"
    );

    // 5. Change password with logout_devices = false.
    matrix_api::change_password(old_pw.clone(), new_pw.clone(), false)
        .await
        .context("change_password(logout_devices=false) failed")?;

    // 6. Device B MUST remain logged in!
    dev_b
        .send(WhoAmIRequest::new())
        .await
        .context("Device B must stay signed in when logout_devices=false")?;

    // 7. Old password must fail; new password must succeed!
    assert!(
        raw_login_client(&url, &username, &old_pw, None).await.is_err(),
        "old password must no longer work"
    );
    let dev_c_dir = root.join("dev_c");
    let dev_c = raw_login_client(&url, &username, &new_pw, Some((&dev_c_dir, &pass)))
        .await
        .context("new password login must work")?;

    // 8. Device A still decrypts M_BEFORE, can send M_AFTER, and backup stays enabled.
    let m_after = format!("SECRET_AFTER_PW_CHANGE_{suffix}");
    let _ = matrix_api::send_text_message(room_id_str.clone(), m_after.clone()).await?;
    let a_msgs = wait_for_device_a_message(&room_id_str, &m_after).await?;
    tokio::time::sleep(Duration::from_millis(1200)).await;

    let enc = matrix_api::get_encryption_status().await?;
    assert!(
        enc.backup_exists_on_server,
        "server key backup must still exist after password change"
    );
    assert!(
        a_msgs.iter().any(|m| m.body == m_before),
        "Device A must still decrypt M_BEFORE after password change"
    );
    assert!(
        a_msgs.iter().any(|m| m.body == m_after),
        "Device A must decrypt M_AFTER after password change"
    );

    // 9. Device C (logged in with new password) restores key backup with original recovery key
    //    and decrypts encrypted history!
    let room_id: matrix_sdk::ruma::OwnedRoomId = room_id_str.parse()?;
    sync_client_until_room(&dev_c, &room_id).await?;
    dev_c
        .encryption()
        .recovery()
        .recover(&recovery_key)
        .await
        .context("Device C must restore key backup after password change")?;
    let _ = dev_c
        .encryption()
        .backups()
        .download_room_keys_for_room(&room_id)
        .await;
    let c_bodies = fetch_decrypted_room_bodies(&dev_c, &room_id).await?;
    assert!(
        c_bodies.iter().any(|b| b == &m_before),
        "Device C must decrypt M_BEFORE from key backup; got {c_bodies:?}"
    );
    assert!(
        c_bodies.iter().any(|b| b == &m_after),
        "Device C must decrypt M_AFTER from key backup; got {c_bodies:?}"
    );

    let _ = matrix_api::close_account_client(s_a.user_id).await;
    let _ = std::fs::remove_dir_all(&root);
    Ok(())
}

#[tokio::test]
#[ignore = "requires local throwaway Conduit/Tuwunel server at BRISK_STAGE2_SERVER_URL"]
async fn stage2_03_change_password_logout_devices_revokes_other_and_preserves_e2ee() -> Result<()> {
    let _guard = ENGINE_TEST_LOCK.lock().await;
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let root = make_temp_dir("pw_logout");
    let pass = "stage2-pw-logout-pass".to_string();
    let username = format!("s2pwout_{suffix}");
    let old_pw = format!("OldOut_{suffix}!1");
    let new_pw = format!("NewOut_{suffix}!2");

    // 1. Register Device A via Brisk API.
    let dev_a_dir = root.join("matrix_store_dev_a");
    let s_a = matrix_api::register_account(
        url.clone(),
        username.clone(),
        old_pw.clone(),
        None,
        dev_a_dir.to_string_lossy().into_owned(),
        pass.clone(),
    )
    .await?;

    // 2. Sign in Device B (separate client) and verify it is active.
    let dev_b_dir = root.join("dev_b");
    let dev_b = raw_login_client(&url, &username, &old_pw, Some((&dev_b_dir, &pass))).await?;
    dev_b.send(WhoAmIRequest::new()).await.context("Device B initial whoami")?;

    // 3. Create encrypted room, enable key backup, send M_BEFORE.
    let room_id_str = matrix_api::create_group(
        format!("E2EE Logout {suffix}"),
        None,
        true,
        vec![],
    )
    .await?;
    let m_before = format!("SECRET_BEFORE_LOGOUT_OTHERS_{suffix}");
    let _ = matrix_api::send_text_message(room_id_str.clone(), m_before.clone()).await?;
    let _ = wait_for_device_a_message(&room_id_str, &m_before).await?;
    let recovery_key = matrix_api::enable_key_backup(None).await?;
    assert!(!recovery_key.trim().is_empty());
    tokio::time::sleep(Duration::from_millis(1200)).await;

    // 4. Change password with logout_devices = true.
    matrix_api::change_password(old_pw.clone(), new_pw.clone(), true)
        .await
        .context("change_password(logout_devices=true) failed")?;

    // 5. Device B MUST be revoked!
    assert!(
        dev_b.send(WhoAmIRequest::new()).await.is_err(),
        "Device B access token must be revoked when logout_devices=true"
    );

    // 6. Device A MUST stay signed in, keep its encrypted room readable & writable,
    //    and keep its server key backup intact!
    let m_after = format!("SECRET_AFTER_LOGOUT_OTHERS_{suffix}");
    let _ = matrix_api::send_text_message(room_id_str.clone(), m_after.clone()).await?;
    let a_msgs = wait_for_device_a_message(&room_id_str, &m_after).await?;
    tokio::time::sleep(Duration::from_millis(1200)).await;

    let enc = matrix_api::get_encryption_status().await?;
    assert!(
        enc.backup_exists_on_server,
        "server key backup must remain intact when logout_devices=true"
    );
    assert!(
        a_msgs.iter().any(|m| m.body == m_before),
        "Device A must still decrypt M_BEFORE when logout_devices=true"
    );
    assert!(
        a_msgs.iter().any(|m| m.body == m_after),
        "Device A must decrypt M_AFTER when logout_devices=true"
    );

    // 7. Old password fails, new password works, and backup restores cleanly.
    assert!(raw_login_client(&url, &username, &old_pw, None).await.is_err());
    let dev_c_dir = root.join("dev_c");
    let dev_c = raw_login_client(&url, &username, &new_pw, Some((&dev_c_dir, &pass)))
        .await
        .context("new password login must succeed")?;
    let room_id: matrix_sdk::ruma::OwnedRoomId = room_id_str.parse()?;
    sync_client_until_room(&dev_c, &room_id).await?;
    dev_c.encryption().recovery().recover(&recovery_key).await?;
    let _ = dev_c
        .encryption()
        .backups()
        .download_room_keys_for_room(&room_id)
        .await;
    let c_bodies = fetch_decrypted_room_bodies(&dev_c, &room_id).await?;
    assert!(c_bodies.iter().any(|b| b == &m_before));
    assert!(c_bodies.iter().any(|b| b == &m_after));

    // Also verify a fresh E2EE room creation using matrix-sdk still works after password change.
    let mut create_req = CreateRoomRequest::new();
    create_req.preset = Some(RoomPreset::PrivateChat);
    create_req.initial_state = vec![
        InitialStateEvent::new(
            EmptyStateKey,
            RoomEncryptionEventContent::with_recommended_defaults(),
        )
        .to_raw_any(),
    ];
    let r_new = dev_c.create_room(create_req).await?;
    r_new
        .send(RoomMessageEventContent::text_plain("post-pw-new-room"))
        .await?;

    let _ = matrix_api::close_account_client(s_a.user_id).await;
    let _ = std::fs::remove_dir_all(&root);
    Ok(())
}
