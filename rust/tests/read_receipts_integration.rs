//! Integration tests for BUG-004 event-order read receipts against local
//! throwaway Conduit 0.10.12 (`127.0.0.1:18008`) and Tuwunel 2.1.1
//! (`127.0.0.1:18009`).
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::config::SyncSettings;
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::api::client::receipt::create_receipt::v3::ReceiptType;
use matrix_sdk::ruma::events::receipt::ReceiptThread;
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::ruma::events::{AnySyncTimelineEvent, InitialStateEvent};
use matrix_sdk::ruma::{OwnedRoomId, OwnedUserId, UInt};
use matrix_sdk::{Client, Room};
use matrix_sdk_ui::timeline::TimelineBuilder;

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
    let dir = std::env::temp_dir().join(format!("brisk_rr_int_{label}_{}", unique_suffix()));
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
    req.initial_device_display_name = Some("Brisk RR Test".to_string());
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

async fn create_encrypted_room_and_join(
    creator: &Client,
    invitee: &Client,
    invitee_uid: &OwnedUserId,
) -> Result<(OwnedRoomId, Room, Room)> {
    use matrix_sdk::ruma::api::client::room::create_room::v3::{
        Request as CreateRoomRequest, RoomPreset,
    };

    let mut req = CreateRoomRequest::new();
    req.preset = Some(RoomPreset::PrivateChat);
    req.invite = vec![invitee_uid.clone()];
    req.initial_state = vec![
        InitialStateEvent::with_empty_state_key(
            RoomEncryptionEventContent::with_recommended_defaults(),
        )
        .to_raw_any(),
    ];
    let resp = creator.create_room(req).await.context("create encrypted room")?;
    let room_id = resp.room_id().to_owned();

    creator.sync_once(SyncSettings::default()).await?;
    invitee.sync_once(SyncSettings::default()).await?;
    invitee
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("invitee missing room"))?
        .join()
        .await?;
    creator.sync_once(SyncSettings::default()).await?;
    invitee.sync_once(SyncSettings::default()).await?;

    let c_room = creator.get_room(&room_id).ok_or_else(|| anyhow!("creator room missing"))?;
    let i_room = invitee.get_room(&room_id).ok_or_else(|| anyhow!("invitee room missing"))?;
    Ok((room_id, c_room, i_room))
}

fn is_read_by_order(ordered_ids: &[String], read_ids: &HashSet<String>, target_id: &str) -> bool {
    let pos: HashMap<&str, usize> = ordered_ids
        .iter()
        .enumerate()
        .map(|(i, id)| (id.as_str(), i))
        .collect();
    let max_read = read_ids.iter().filter_map(|id| pos.get(id.as_str()).copied()).max();
    read_ids.contains(target_id)
        || matches!((pos.get(target_id), max_read), (Some(&p), Some(mr)) if p <= mr)
}

#[tokio::test]
#[ignore]
async fn rr_01_read_receipt_marks_only_m1_not_m2_even_when_receipt_ts_is_later() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let alice_dir = make_temp_dir("alice");
    let bob_dir = make_temp_dir("bob");
    let pw = format!("pw_{suffix}");

    let alice = build_sqlite_client(&url, &alice_dir, "rr-pass-1").await?;
    let bob = build_sqlite_client(&url, &bob_dir, "rr-pass-1").await?;
    let _alice_uid = register_user(&alice, &format!("rra_{suffix}"), &pw).await?;
    let bob_uid = register_user(&bob, &format!("rrb_{suffix}"), &pw).await?;

    let (_room_id, a_room, b_room) = create_encrypted_room_and_join(&alice, &bob, &bob_uid).await?;

    let m1 = a_room
        .send(RoomMessageEventContent::text_plain(format!("M1-{suffix}")))
        .await?
        .response
        .event_id;
    tokio::time::sleep(Duration::from_millis(50)).await;
    let m2 = a_room
        .send(RoomMessageEventContent::text_plain(format!("M2-{suffix}")))
        .await?
        .response
        .event_id;

    // Sleep so Bob's receipt.ts on M1 is strictly AFTER M2's origin_server_ts!
    tokio::time::sleep(Duration::from_millis(1200)).await;
    bob.sync_once(SyncSettings::default()).await?;
    b_room
        .send_single_receipt(ReceiptType::Read, ReceiptThread::Unthreaded, m1.clone())
        .await?;
    alice.sync_once(SyncSettings::default()).await?;

    let (ev_id, receipt) = a_room
        .load_user_receipt(
            matrix_sdk::ruma::events::receipt::ReceiptType::Read,
            &ReceiptThread::Unthreaded,
            &bob_uid,
        )
        .await?
        .ok_or_else(|| anyhow!("expected Bob's read receipt"))?;
    let read_ids: HashSet<String> = [ev_id.to_string()].into_iter().collect();
    assert_eq!(ev_id, m1, "receipt must target M1");
    println!("RR_RECEIPT_TARGET={ev_id} RECEIPT_TS={:?}", receipt.ts);

    // Collect legacy room.messages order (newest->oldest reversed).
    let mut opts = MessagesOptions::backward();
    opts.limit = UInt::from(50u32);
    let resp = a_room.messages(opts).await?;
    let mut legacy_order: Vec<String> = resp
        .chunk
        .iter()
        .filter_map(|e| e.raw().deserialize().ok())
        .map(|d| AnySyncTimelineEvent::from(d).event_id().to_string())
        .collect();
    legacy_order.reverse();

    assert!(is_read_by_order(&legacy_order, &read_ids, m1.as_str()));
    assert!(!is_read_by_order(&legacy_order, &read_ids, m2.as_str()));

    // Verify matrix-sdk-ui Timeline chronological order too.
    let tl = TimelineBuilder::new(&a_room).build().await?;
    let _ = tl.paginate_backwards(50).await;
    let items = tl.items().await;
    let sdk_order: Vec<String> = items
        .iter()
        .filter_map(|it| it.as_event().and_then(|e| e.event_id()).map(|id| id.to_string()))
        .collect();
    assert!(is_read_by_order(&sdk_order, &read_ids, m1.as_str()));
    assert!(!is_read_by_order(&sdk_order, &read_ids, m2.as_str()));

    // Now Bob reads M2 -> BOTH M1 and M2 must be read.
    b_room
        .send_single_receipt(ReceiptType::Read, ReceiptThread::Unthreaded, m2.clone())
        .await?;
    alice.sync_once(SyncSettings::default()).await?;
    let (ev_id2, _) = a_room
        .load_user_receipt(
            matrix_sdk::ruma::events::receipt::ReceiptType::Read,
            &ReceiptThread::Unthreaded,
            &bob_uid,
        )
        .await?
        .ok_or_else(|| anyhow!("expected Bob's M2 receipt"))?;
    let read_ids2: HashSet<String> = [ev_id2.to_string()].into_iter().collect();
    assert!(is_read_by_order(&legacy_order, &read_ids2, m1.as_str()));
    assert!(is_read_by_order(&legacy_order, &read_ids2, m2.as_str()));
    assert!(is_read_by_order(&sdk_order, &read_ids2, m1.as_str()));
    assert!(is_read_by_order(&sdk_order, &read_ids2, m2.as_str()));

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    Ok(())
}
