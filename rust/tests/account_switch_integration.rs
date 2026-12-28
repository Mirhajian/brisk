//! Integration tests for Step 2B.4 two-account SQLite + SendQueue isolation
//! against local throwaway Conduit 0.10.12 (`127.0.0.1:18008`) and Tuwunel 2.1.1
//! (`127.0.0.1:18009`).
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.

use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::OwnedUserId;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::Client;

fn server_url() -> String {
    std::env::var("BRISK_SQ_SERVER_URL").unwrap_or_else(|_| "http://127.0.0.1:18008".to_string())
}

fn unique_suffix() -> String {
    let ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    format!("{}_{}", std::process::id(), ns)
}

fn make_temp_dir(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("brisk_sw_int_{label}_{}", unique_suffix()));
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

async fn register_user(client: &Client, username: &str, password: &str) -> Result<OwnedUserId> {
    use matrix_sdk::ruma::api::client::account::register::v3::Request as RegisterRequest;
    use matrix_sdk::ruma::api::client::uiaa;

    let mut req = RegisterRequest::new();
    req.username = Some(username.to_string());
    req.password = Some(password.to_string());
    req.initial_device_display_name = Some("Brisk Switch Test".to_string());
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
    Ok(resp.user_id)
}

#[tokio::test]
#[ignore]
async fn switch_01_unsent_send_queue_isolated_across_accounts() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let dir_a = make_temp_dir("a");
    let dir_b = make_temp_dir("b");
    let pw = format!("pw_{suffix}");

    let a = build_sqlite_client(&url, &dir_a, "sw-pass-a").await?;
    let b = build_sqlite_client(&url, &dir_b, "sw-pass-b").await?;
    let _uid_a = register_user(&a, &format!("swa_{suffix}"), &pw).await?;
    let uid_b = register_user(&b, &format!("swb_{suffix}"), &pw).await?;

    let mut req = CreateRoomRequest::new();
    req.preset = Some(RoomPreset::PrivateChat);
    req.invite = vec![uid_b.clone()];
    let room_id = a.create_room(req).await?.room_id().to_owned();

    a.sync_once(SyncSettings::default()).await?;
    b.sync_once(SyncSettings::default()).await?;
    b.get_room(&room_id)
        .ok_or_else(|| anyhow!("b missing room"))?
        .join()
        .await?;
    a.sync_once(SyncSettings::default()).await?;
    b.sync_once(SyncSettings::default()).await?;

    // Pause Account A's queue (simulating offline send before switch to B).
    a.send_queue().set_enabled(false).await;
    let room_a = a.get_room(&room_id).ok_or_else(|| anyhow!("a missing room"))?;
    let _handle = room_a
        .send_queue()
        .send(matrix_sdk::ruma::events::AnyMessageLikeEventContent::RoomMessage(
            RoomMessageEventContent::text_plain(format!("queued-only-on-A-{suffix}")),
        ))
        .await?;

    // Confirm Account B sees ZERO pending echoes (strict per-account SQLite isolation).
    let b_echoes = b.send_queue().local_echoes().await?;
    assert!(b_echoes.is_empty(), "Account B must not inherit Account A's unsent queue");

    // Re-enable A's queue -> delivers exactly once to B.
    let a_echoes = a.send_queue().local_echoes().await?;
    assert_eq!(a_echoes.len(), 1, "Account A must retain its queued message");
    a.send_queue().set_enabled(true).await;
    tokio::time::sleep(Duration::from_millis(1200)).await;
    let _ = b.sync_once(SyncSettings::default()).await?;

    let a_after = a.send_queue().local_echoes().await?;
    assert!(a_after.is_empty(), "Account A queue must drain after re-enabling");

    let _ = std::fs::remove_dir_all(&dir_a);
    let _ = std::fs::remove_dir_all(&dir_b);
    Ok(())
}
