//! Integration tests for Stage 1 (Area A encrypted incoming/repeated calls +
//! Area E1 unread badge stuck on "." next to trailing m.call.* events +
//! cross-device read receipt sync) against local throwaway Conduit 0.10.12
//! (`127.0.0.1:18008`) and Tuwunel 2.1.1 (`127.0.0.1:18009`).
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::config::SyncSettings;
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::api::client::read_marker::set_read_marker::v3::Request as SetReadMarkerRequest;
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::ruma::events::{AnySyncTimelineEvent, InitialStateEvent};
use matrix_sdk::ruma::{OwnedEventId, OwnedRoomId, OwnedUserId, UInt};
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
    let dir = std::env::temp_dir().join(format!("brisk_s1_int_{label}_{}", unique_suffix()));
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
    req.initial_device_display_name = Some("Brisk S1 Dev1".to_string());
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

async fn login_second_device(client: &Client, username: &str, password: &str) -> Result<()> {
    client
        .matrix_auth()
        .login_username(username, password)
        .initial_device_display_name("Brisk S1 Dev2")
        .send()
        .await
        .context("login second device")?;
    Ok(())
}

async fn create_encrypted_dm(alice: &Client, bob_id: &OwnedUserId) -> Result<OwnedRoomId> {
    use matrix_sdk::ruma::api::client::room::create_room::v3::Request as CreateRoomRequest;
    let mut req = CreateRoomRequest::new();
    req.is_direct = true;
    req.invite = vec![bob_id.clone()];
    req.initial_state = vec![InitialStateEvent::with_empty_state_key(
        RoomEncryptionEventContent::with_recommended_defaults(),
    )
    .to_raw_any()];
    let room = alice.create_room(req).await.context("create encrypted dm")?;
    Ok(room.room_id().to_owned())
}

async fn sync_until(client: &Client, mut token: Option<String>, rounds: usize) -> Result<String> {
    let mut next = token.take();
    for _ in 0..rounds {
        let mut settings = SyncSettings::default().timeout(Duration::from_secs(0));
        if let Some(t) = next.take() {
            settings = settings.token(t);
        }
        let resp = client.sync_once(settings).await?;
        next = Some(resp.next_batch);
    }
    Ok(next.unwrap_or_default())
}

async fn resolve_latest_raw_event_id(room: &Room) -> Result<OwnedEventId> {
    let mut opts = MessagesOptions::backward();
    opts.limit = UInt::new(10).unwrap();
    let batch = room.messages(opts).await?;
    for ev in &batch.chunk {
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(ev.raw().json().get()) {
            if let Some(id_str) = v.get("event_id").and_then(|x| x.as_str()) {
                if let Ok(parsed) = id_str.parse::<OwnedEventId>() {
                    return Ok(parsed);
                }
            }
        }
    }
    Err(anyhow!("no timeline event id found"))
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore]
async fn stage1_encrypted_calls_repeated_and_unread_past_call_events_cross_device() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let alice_user = format!("s1_alice_{suffix}");
    let bob_user = format!("s1_bob_{suffix}");
    let pw = "throwaway-pass-123";

    let dir_a = make_temp_dir("alice");
    let dir_b1 = make_temp_dir("bob1");
    let dir_b2 = make_temp_dir("bob2");

    let alice = build_sqlite_client(&url, &dir_a, "p1").await?;
    let bob1 = build_sqlite_client(&url, &dir_b1, "p2").await?;
    let bob2 = build_sqlite_client(&url, &dir_b2, "p3").await?;

    let _alice_id = register_user(&alice, &alice_user, pw).await?;
    let bob_id = register_user(&bob1, &bob_user, pw).await?;
    login_second_device(&bob2, &bob_user, pw).await?;

    // Track decrypted m.call.* events observed by Bob Device 1.
    let seen_calls: Arc<Mutex<Vec<(String, String, Option<String>, Option<i64>)>>> =
        Arc::new(Mutex::new(Vec::new()));
    {
        let seen = seen_calls.clone();
        let my_uid = bob_id.to_string();
        bob1.add_event_handler(
            move |raw: matrix_sdk::ruma::serde::Raw<AnySyncTimelineEvent>, _room: Room| {
                let seen = seen.clone();
                let my_uid = my_uid.clone();
                async move {
                    if let Ok(v) = serde_json::from_str::<serde_json::Value>(raw.json().get()) {
                        let ev_type = v.get("type").and_then(|t| t.as_str()).unwrap_or_default();
                        let sender = v.get("sender").and_then(|s| s.as_str()).unwrap_or_default();
                        if ev_type.starts_with("m.call.") && sender != my_uid {
                            let call_id = v
                                .get("content")
                                .and_then(|c| c.get("call_id"))
                                .and_then(|c| c.as_str())
                                .unwrap_or_default()
                                .to_string();
                            let event_id = v
                                .get("event_id")
                                .and_then(|e| e.as_str())
                                .map(ToOwned::to_owned);
                            let ts = v.get("origin_server_ts").and_then(|t| t.as_i64());
                            seen.lock()
                                .unwrap()
                                .push((ev_type.to_string(), call_id, event_id, ts));
                        }
                    }
                }
            },
        );
    }

    let tok_a = sync_until(&alice, None, 1).await?;
    let mut tok_b1 = sync_until(&bob1, None, 1).await?;
    let mut tok_b2 = sync_until(&bob2, None, 1).await?;

    let room_id = create_encrypted_dm(&alice, &bob_id).await?;
    tok_b1 = sync_until(&bob1, Some(tok_b1), 1).await?;
    bob1.join_room_by_id(&room_id).await?;
    let _tok_a = sync_until(&alice, Some(tok_a), 2).await?;
    tok_b1 = sync_until(&bob1, Some(tok_b1), 2).await?;
    tok_b2 = sync_until(&bob2, Some(tok_b2), 2).await?;

    let alice_room = alice
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("alice missing room"))?;
    let bob1_room = bob1
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("bob1 missing room"))?;
    let bob2_room = bob2
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("bob2 missing room"))?;

    // Ensure Alice shares room keys before sending first encrypted call invite.
    alice_room.sync_members().await?;

    // 1. Alice sends "." message followed by FIRST encrypted call invite, hangup, and SECOND call invite.
    let dot_resp = alice_room
        .send(RoomMessageEventContent::text_plain("."))
        .await?;
    let dot_event_id = dot_resp.response.event_id;

    let invite1 = serde_json::json!({
        "call_id": "call-1",
        "party_id": "p-a1",
        "version": "1",
        "lifetime": 60000,
        "offer": {"type": "offer", "sdp": "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"}
    });
    alice_room.send_raw("m.call.invite", invite1).await?;

    let hangup1 = serde_json::json!({
        "call_id": "call-1",
        "party_id": "p-a1",
        "version": "1",
        "reason": "user_hangup"
    });
    alice_room.send_raw("m.call.hangup", hangup1).await?;

    let invite2 = serde_json::json!({
        "call_id": "call-2",
        "party_id": "p-a2",
        "version": "1",
        "lifetime": 60000,
        "offer": {"type": "offer", "sdp": "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"}
    });
    alice_room.send_raw("m.call.invite", invite2).await?;

    // Sync Bob1 and Bob2 to receive "." + call-1 invite/hangup + call-2 invite.
    tok_b1 = sync_until(&bob1, Some(tok_b1), 3).await?;
    tok_b2 = sync_until(&bob2, Some(tok_b2), 3).await?;

    // Verify Area A: Bob1 decrypted BOTH call-1 and call-2 invites with event_id + origin_server_ts.
    {
        let calls = seen_calls.lock().unwrap();
        let invites: Vec<_> = calls
            .iter()
            .filter(|(t, _, _, _)| t == "m.call.invite")
            .collect();
        assert!(
            invites.iter().any(|(_, cid, eid, ts)| cid == "call-1" && eid.is_some() && ts.is_some()),
            "first encrypted m.call.invite must arrive with event_id & ts; got: {calls:?}"
        );
        assert!(
            invites.iter().any(|(_, cid, eid, ts)| cid == "call-2" && eid.is_some() && ts.is_some()),
            "repeated encrypted m.call.invite must arrive with event_id & ts; got: {calls:?}"
        );
    }

    // Verify Area E1: Bob1 & Bob2 have unread notification_count >= 1 before marking read.
    let unread_b1_before = bob1_room.unread_notification_counts().notification_count;
    let unread_b2_before = bob2_room.unread_notification_counts().notification_count;
    assert!(
        unread_b1_before >= 1 && unread_b2_before >= 1,
        "expected unread >= 1 on both Bob devices before mark_read, got b1={unread_b1_before} b2={unread_b2_before}"
    );

    // Resolve the latest raw room event (must advance PAST dot_event_id to the trailing m.call.invite!).
    let latest_raw_id = resolve_latest_raw_event_id(&bob1_room).await?;
    assert_ne!(
        latest_raw_id, dot_event_id,
        "latest raw room event must be the trailing m.call.* event, not '.'"
    );

    // Send BOTH m.fully_read and m.read for latest_raw_id (matching timeline::mark_read).
    let mut rm_req = SetReadMarkerRequest::new(room_id.clone());
    rm_req.fully_read = Some(latest_raw_id.clone());
    rm_req.read_receipt = Some(latest_raw_id.clone());
    bob1.send(rm_req).await.context("set_read_marker")?;

    // Sync BOTH Bob1 and Bob2: unread badge must drop to 0 on BOTH devices!
    let _tok_b1 = sync_until(&bob1, Some(tok_b1), 3).await?;
    let _tok_b2 = sync_until(&bob2, Some(tok_b2), 3).await?;

    let unread_b1_after = bob1_room.unread_notification_counts().notification_count;
    let unread_b2_after = bob2_room.unread_notification_counts().notification_count;
    assert_eq!(
        unread_b1_after, 0,
        "Bob device 1 unread_count must drop to 0 after marking past call events"
    );
    assert_eq!(
        unread_b2_after, 0,
        "Bob device 2 unread_count must drop to 0 across devices via m.read + m.fully_read"
    );

    let _ = std::fs::remove_dir_all(&dir_a);
    let _ = std::fs::remove_dir_all(&dir_b1);
    let _ = std::fs::remove_dir_all(&dir_b2);
    Ok(())
}
