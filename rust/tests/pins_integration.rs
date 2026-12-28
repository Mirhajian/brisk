//! Integration tests for BUG-011 Matrix `m.tag` (`m.favourite`) room pinning
//! against local throwaway Conduit 0.10.12 (`127.0.0.1:18008`) and Tuwunel 2.1.1
//! (`127.0.0.1:18009`).
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.

use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::Client;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::OwnedUserId;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::tag::{TagInfo, TagName};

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
    let dir = std::env::temp_dir().join(format!("brisk_pins_int_{label}_{}", unique_suffix()));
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
    req.initial_device_display_name = Some("Brisk Pin Test".to_string());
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
async fn pins_01_m_favourite_tag_round_trips_pin_order_and_unpin() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let dir = make_temp_dir("alice");
    let pw = format!("pw_{suffix}");

    let client = build_sqlite_client(&url, &dir, "pin-pass-1").await?;
    let _uid = register_user(&client, &format!("pina_{suffix}"), &pw).await?;

    let mut req = CreateRoomRequest::new();
    req.preset = Some(RoomPreset::PrivateChat);
    req.name = Some(format!("PinRoom-{suffix}"));
    let resp = client.create_room(req).await.context("create room")?;
    let room_id = resp.room_id().to_owned();

    client.sync_once(SyncSettings::default()).await?;
    let room = client
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("room missing after sync"))?;

    // Initially unpinned.
    let initial = room.tags().await?;
    assert!(
        initial
            .as_ref()
            .is_none_or(|t| !t.contains_key(&TagName::Favorite)),
        "new room must start unpinned"
    );

    // Set m.favourite with order 0.25.
    let mut info = TagInfo::new();
    info.order = Some(0.25);
    room.set_tag(TagName::Favorite, info).await?;
    client.sync_once(SyncSettings::default()).await?;

    let pinned_tags = room.tags().await?.ok_or_else(|| anyhow!("missing tags after pin"))?;
    let fav = pinned_tags
        .get(&TagName::Favorite)
        .ok_or_else(|| anyhow!("missing m.favourite tag"))?;
    assert_eq!(fav.order, Some(0.25));

    // Remove m.favourite tag.
    room.remove_tag(TagName::Favorite).await?;
    client.sync_once(SyncSettings::default()).await?;

    let after_tags = room.tags().await?;
    assert!(
        after_tags
            .as_ref()
            .is_none_or(|t| !t.contains_key(&TagName::Favorite)),
        "room must be unpinned after remove_tag"
    );

    let _ = std::fs::remove_dir_all(&dir);
    Ok(())
}
