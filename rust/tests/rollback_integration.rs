//! Rollback & Step 2A.5 integration tests against local throwaway Conduit
//! 0.10.12 (`127.0.0.1:18008`) and Tuwunel 2.1.1 (`127.0.0.1:18009`) servers.
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.
//! Run explicitly per server:
//!   BRISK_SQ_SERVER_URL=http://127.0.0.1:18008 \
//!   BRISK_SQ_CONTAINER=rb-conduit \
//!   cargo test --test rollback_integration -- --ignored --nocapture --test-threads=1

use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::attachment::AttachmentConfig;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::room::MessagesOptions;
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::{
    MessageType, ReplacementMetadata, RoomMessageEventContent,
};
use matrix_sdk::ruma::events::{AnySyncMessageLikeEvent, AnySyncTimelineEvent, InitialStateEvent};
use matrix_sdk::ruma::{OwnedEventId, OwnedRoomId, OwnedUserId, UInt};
use matrix_sdk::{Client, Room};
use matrix_sdk_ui::timeline::{MsgLikeKind, TimelineBuilder, TimelineItemContent};

fn server_url() -> String {
    std::env::var("BRISK_SQ_SERVER_URL").unwrap_or_else(|_| "http://127.0.0.1:18008".to_string())
}

fn container_name() -> String {
    std::env::var("BRISK_SQ_CONTAINER").unwrap_or_else(|_| "rb-conduit".to_string())
}

fn unique_suffix() -> String {
    let ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    format!("{}_{}", std::process::id(), ns)
}

fn make_temp_dir(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("brisk_rb_int_{label}_{}", unique_suffix()));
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
    req.initial_device_display_name = Some("Brisk RB Test".to_string());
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

    let inv_room = invitee
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("invitee cannot see invited room {room_id}"))?;
    inv_room.join().await.context("invitee join room")?;

    creator.sync_once(SyncSettings::default()).await?;
    invitee.sync_once(SyncSettings::default()).await?;

    let c_room = creator
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("creator room missing"))?;
    let i_room = invitee
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("invitee room missing"))?;
    Ok((room_id, c_room, i_room))
}

async fn count_matching_text_messages(room: &Room, needle: &str) -> Result<usize> {
    let mut opts = MessagesOptions::backward();
    opts.limit = UInt::from(100u32);
    let resp = room.messages(opts).await?;
    let mut count = 0;
    for ev in resp.chunk {
        if let Ok(deser) = ev.raw().deserialize() {
            let sync_ev: AnySyncTimelineEvent = deser.into();
            if let AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(msg)) =
                sync_ev
            {
                if let Some(orig) = msg.as_original() {
                    if orig.content.body() == needle {
                        count += 1;
                    }
                }
            }
        }
    }
    Ok(count)
}

async fn read_timeline_texts(room: &Room) -> Result<Vec<(String, String, bool)>> {
    let tl = TimelineBuilder::new(room).build().await?;
    let _ = tl.paginate_backwards(50).await;
    let items = tl.items().await;
    let mut out = Vec::new();
    for it in items.iter() {
        if let Some(ev) = it.as_event() {
            if let TimelineItemContent::MsgLike(m) = ev.content() {
                if let MsgLikeKind::Message(msg) = &m.kind {
                    out.push((
                        ev.sender().to_string(),
                        msg.body().to_string(),
                        msg.is_edited(),
                    ));
                }
            }
        }
    }
    Ok(out)
}

#[tokio::test]
#[ignore]
async fn rb_01_downgrade_with_unsent_queue_and_reupgrade_drains_once() -> Result<()> {
    let url = server_url();
    let container = container_name();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let alice_dir = make_temp_dir("alice");
    let bob_dir = make_temp_dir("bob");
    let pass = "rb-passphrase-1";
    let pw = format!("pw_{suffix}");

    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let bob = build_sqlite_client(&url, &bob_dir, pass).await?;
    let _alice_uid = register_user(&alice, &format!("rba_{suffix}"), &pw).await?;
    let bob_uid = register_user(&bob, &format!("rbb_{suffix}"), &pw).await?;
    let alice_session = alice.matrix_auth().session().expect("alice session");

    let (room_id, a_room, b_room) = create_encrypted_room_and_join(&alice, &bob, &bob_uid).await?;
    let baseline = format!("baseline-{suffix}");
    a_room.send(RoomMessageEventContent::text_plain(&baseline)).await?;
    bob.sync_once(SyncSettings::default()).await?;
    assert_eq!(count_matching_text_messages(&b_room, &baseline).await?, 1);

    // Enable SendQueue, queue one offline message while server is paused.
    alice.send_queue().set_enabled(true).await;
    docker_cmd("pause", &container);
    let queued_body = format!("queued-offline-{suffix}");
    a_room
        .send_queue()
        .send(RoomMessageEventContent::text_plain(&queued_body).into())
        .await?;
    let (pending_before, _rx) = a_room.send_queue().subscribe().await?;
    assert_eq!(pending_before.len(), 1, "must persist 1 queued message");
    drop(a_room);
    drop(alice);
    docker_cmd("unpause", &container);
    wait_for_server(&url).await?;

    // Simulate rollback to pre-2A.4/2A.5 client: reopen same sqlite_store,
    // DO NOT enable/respawn SendQueue, read history via legacy room.messages().
    let legacy_alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    legacy_alice.restore_session(alice_session.clone()).await?;
    legacy_alice.send_queue().set_enabled(false).await;
    legacy_alice.sync_once(SyncSettings::default()).await?;
    let legacy_room = legacy_alice
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("legacy room missing"))?;
    assert_eq!(
        count_matching_text_messages(&legacy_room, &baseline).await?,
        1,
        "legacy client must decrypt baseline Megolm history after rollback"
    );
    assert_eq!(
        count_matching_text_messages(&legacy_room, &queued_body).await?,
        0,
        "unsent row must remain dormant during rollback"
    );
    drop(legacy_room);
    drop(legacy_alice);

    // Re-upgrade to 2A.5 client: respawn SendQueue and verify it drains exactly once.
    let upgraded = build_sqlite_client(&url, &alice_dir, pass).await?;
    upgraded.restore_session(alice_session).await?;
    upgraded.send_queue().set_enabled(true).await;
    upgraded
        .send_queue()
        .respawn_tasks_for_rooms_with_unsent_requests()
        .await;

    let mut delivered = false;
    for _ in 0..40 {
        let _ = upgraded.sync_once(SyncSettings::default()).await;
        let _ = bob.sync_once(SyncSettings::default()).await;
        if count_matching_text_messages(&b_room, &queued_body).await? >= 1 {
            delivered = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    assert!(delivered, "re-upgraded client must drain queued message");
    assert_eq!(
        count_matching_text_messages(&b_room, &queued_body).await?,
        1,
        "queued message must be delivered exactly once"
    );

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    Ok(())
}

#[tokio::test]
#[ignore]
async fn rb_02_sdk_timeline_pagination_and_bug014_spoof_rejected() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let alice_dir = make_temp_dir("tl_alice");
    let mallory_dir = make_temp_dir("tl_mallory");
    let pass = "rb-passphrase-2";
    let pw = format!("pw_{suffix}");

    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let mallory = build_sqlite_client(&url, &mallory_dir, pass).await?;
    let alice_uid = register_user(&alice, &format!("tla_{suffix}"), &pw).await?;
    let mallory_uid = register_user(&mallory, &format!("tlm_{suffix}"), &pw).await?;

    let (_room_id, a_room, m_room) =
        create_encrypted_room_and_join(&alice, &mallory, &mallory_uid).await?;

    // Send 8 messages to verify paginate_backwards + SDK Timeline read.
    let mut first_ev_id: Option<OwnedEventId> = None;
    for i in 0..8 {
        let body = format!("msg-{i}-{suffix}");
        let resp = a_room.send(RoomMessageEventContent::text_plain(&body)).await?;
        if i == 0 {
            first_ev_id = Some(resp.response.event_id);
        }
    }
    let target_id = first_ev_id.expect("first event id");
    let legit_body = format!("alice-legit-edit-{suffix}");
    let legit_edit = RoomMessageEventContent::text_plain(&legit_body)
        .make_replacement(ReplacementMetadata::new(target_id.clone(), None));
    a_room.send(legit_edit).await?;

    // Sync Mallory so she sees Alice's message, then attempt a cross-sender m.replace spoof.
    mallory.sync_once(SyncSettings::default()).await?;
    let spoof_body = format!("mallory-spoof-{suffix}");
    let spoof_edit = RoomMessageEventContent::text_plain(&spoof_body)
        .make_replacement(ReplacementMetadata::new(target_id.clone(), None));
    let _ = m_room.send(spoof_edit).await;

    alice.sync_once(SyncSettings::default()).await?;
    mallory.sync_once(SyncSettings::default()).await?;

    // Check SDK Timeline on Alice's side.
    let items = read_timeline_texts(&a_room).await?;
    assert!(
        items.len() >= 8,
        "SDK Timeline must load paginated history (got {})",
        items.len()
    );
    let has_legit = items
        .iter()
        .any(|(sender, body, edited)| sender == alice_uid.as_str() && body == &legit_body && *edited);
    let has_spoof = items.iter().any(|(_, body, _)| body == &spoof_body);
    assert!(has_legit, "legitimate same-sender edit must apply in SDK Timeline");
    assert!(!has_spoof, "cross-sender spoof edit MUST be rejected in SDK Timeline (BUG-014)");

    // Legacy fallback check: room.messages() still decrypts history.
    assert_eq!(
        count_matching_text_messages(&a_room, &format!("msg-7-{suffix}")).await?,
        1
    );

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&mallory_dir);
    Ok(())
}

#[tokio::test]
#[ignore]
async fn rb_03_encrypted_media_send_and_key_backup_status() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let alice_dir = make_temp_dir("med_alice");
    let bob_dir = make_temp_dir("med_bob");
    let pass = "rb-passphrase-3";
    let pw = format!("pw_{suffix}");

    let alice = build_sqlite_client(&url, &alice_dir, pass).await?;
    let bob = build_sqlite_client(&url, &bob_dir, pass).await?;
    let _alice_uid = register_user(&alice, &format!("mda_{suffix}"), &pw).await?;
    let bob_uid = register_user(&bob, &format!("mdb_{suffix}"), &pw).await?;

    let (_room_id, a_room, b_room) = create_encrypted_room_and_join(&alice, &bob, &bob_uid).await?;
    alice.send_queue().set_enabled(true).await;

    let payload = vec![0x42u8; 4096];
    let handle = a_room
        .send_queue()
        .send_attachment(
            "rb_test.bin".to_string(),
            mime::APPLICATION_OCTET_STREAM,
            payload,
            AttachmentConfig::new(),
        )
        .await?;
    let _ = handle.transaction_id();

    let mut got_file = false;
    for _ in 0..40 {
        let _ = alice.sync_once(SyncSettings::default()).await;
        let _ = bob.sync_once(SyncSettings::default()).await;
        let mut opts = MessagesOptions::backward();
        opts.limit = UInt::from(20u32);
        let resp = b_room.messages(opts).await?;
        for ev in resp.chunk {
            if let Ok(deser) = ev.raw().deserialize() {
                let sync_ev: AnySyncTimelineEvent = deser.into();
                if let AnySyncTimelineEvent::MessageLike(AnySyncMessageLikeEvent::RoomMessage(msg)) =
                    sync_ev
                {
                    if let Some(orig) = msg.as_original() {
                        if let MessageType::File(f) = &orig.content.msgtype {
                            if f.filename() == "rb_test.bin" {
                                got_file = true;
                            }
                        }
                    }
                }
            }
        }
        if got_file {
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    assert!(got_file, "encrypted media attachment must arrive via SendQueue");

    // Key backup / cross-signing status check (non-destructive).
    let backup_state = alice.encryption().backups().state();
    let cross_signing = alice.encryption().cross_signing_status().await;
    println!("RB_BACKUP_STATE={backup_state:?} CROSS_SIGNING_READY={cross_signing:?}");

    let _ = std::fs::remove_dir_all(&alice_dir);
    let _ = std::fs::remove_dir_all(&bob_dir);
    Ok(())
}
