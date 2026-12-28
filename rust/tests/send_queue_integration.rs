//! Integration tests for `matrix-sdk::send_queue::SendQueue` against local
//! throwaway Conduit 0.10.12 (`127.0.0.1:18008`) and Tuwunel 2.1.1
//! (`127.0.0.1:18009`) servers.
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.
//! Run explicitly per server:
//!   BRISK_SQ_SERVER_URL=http://127.0.0.1:18008 \
//!   BRISK_SQ_CONTAINER=sq-conduit \
//!   cargo test --test send_queue_integration -- --ignored --nocapture --test-threads=1

use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::attachment::AttachmentConfig;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::{MessageType, RoomMessageEventContent};
use matrix_sdk::ruma::events::{AnySyncMessageLikeEvent, AnySyncTimelineEvent, InitialStateEvent};
use matrix_sdk::ruma::{OwnedRoomId, OwnedUserId, UInt};
use matrix_sdk::send_queue::{LocalEchoContent, RoomSendQueueUpdate};
use matrix_sdk::{Client, EncryptionState, Room};
use tokio::sync::broadcast;

fn server_url() -> String {
    std::env::var("BRISK_SQ_SERVER_URL").unwrap_or_else(|_| "http://127.0.0.1:18008".to_string())
}

fn container_name() -> String {
    std::env::var("BRISK_SQ_CONTAINER").unwrap_or_else(|_| "sq-conduit".to_string())
}

fn unique_suffix() -> String {
    let ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    format!("{}_{}", std::process::id(), ns)
}

fn make_temp_dir(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("brisk_sq_int_{label}_{}", unique_suffix()));
    std::fs::create_dir_all(&dir).expect("create temp dir");
    dir
}

fn docker_cmd(action: &str, name: &str) {
    let status = Command::new("docker")
        .args([action, name])
        .status()
        .expect("invoke docker");
    assert!(status.success(), "docker {action} {name} failed");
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
    let client = Client::builder()
        .homeserver_url(url)
        .sqlite_store(store_path, Some(passphrase))
        .build()
        .await
        .context("build sqlite client")?;
    Ok(client)
}

async fn register_user(client: &Client, username: &str, password: &str) -> Result<OwnedUserId> {
    use matrix_sdk::ruma::api::client::account::register::v3::Request as RegisterRequest;
    use matrix_sdk::ruma::api::client::uiaa;

    let mut req = RegisterRequest::new();
    req.username = Some(username.to_string());
    req.password = Some(password.to_string());
    req.initial_device_display_name = Some("Brisk SQ Test".to_string());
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
    let created = creator.create_room(req).await?;
    let room_id = created.room_id().to_owned();

    // Sync invitee and join.
    invitee
        .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
        .await?;
    let inv_room = invitee
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("invitee did not receive invite for {room_id}"))?;
    inv_room.join().await?;

    // Sync both so Megolm encryption state is fully known.
    creator
        .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
        .await?;
    invitee
        .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
        .await?;

    let c_room = creator
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("creator missing room"))?;
    let i_room = invitee
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("invitee missing room"))?;
    assert_eq!(
        c_room.latest_encryption_state().await?,
        EncryptionState::Encrypted
    );
    assert_eq!(
        i_room.latest_encryption_state().await?,
        EncryptionState::Encrypted
    );
    Ok((room_id, c_room, i_room))
}

async fn collect_decrypted_texts(room: &Room, needle: &str) -> Result<usize> {
    let mut opts = MessagesOptions::backward();
    opts.limit = UInt::from(50u32);
    let resp = room.messages(opts).await?;
    let mut hits = 0usize;
    for ev in resp.chunk {
        if let Ok(AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(msg))) =
            ev.raw().deserialize().map(Into::into)
        {
            if let Some(orig) = msg.as_original() {
                if orig.content.body() == needle {
                    hits += 1;
                }
            }
        }
    }
    Ok(hits)
}

async fn wait_for_queue_drain(client: &Client, timeout: Duration) -> Result<()> {
    let deadline = tokio::time::Instant::now() + timeout;
    loop {
        let pending = client.send_queue().local_echoes().await?;
        let count: usize = pending.values().map(|v| v.len()).sum();
        if count == 0 {
            return Ok(());
        }
        if tokio::time::Instant::now() >= deadline {
            return Err(anyhow!("send queue did not drain (remaining={count})"));
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
}

async fn fetch_raw_messages_json(
    url: &str,
    access_token: &str,
    room_id: &OwnedRoomId,
) -> Result<serde_json::Value> {
    let http = reqwest::Client::new();
    let encoded_rid = room_id.as_str().replace('!', "%21").replace(':', "%3A");
    let target = format!(
        "{}/_matrix/client/v3/rooms/{}/messages?dir=b&limit=20",
        url.trim_end_matches('/'),
        encoded_rid
    );
    let resp = http
        .get(target)
        .bearer_auth(access_token)
        .send()
        .await?
        .error_for_status()?;
    let body = resp.text().await?;
    Ok(serde_json::from_str(&body)?)
}

#[tokio::test]
#[ignore]
async fn sq_01_02_encrypted_invariant_and_offline_restart_delivery() -> Result<()> {
    let url = server_url();
    let cname = container_name();
    wait_for_server(&url).await?;
    let sfx = unique_suffix();

    let alice_dir = make_temp_dir("alice_12");
    let bob_dir = make_temp_dir("bob_12");
    let pass = "test-passphrase-123";

    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let alice_uid = register_user(&alice, &format!("a12_{sfx}"), "pw123456").await?;
    let alice_session = alice.matrix_auth().session().unwrap().clone();
    let alice_tok = alice_session.tokens.access_token.clone();

    let bob = build_sqlite_client(&url, &bob_dir, pass).await?;
    let bob_uid = register_user(&bob, &format!("b12_{sfx}"), "pw123456").await?;

    let (room_id, a_room, b_room) = create_encrypted_room_and_join(&alice, &bob, &bob_uid).await?;

    // (1) Encrypted room invariant: raw event MUST be m.room.encrypted, never plaintext.
    let secret_body = format!("top-secret-check1-{sfx}");
    alice.send_queue().set_enabled(true).await;
    a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&secret_body).into())
        .await?;
    wait_for_queue_drain(&alice, Duration::from_secs(15)).await?;

    let raw_json = fetch_raw_messages_json(&url, &alice_tok, &room_id).await?;
    let raw_str = raw_json.to_string();
    assert!(
        !raw_str.contains(&secret_body),
        "plaintext leaked in raw /messages!"
    );
    assert!(raw_str.contains("m.room.encrypted"));

    bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
        .await?;
    assert_eq!(collect_decrypted_texts(&b_room, &secret_body).await?, 1);

    // (2) Offline send (docker stop) + drop Client + restart + reconnect delivery.
    let offline_body = format!("offline-restart-{sfx}");
    docker_cmd("stop", &cname);
    alice.send_queue().set_enabled(false).await;
    a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&offline_body).into())
        .await?;
    let echoes = alice.send_queue().local_echoes().await?;
    assert_eq!(echoes.get(&room_id).map(|v| v.len()).unwrap_or(0), 1);

    // Simulate app exit by dropping alice Client.
    drop(a_room);
    drop(alice);
    tokio::time::sleep(Duration::from_millis(200)).await;

    docker_cmd("start", &cname);
    wait_for_server(&url).await?;

    let alice2 = build_sqlite_client(&url, &alice_dir, pass).await?;
    alice2.restore_session(alice_session).await?;
    let before = alice2.send_queue().local_echoes().await?;
    assert_eq!(before.get(&room_id).map(|v| v.len()).unwrap_or(0), 1);
    alice2.send_queue().enable_upload_progress(true);
    alice2.send_queue().set_enabled(true).await;
    alice2
        .send_queue()
        .respawn_tasks_for_rooms_with_unsent_requests()
        .await;
    wait_for_queue_drain(&alice2, Duration::from_secs(20)).await?;

    let mut bob_hits = 0usize;
    for _ in 0..10 {
        bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        bob_hits = collect_decrypted_texts(&b_room, &offline_body).await?;
        if bob_hits >= 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
    }
    assert_eq!(bob_hits, 1, "expected exactly 1 copy of offline-restart msg");

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    println!("PASS sq_01_02 ({alice_uid} -> {bob_uid})");
    Ok(())
}

#[tokio::test]
#[ignore]
async fn sq_03_sigkill_during_send_recovers_once() -> Result<()> {
    // Child helper mode: if BRISK_SQ_CHILD_DIR is set, enqueue offline and wait for SIGKILL.
    if let Ok(child_dir_str) = std::env::var("BRISK_SQ_CHILD_DIR") {
        let url = server_url();
        let child_dir = PathBuf::from(child_dir_str);
        let pass = "test-passphrase-123";
        let room_id: OwnedRoomId = std::env::var("BRISK_SQ_CHILD_ROOM")?.parse()?;
        let body = std::env::var("BRISK_SQ_CHILD_BODY")?;
        let session_json = std::env::var("BRISK_SQ_CHILD_SESSION")?;
        let session: matrix_sdk::authentication::matrix::MatrixSession =
            serde_json::from_str(&session_json)?;
        let client = build_sqlite_client(&url, &child_dir, pass).await?;
        client.restore_session(session).await?;
        client.send_queue().set_enabled(false).await;
        let room = client
            .get_room(&room_id)
            .ok_or_else(|| anyhow!("child missing room"))?;
        room.send_queue()
            .send(RoomMessageEventContent::text_plain(&body).into())
            .await?;
        // Flush marker to stdout so parent sends SIGKILL immediately.
        println!("READY_FOR_SIGKILL");
        use std::io::Write;
        let _ = std::io::stdout().flush();
        tokio::time::sleep(Duration::from_secs(30)).await;
        return Ok(());
    }

    let url = server_url();
    let cname = container_name();
    wait_for_server(&url).await?;
    let sfx = unique_suffix();

    let alice_dir = make_temp_dir("alice_sigkill");
    let bob_dir = make_temp_dir("bob_sigkill");
    let pass = "test-passphrase-123";

    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let _alice_uid = register_user(&alice, &format!("akill_{sfx}"), "pw123456").await?;
    let alice_session = alice.matrix_auth().session().unwrap().clone();
    let session_json = serde_json::to_string(&alice_session)?;

    let bob = build_sqlite_client(&url, &bob_dir, pass).await?;
    let bob_uid = register_user(&bob, &format!("bkill_{sfx}"), "pw123456").await?;

    let (room_id, a_room, b_room) = create_encrypted_room_and_join(&alice, &bob, &bob_uid).await?;
    drop(a_room);
    drop(alice);
    tokio::time::sleep(Duration::from_millis(200)).await;

    docker_cmd("stop", &cname);
    let kill_body = format!("sigkill-msg-{sfx}");

    let exe = std::env::current_exe()?;
    let mut child = Command::new(exe)
        .args([
            "--exact",
            "sq_03_sigkill_during_send_recovers_once",
            "--ignored",
            "--nocapture",
        ])
        .env("BRISK_SQ_SERVER_URL", &url)
        .env("BRISK_SQ_CHILD_DIR", &alice_dir)
        .env("BRISK_SQ_CHILD_ROOM", room_id.as_str())
        .env("BRISK_SQ_CHILD_BODY", &kill_body)
        .env("BRISK_SQ_CHILD_SESSION", &session_json)
        .stdout(std::process::Stdio::piped())
        .spawn()?;

    use std::io::{BufRead, BufReader};
    let stdout = child.stdout.take().unwrap();
    let mut saw_ready = false;
    for line in BufReader::new(stdout).lines().flatten() {
        if line.contains("READY_FOR_SIGKILL") {
            saw_ready = true;
            break;
        }
    }
    assert!(saw_ready, "child never reached READY_FOR_SIGKILL");
    // SIGKILL (child.kill() sends SIGKILL on Unix).
    child.kill()?;
    let _ = child.wait();

    docker_cmd("start", &cname);
    wait_for_server(&url).await?;

    let alice_after = build_sqlite_client(&url, &alice_dir, pass).await?;
    alice_after.restore_session(alice_session).await?;
    let before = alice_after.send_queue().local_echoes().await?;
    assert_eq!(before.get(&room_id).map(|v| v.len()).unwrap_or(0), 1);
    alice_after.send_queue().set_enabled(true).await;
    alice_after
        .send_queue()
        .respawn_tasks_for_rooms_with_unsent_requests()
        .await;
    wait_for_queue_drain(&alice_after, Duration::from_secs(20)).await?;

    let mut hits = 0usize;
    for _ in 0..10 {
        bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        hits = collect_decrypted_texts(&b_room, &kill_body).await?;
        if hits >= 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
    }
    assert_eq!(hits, 1, "expected exactly 1 delivery after SIGKILL recovery");

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    println!("PASS sq_03_sigkill_during_send_recovers_once");
    Ok(())
}

#[tokio::test]
#[ignore]
async fn sq_04_media_send_encrypted_via_send_queue() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;
    let sfx = unique_suffix();

    let alice_dir = make_temp_dir("alice_media");
    let bob_dir = make_temp_dir("bob_media");
    let pass = "test-passphrase-123";

    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let _ = register_user(&alice, &format!("amedia_{sfx}"), "pw123456").await?;
    let alice_tok = alice.access_token().unwrap();

    let bob = build_sqlite_client(&url, &bob_dir, pass).await?;
    let bob_uid = register_user(&bob, &format!("bmedia_{sfx}"), "pw123456").await?;

    let (room_id, a_room, b_room) = create_encrypted_room_and_join(&alice, &bob, &bob_uid).await?;

    let payload: Vec<u8> = (0..16_384).map(|i| (i % 251) as u8).collect();
    alice.send_queue().enable_upload_progress(true);
    alice.send_queue().set_enabled(true).await;
    let mut rx = alice.send_queue().subscribe();

    a_room
        .send_queue()
        .send_attachment(
            format!("secret_{sfx}.bin"),
            mime::APPLICATION_OCTET_STREAM,
            payload.clone(),
            AttachmentConfig::new(),
        )
        .await?;

    let mut saw_progress = false;
    let mut saw_sent = false;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(20);
    while tokio::time::Instant::now() < deadline && !saw_sent {
        match tokio::time::timeout(Duration::from_millis(500), rx.recv()).await {
            Ok(Ok(upd)) => match upd.update {
                RoomSendQueueUpdate::MediaUpload { .. } => saw_progress = true,
                RoomSendQueueUpdate::SentEvent { .. } => saw_sent = true,
                _ => {}
            },
            Ok(Err(broadcast::error::RecvError::Lagged(_))) => continue,
            _ => {}
        }
    }
    assert!(saw_sent, "media send did not emit SentEvent");

    let raw_json = fetch_raw_messages_json(&url, &alice_tok, &room_id).await?;
    assert!(raw_json.to_string().contains("m.room.encrypted"));

    let mut bob_bytes: Option<Vec<u8>> = None;
    for _ in 0..10 {
        bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        let mut opts = MessagesOptions::backward();
        opts.limit = UInt::from(20u32);
        let resp = b_room.messages(opts).await?;
        for ev in resp.chunk {
            if let Ok(AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(msg))) =
                ev.raw().deserialize().map(Into::into)
            {
                if let Some(orig) = msg.as_original() {
                    if let MessageType::File(file) = &orig.content.msgtype {
                        // Must be encrypted file source (not plaintext url).
                        assert!(
                            matches!(
                                file.source,
                                matrix_sdk::ruma::events::room::MediaSource::Encrypted(_)
                            ),
                            "media must use EncryptedFile in E2EE room"
                        );
                        let downloaded = bob
                            .media()
                            .get_media_content(
                                &matrix_sdk::media::MediaRequestParameters {
                                    source: file.source.clone(),
                                    format: matrix_sdk::media::MediaFormat::File,
                                },
                                true,
                            )
                            .await?;
                        bob_bytes = Some(downloaded);
                        break;
                    }
                }
            }
        }
        if bob_bytes.is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
    }

    assert_eq!(bob_bytes.as_deref(), Some(payload.as_slice()));
    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    println!("PASS sq_04_media_send (saw_progress={saw_progress}, bytes={})", payload.len());
    Ok(())
}

#[tokio::test]
#[ignore]
async fn sq_05_wedged_permanent_cancel_unblocks_and_transient_retry() -> Result<()> {
    let url = server_url();
    let cname = container_name();
    wait_for_server(&url).await?;
    let sfx = unique_suffix();

    let bob_dir = make_temp_dir("bob_pl");
    let alice_dir = make_temp_dir("alice_pl");
    let pass = "test-passphrase-123";

    let bob = build_sqlite_client(&url, &bob_dir, pass).await?;
    let _bob_uid = register_user(&bob, &format!("bpl_{sfx}"), "pw123456").await?;
    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let alice_uid = register_user(&alice, &format!("apl_{sfx}"), "pw123456").await?;

    // Bob creates room (PL 100), Alice joins (PL 0).
    let (room_id, b_room, a_room) = create_encrypted_room_and_join(&bob, &alice, &alice_uid).await?;

    // Raise events_default to 50 so Alice receives permanent M_FORBIDDEN.
    let pl_event = serde_json::json!({
        "events_default": 50,
        "state_default": 50,
        "ban": 50,
        "kick": 50,
        "redact": 50,
        "invite": 0
    });
    b_room.send_state_event_raw("m.room.power_levels", "", pl_event).await?;
    alice
        .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
        .await?;

    alice.send_queue().set_enabled(true).await;
    let mut rx = alice.send_queue().subscribe();
    let wedged_body = format!("wedged-forbidden-{sfx}");
    let next_body = format!("after-cancel-{sfx}");

    let h1 = a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&wedged_body).into())
        .await?;
    let h2 = a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&next_body).into())
        .await?;
    let txn1 = h1.transaction_id().to_owned();
    let txn2 = h2.transaction_id().to_owned();

    // Wait for unrecoverable SendError on txn1.
    let mut saw_unrecoverable = false;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(20);
    while tokio::time::Instant::now() < deadline {
        match tokio::time::timeout(Duration::from_millis(500), rx.recv()).await {
            Ok(Ok(upd)) => {
                if let RoomSendQueueUpdate::SendError {
                    transaction_id,
                    is_recoverable,
                    ..
                } = upd.update
                {
                    if transaction_id == txn1 && !is_recoverable {
                        saw_unrecoverable = true;
                        break;
                    }
                }
            }
            _ => {}
        }
    }
    assert!(saw_unrecoverable, "expected unrecoverable M_FORBIDDEN wedge on txn1");

    // Lower events_default back to 0, then cancel wedged head txn1 so txn2 unblocks & sends.
    let pl_open = serde_json::json!({
        "events_default": 0,
        "state_default": 50,
        "ban": 50,
        "kick": 50,
        "redact": 50,
        "invite": 0
    });
    b_room.send_state_event_raw("m.room.power_levels", "", pl_open).await?;
    assert!(h1.abort().await?, "expected abort of wedged txn1 to return true");
    // Ensure queue is enabled and drain txn2.
    alice.send_queue().set_enabled(true).await;
    wait_for_queue_drain(&alice, Duration::from_secs(20)).await?;

    let mut next_hits = 0usize;
    let mut wedged_hits = 0usize;
    for _ in 0..10 {
        bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        next_hits = collect_decrypted_texts(&b_room, &next_body).await?;
        wedged_hits = collect_decrypted_texts(&b_room, &wedged_body).await?;
        if next_hits >= 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
    }
    assert_eq!(wedged_hits, 0);
    assert_eq!(next_hits, 1, "cancelling wedged head must unblock {txn2}");

    // Transient error check: stop server, queue, start server, retry unblocks.
    let transient_body = format!("transient-retry-{sfx}");
    docker_cmd("stop", &cname);
    alice.send_queue().set_enabled(false).await;
    a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&transient_body).into())
        .await?;
    docker_cmd("start", &cname);
    wait_for_server(&url).await?;
    alice.send_queue().set_enabled(true).await;
    wait_for_queue_drain(&alice, Duration::from_secs(20)).await?;

    let mut t_hits = 0usize;
    for _ in 0..10 {
        bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        t_hits = collect_decrypted_texts(&b_room, &transient_body).await?;
        if t_hits >= 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
    }
    assert_eq!(t_hits, 1);

    let _ = room_id;
    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    println!("PASS sq_05_wedged_and_transient");
    Ok(())
}

#[tokio::test]
#[ignore]
async fn sq_06_07_account_switch_isolation_and_logout_abort() -> Result<()> {
    let url = server_url();
    let cname = container_name();
    wait_for_server(&url).await?;
    let sfx = unique_suffix();

    let alice_dir = make_temp_dir("alice_sw");
    let bob_dir = make_temp_dir("bob_sw");
    let pass = "test-passphrase-123";

    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let _ = register_user(&alice, &format!("asw_{sfx}"), "pw123456").await?;
    let bob = build_sqlite_client(&url, &bob_dir, pass).await?;
    let bob_uid = register_user(&bob, &format!("bsw_{sfx}"), "pw123456").await?;

    let (room_id, a_room, b_room) = create_encrypted_room_and_join(&alice, &bob, &bob_uid).await?;

    // (6) Account switch with unsent messages: pause alice, confirm bob store has 0 pending echoes.
    let switch_body = format!("switch-drain-{sfx}");
    docker_cmd("stop", &cname);
    alice.send_queue().set_enabled(false).await;
    a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&switch_body).into())
        .await?;
    assert_eq!(
        alice.send_queue().local_echoes().await?.get(&room_id).map(|v| v.len()).unwrap_or(0),
        1
    );
    // Bob's isolated store MUST have 0 unsent echoes from Alice.
    assert!(bob.send_queue().local_echoes().await?.is_empty());

    // Resume server and re-enable Alice -> drains cleanly.
    docker_cmd("start", &cname);
    wait_for_server(&url).await?;
    alice.send_queue().set_enabled(true).await;
    wait_for_queue_drain(&alice, Duration::from_secs(20)).await?;
    let mut sw_hits = 0usize;
    for _ in 0..10 {
        bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        sw_hits = collect_decrypted_texts(&b_room, &switch_body).await?;
        if sw_hits >= 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
    }
    assert_eq!(sw_hits, 1);

    // (7) Logout with unsent messages: abort all local echoes BEFORE server comes back.
    let logout_body = format!("logout-aborted-{sfx}");
    docker_cmd("stop", &cname);
    alice.send_queue().set_enabled(false).await;
    a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&logout_body).into())
        .await?;
    let all_echoes = alice.send_queue().local_echoes().await?;
    for (_rid, echoes) in all_echoes {
        for echo in echoes {
            let handle = match echo.content {
                LocalEchoContent::Event { send_handle, .. }
                | LocalEchoContent::React { send_handle, .. }
                | LocalEchoContent::Redaction { send_handle, .. } => send_handle,
            };
            assert!(handle.abort().await?);
        }
    }
    assert!(alice.send_queue().local_echoes().await?.is_empty());

    docker_cmd("start", &cname);
    wait_for_server(&url).await?;
    alice.send_queue().set_enabled(true).await;
    tokio::time::sleep(Duration::from_millis(800)).await;
    bob.sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
        .await?;
    assert_eq!(
        collect_decrypted_texts(&b_room, &logout_body).await?,
        0,
        "aborted logout message must never be delivered"
    );

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    println!("PASS sq_06_07_account_switch_and_logout_abort");
    Ok(())
}
