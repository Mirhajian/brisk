//! Integration tests for Step 2B.3 typing & presence probe against local
//! throwaway Conduit 0.10.12 (`127.0.0.1:18008`) and Tuwunel 2.1.1
//! (`127.0.0.1:18009`).
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::api::client::presence::get_presence;
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::typing::SyncTypingEvent;
use matrix_sdk::ruma::OwnedUserId;
use matrix_sdk::{Client, Room};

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
    let dir = std::env::temp_dir().join(format!("brisk_pt_int_{label}_{}", unique_suffix()));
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
    req.initial_device_display_name = Some("Brisk PT Test".to_string());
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
async fn pt_01_typing_start_stop_round_trip_and_presence_probe() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let alice_dir = make_temp_dir("alice");
    let bob_dir = make_temp_dir("bob");
    let pw = format!("pw_{suffix}");

    let alice = build_sqlite_client(&url, &alice_dir, "pt-pass-1").await?;
    let bob = build_sqlite_client(&url, &bob_dir, "pt-pass-1").await?;
    let alice_uid = register_user(&alice, &format!("pta_{suffix}"), &pw).await?;
    let bob_uid = register_user(&bob, &format!("ptb_{suffix}"), &pw).await?;

    let mut req = CreateRoomRequest::new();
    req.preset = Some(RoomPreset::PrivateChat);
    req.invite = vec![bob_uid.clone()];
    let resp = alice.create_room(req).await?;
    let room_id = resp.room_id().to_owned();

    alice.sync_once(SyncSettings::default()).await?;
    bob.sync_once(SyncSettings::default()).await?;
    bob.get_room(&room_id)
        .ok_or_else(|| anyhow!("bob missing room"))?
        .join()
        .await?;
    let a_room: Room = alice.get_room(&room_id).ok_or_else(|| anyhow!("alice missing room"))?;

    let seen_typing: Arc<Mutex<Vec<Vec<String>>>> = Arc::new(Mutex::new(Vec::new()));
    let seen_clone = seen_typing.clone();
    bob.add_event_handler(move |ev: SyncTypingEvent, _room: Room| {
        let seen_clone = seen_clone.clone();
        async move {
            let ids = ev.content.user_ids.into_iter().map(|u| u.to_string()).collect();
            seen_clone.lock().unwrap().push(ids);
        }
    });

    let bob_sync = bob.sync_once(SyncSettings::default()).await?;
    a_room.typing_notice(true).await?;
    let bob_sync2 = bob
        .sync_once(SyncSettings::default().token(bob_sync.next_batch))
        .await?;
    a_room.typing_notice(false).await?;
    let _ = bob
        .sync_once(SyncSettings::default().token(bob_sync2.next_batch))
        .await?;

    let events = seen_typing.lock().unwrap().clone();
    assert!(
        events.iter().any(|ids| ids.contains(&alice_uid.to_string())),
        "expected bob to receive alice typing=true, got {events:?}"
    );
    assert!(
        events.last().is_some_and(|ids| !ids.contains(&alice_uid.to_string())),
        "expected bob to receive alice typing=false stop, got {events:?}"
    );

    // Honest presence probe (never fail if server disables local presence).
    match alice.send(get_presence::v3::Request::new(bob_uid.clone())).await {
        Ok(res) => println!(
            "PT_PRESENCE_SUPPORTED=true presence={:?} currently_active={:?}",
            res.presence, res.currently_active
        ),
        Err(err) => println!("PT_PRESENCE_SUPPORTED=false err={err}"),
    }

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    Ok(())
}
