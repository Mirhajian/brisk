//! Integration tests for Batch B Step 1 — Cloud E2EE Saved Messages room
//! against local throwaway Conduit 0.10.12 (`127.0.0.1:18008`) and Tuwunel 2.1.1
//! (`127.0.0.1:18009`).
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.

use std::path::PathBuf;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use brisk_matrix_core::api::matrix_api;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::ruma::events::room::message::RoomMessageEventContent;
use matrix_sdk::ruma::{OwnedRoomId, OwnedUserId};
use matrix_sdk::{Client, EncryptionState, RoomMemberships};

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
    let dir = std::env::temp_dir().join(format!("brisk_saved_int_{label}_{}", unique_suffix()));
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

#[tokio::test]
#[ignore]
async fn saved_messages_01_creates_encrypted_self_room_no_duplicates_and_discovers_across_devices()
-> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let username = format!("saved_{suffix}");
    let password = format!("pw_{suffix}");
    let dir_a = make_temp_dir("dev_a");
    let dir_b = make_temp_dir("dev_b");

    // Device A registers via production API and calls ensure_saved_messages_room concurrently.
    let session_a = matrix_api::register_account(
        url.clone(),
        username.clone(),
        password.clone(),
        None,
        dir_a.to_string_lossy().to_string(),
        "saved-pass-a".to_string(),
    )
    .await?;

    let (r1, r2, r3) = tokio::join!(
        matrix_api::ensure_saved_messages_room(),
        matrix_api::ensure_saved_messages_room(),
        matrix_api::ensure_saved_messages_room(),
    );
    let room_id_1 = r1?;
    let room_id_2 = r2?;
    let room_id_3 = r3?;
    assert_eq!(room_id_1, room_id_2, "concurrent calls must not duplicate");
    assert_eq!(room_id_1, room_id_3, "concurrent calls must not duplicate");

    // Verify room ID is cached/resolved by get_saved_messages_room_id too.
    let resolved_a = matrix_api::get_saved_messages_room_id().await?;
    assert_eq!(resolved_a.as_deref(), Some(room_id_1.as_str()));

    // Send an encrypted message from Device A.
    let secret_body = format!("secret-saved-note-{suffix}");
    let _ev_id = matrix_api::send_text_message(room_id_1.clone(), secret_body.clone()).await?;

    // Verify Device A sees exactly one encrypted self-only room with that ID.
    let parsed_room_id: OwnedRoomId = room_id_1.parse()?;

    // Device B (fresh login on same account, separate SQLite store) discovers the EXACT same room ID.
    let _session_b = matrix_api::login_password(
        url.clone(),
        username.clone(),
        password.clone(),
        dir_b.to_string_lossy().to_string(),
        "saved-pass-b".to_string(),
    )
    .await?;

    let room_id_b = matrix_api::ensure_saved_messages_room().await?;
    assert_eq!(
        room_id_b, room_id_1,
        "Device B must discover Device A's Saved Messages room via account data without creating a duplicate"
    );

    // Check via raw SDK client that the room is encrypted and self-only, and that B can exchange a message with A.
    let dir_check = make_temp_dir("check");
    let client_b = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_check, Some("saved-pass-check"))
        .build()
        .await?;
    let resp = client_b
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name("Brisk Saved Check")
        .send()
        .await?;
    let my_uid: OwnedUserId = resp.user_id;
    client_b.sync_once(SyncSettings::default()).await?;

    let room = client_b
        .get_room(&parsed_room_id)
        .ok_or_else(|| anyhow!("Saved Messages room missing after sync on fresh device"))?;
    assert!(
        matches!(room.encryption_state(), EncryptionState::Encrypted),
        "Saved Messages room must be encrypted"
    );
    let members = room.members(RoomMemberships::JOIN | RoomMemberships::INVITE).await?;
    assert_eq!(members.len(), 1, "Saved Messages room must be self-only");
    assert_eq!(members[0].user_id(), &my_uid);

    // Confirm no duplicate Saved Messages rooms exist on the account.
    let mut matching_rooms = 0usize;
    for r in client_b.joined_rooms() {
        if r.name().as_deref() == Some("Saved Messages") {
            matching_rooms += 1;
        }
    }
    assert_eq!(matching_rooms, 1, "must have exactly 1 Saved Messages room on server");

    // Exchange an E2EE message on the fresh device (verifying send works cleanly).
    let reply_body = format!("reply-from-check-{suffix}");
    let _ = room
        .send(RoomMessageEventContent::text_plain(&reply_body))
        .await
        .context("send E2EE message in Saved Messages room")?;

    // Restore Device A & verify Device A can still read its own sent note and finds no duplicate.
    matrix_api::restore_session(
        session_a,
        dir_a.to_string_lossy().to_string(),
        "saved-pass-a".to_string(),
    )
    .await?;
    let msgs_a = matrix_api::load_messages(room_id_1.clone(), 20).await?;
    assert!(
        msgs_a.iter().any(|m| m.body.contains(&secret_body)),
        "Device A should still read its own sent note"
    );
    // Note: reply_body from an unverified fresh device may decrypt if Conduit/Tuwunel shares room keys,
    // or show the message event after sync. Just verify no extra duplicate room was created.
    let room_id_a2 = matrix_api::ensure_saved_messages_room().await?;
    assert_eq!(room_id_a2, room_id_1);

    let _ = matrix_api::logout().await;
    let _ = std::fs::remove_dir_all(&dir_a);
    let _ = std::fs::remove_dir_all(&dir_b);
    let _ = std::fs::remove_dir_all(&dir_check);
    Ok(())
}

#[tokio::test]
#[ignore]
async fn saved_messages_02_encrypted_tags_and_pins_sync_across_devices() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let username = format!("savedtags_{suffix}");
    let password = format!("pw_{suffix}");
    let dir_a = make_temp_dir("tags_a");
    let dir_b = make_temp_dir("tags_b");

    // Device A registers, creates Saved Messages room, sends note + tags + pin,
    // THEN enables server-side key backup so wait_for_steady_state() uploads the
    // room's Megolm session key!
    let session_a = matrix_api::register_account(
        url.clone(),
        username.clone(),
        password.clone(),
        None,
        dir_a.to_string_lossy().to_string(),
        "saved-tags-pass-a".to_string(),
    )
    .await?;

    let room_id = matrix_api::ensure_saved_messages_room().await?;
    let secret_note = format!("saved-note-body-{suffix}");
    let secret_tag_en = format!("secret_tag_{suffix}");
    let secret_tag_fa = "پروژه_محرمانه".to_string();

    let _txn_id = matrix_api::send_text_message(room_id.clone(), secret_note.clone()).await?;
    // send_text_message returns a SendQueue transaction ID; wait until the real
    // server `$event_id` appears in load_messages.
    let mut note_event_id = String::new();
    for _ in 0..60 {
        let msgs = matrix_api::load_messages(room_id.clone(), 20).await?;
        if let Some(m) = msgs.iter().find(|m| m.body == secret_note && m.id.starts_with('$')) {
            note_event_id = m.id.clone();
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    assert!(
        note_event_id.starts_with('$'),
        "expected server $event_id for sent saved note, got: {note_event_id}"
    );
    let saved_tags = matrix_api::set_saved_message_tags(
        room_id.clone(),
        note_event_id.clone(),
        vec![format!("#{secret_tag_en}"), secret_tag_fa.clone()],
    )
    .await?;
    assert_eq!(saved_tags, vec![secret_tag_en.clone(), secret_tag_fa.clone()]);

    matrix_api::pin_message(room_id.clone(), note_event_id.clone()).await?;

    let recovery_key = matrix_api::enable_key_backup(None).await?;
    assert!(!recovery_key.is_empty(), "recovery key must be returned");

    // 1. Inspect RAW server wire response via HTTP — tags and custom event type MUST NOT appear!
    let http = reqwest::Client::builder()
        .timeout(Duration::from_secs(10))
        .build()?;
    let encoded_room: String = room_id
        .chars()
        .flat_map(|c| match c {
            '!' => "%21".chars().collect::<Vec<_>>(),
            ':' => "%3A".chars().collect::<Vec<_>>(),
            other => vec![other],
        })
        .collect();
    let messages_url = format!(
        "{}/_matrix/client/v3/rooms/{encoded_room}/messages?dir=b&limit=30",
        url.trim_end_matches('/')
    );
    let raw_resp = http
        .get(&messages_url)
        .bearer_auth(&session_a.access_token)
        .send()
        .await?
        .error_for_status()?
        .text()
        .await?;
    assert!(
        !raw_resp.contains(&secret_tag_en),
        "raw server response MUST NOT leak ASCII tag name"
    );
    assert!(
        !raw_resp.contains(&secret_tag_fa),
        "raw server response MUST NOT leak Persian tag name"
    );
    assert!(
        !raw_resp.contains("im.brisk.saved_tags"),
        "raw server response MUST NOT leak custom event type im.brisk.saved_tags"
    );
    assert!(
        !raw_resp.contains(&secret_note),
        "raw server response MUST NOT leak saved note body"
    );
    assert!(
        raw_resp.contains("m.room.encrypted"),
        "expected encrypted events on the wire"
    );

    // 2. Verify Device A reads back tags & server holds m.room.pinned_events.
    let loaded_a = matrix_api::load_saved_message_tags(room_id.clone()).await?;
    let entry_a = loaded_a
        .iter()
        .find(|d| d.event_id == note_event_id)
        .ok_or_else(|| anyhow!("missing tags entry on Device A"))?;
    assert_eq!(entry_a.tags, vec![secret_tag_en.clone(), secret_tag_fa.clone()]);

    let pins_url = format!(
        "{}/_matrix/client/v3/rooms/{encoded_room}/state/m.room.pinned_events",
        url.trim_end_matches('/')
    );
    let pins_text = http
        .get(&pins_url)
        .bearer_auth(&session_a.access_token)
        .send()
        .await?
        .error_for_status()?
        .text()
        .await?;
    let pins_resp: serde_json::Value = serde_json::from_str(&pins_text)?;
    let server_pins: Vec<&str> = pins_resp
        .get("pinned")
        .and_then(|v| v.as_array())
        .map(|arr| arr.iter().filter_map(|v| v.as_str()).collect())
        .unwrap_or_default();
    assert!(
        server_pins.contains(&note_event_id.as_str()),
        "server m.room.pinned_events must contain note on Device A, got: {server_pins:?}"
    );

    // 3. Fresh Device B: log in + sync_once until room is visible, drop raw client
    // to release SQLite, then restore_session through production API so
    // restore_key_backup finds the synced room and downloads its Megolm keys.
    let parsed_rid: OwnedRoomId = room_id.parse()?;
    let client_b_init = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_b, Some("saved-tags-pass-b"))
        .build()
        .await?;
    let login_b = client_b_init
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name("Brisk Saved Tags B")
        .send()
        .await?;
    let session_b = matrix_api::SessionDto {
        user_id: login_b.user_id.to_string(),
        device_id: login_b.device_id.to_string(),
        homeserver_url: url.clone(),
        server_name: login_b.user_id.server_name().to_string(),
        access_token: login_b.access_token,
        refresh_token: login_b.refresh_token,
    };
    for _ in 0..20 {
        let _ = client_b_init
            .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        if client_b_init.get_room(&parsed_rid).is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    assert!(
        client_b_init.get_room(&parsed_rid).is_some(),
        "Saved Messages room did not appear in Device B initial sync"
    );
    drop(client_b_init);

    matrix_api::restore_session(
        session_b,
        dir_b.to_string_lossy().to_string(),
        "saved-tags-pass-b".to_string(),
    )
    .await?;
    let recovered = matrix_api::restore_key_backup(recovery_key.clone()).await?;
    assert!(recovered, "Device B must recover keys with recovery key");
    let _ = matrix_api::download_room_keys(room_id.clone()).await;

    let room_id_b = matrix_api::ensure_saved_messages_room().await?;
    assert_eq!(room_id_b, room_id, "Device B must discover the same Saved Messages room");

    // Verify Device B decrypts exact encrypted tags from Device A.
    let mut synced_tags = Vec::new();
    for _ in 0..10 {
        let _ = matrix_api::download_room_keys(room_id.clone()).await;
        let loaded_b = matrix_api::load_saved_message_tags(room_id.clone()).await?;
        if let Some(entry) = loaded_b.iter().find(|d| d.event_id == note_event_id) {
            synced_tags = entry.tags.clone();
            break;
        }
        tokio::time::sleep(Duration::from_millis(400)).await;
    }
    assert_eq!(
        synced_tags,
        vec![secret_tag_en.clone(), secret_tag_fa.clone()],
        "Device B must decrypt exact encrypted tags from Device A"
    );

    // Verify Device B sees the pinned event via matrix_api::load_rooms().
    let rooms_b = matrix_api::load_rooms().await?;
    let room_b = rooms_b
        .iter()
        .find(|r| r.id == room_id)
        .ok_or_else(|| anyhow!("Saved Messages room missing on Device B load_rooms"))?;
    assert!(
        room_b.pinned_event_ids.contains(&note_event_id),
        "Device B must see pinned event from Device A"
    );

    // 4. Device B removes all tags (empty tombstone) and unpins.
    let cleared = matrix_api::set_saved_message_tags(
        room_id.clone(),
        note_event_id.clone(),
        Vec::new(),
    )
    .await?;
    assert!(cleared.is_empty());
    matrix_api::unpin_message(room_id.clone(), note_event_id.clone()).await?;

    let loaded_b_after = matrix_api::load_saved_message_tags(room_id.clone()).await?;
    let tombstone_b = loaded_b_after
        .iter()
        .find(|d| d.event_id == note_event_id)
        .ok_or_else(|| anyhow!("missing tombstone entry on Device B"))?;
    assert!(
        tombstone_b.tags.is_empty(),
        "Device B must see empty tombstone after clearing tags"
    );

    // Wait briefly so Device B's background backup uploads its outbound Megolm session key.
    tokio::time::sleep(Duration::from_millis(1500)).await;

    // 5. Verify fresh Device A check client sees BOTH unpin and empty tag tombstone!
    let dir_a_check = make_temp_dir("tags_a_check");
    let client_a_check = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_a_check, Some("saved-tags-check-a"))
        .build()
        .await?;
    client_a_check
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name("Brisk Saved Check A")
        .send()
        .await?;
    for _ in 0..20 {
        let _ = client_a_check
            .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        if client_a_check.get_room(&parsed_rid).is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    let room_a_check = client_a_check
        .get_room(&parsed_rid)
        .ok_or_else(|| anyhow!("Saved Messages room missing on Device A check"))?;
    let pins_after_unpin = room_a_check.pinned_event_ids().unwrap_or_default();
    assert!(
        !pins_after_unpin.iter().any(|id| id.as_str() == note_event_id),
        "Device A must reflect unpin from Device B"
    );

    client_a_check
        .encryption()
        .recovery()
        .recover(&recovery_key)
        .await
        .context("recover keys on Device A check client")?;
    let mut tombstoned = false;
    for _ in 0..10 {
        let _ = client_a_check
            .encryption()
            .backups()
            .download_room_keys_for_room(&parsed_rid)
            .await;
        let mut opts = matrix_sdk::room::MessagesOptions::backward();
        opts.limit = matrix_sdk::ruma::UInt::from(30u32);
        let resp = room_a_check.messages(opts).await?;
        for ev in resp.chunk {
            if let Ok(val) = serde_json::from_str::<serde_json::Value>(ev.raw().json().get()) {
                if val.get("type").and_then(|v| v.as_str()) == Some("im.brisk.saved_tags") {
                    let target = val
                        .get("content")
                        .and_then(|c| c.get("target_event_id"))
                        .and_then(|v| v.as_str());
                    let tags_len = val
                        .get("content")
                        .and_then(|c| c.get("tags"))
                        .and_then(|v| v.as_array())
                        .map(|a| a.len());
                    if target == Some(note_event_id.as_str()) && tags_len == Some(0) {
                        tombstoned = true;
                        break;
                    }
                }
            }
        }
        if tombstoned {
            break;
        }
        let _ = client_a_check
            .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await;
        tokio::time::sleep(Duration::from_millis(400)).await;
    }
    assert!(tombstoned, "Device A must receive empty tag tombstone from Device B");

    let _ = matrix_api::logout().await;
    drop(client_a_check);
    let _ = std::fs::remove_dir_all(&dir_a);
    let _ = std::fs::remove_dir_all(&dir_b);
    let _ = std::fs::remove_dir_all(&dir_a_check);
    Ok(())
}

#[tokio::test]
#[ignore]
async fn saved_messages_03_tags_survive_more_than_400_events_fast() -> Result<()> {
    let url = server_url();
    wait_for_server(&url).await?;

    let suffix = unique_suffix();
    let username = format!("saved400_{suffix}");
    let password = format!("pw_{suffix}");
    let dir_a = make_temp_dir("s400_a");
    let dir_b = make_temp_dir("s400_b");
    let dir_a_check = make_temp_dir("s400_ac");

    // 1. Device A registers, creates Saved Messages room, sends `$m1`, tags it.
    let session_a = matrix_api::register_account(
        url.clone(),
        username.clone(),
        password.clone(),
        None,
        dir_a.to_string_lossy().to_string(),
        "s400-pass-a".to_string(),
    )
    .await?;
    let room_id = matrix_api::ensure_saved_messages_room().await?;
    let parsed_rid: OwnedRoomId = room_id.parse()?;

    let m1_body = format!("ancient-note-{suffix}");
    let _txn = matrix_api::send_text_message(room_id.clone(), m1_body.clone()).await?;
    let mut m1_event_id = String::new();
    for _ in 0..60 {
        let msgs = matrix_api::load_messages(room_id.clone(), 20).await?;
        if let Some(m) = msgs.iter().find(|m| m.body == m1_body && m.id.starts_with('$')) {
            m1_event_id = m.id.clone();
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    assert!(m1_event_id.starts_with('$'), "missing server event_id for $m1");

    let ancient_en = format!("ancient_en_{suffix}");
    let ancient_fa = "برچسب_قدیمی".to_string();
    matrix_api::set_saved_message_tags(
        room_id.clone(),
        m1_event_id.clone(),
        vec![ancient_en.clone(), ancient_fa.clone()],
    )
    .await?;

    // 2. Append 415 real encrypted events AFTER `$m1` and its tag event using
    // a logged-in SDK client sharing the room so `$m1` sits well past 400 events.
    let dir_bulk = make_temp_dir("s400_bulk");
    let bulk_client = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_bulk, Some("s400-bulk"))
        .build()
        .await?;
    bulk_client
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name("Brisk Bulk 400")
        .send()
        .await?;
    for _ in 0..20 {
        let _ = bulk_client
            .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        if bulk_client.get_room(&parsed_rid).is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    let bulk_room = bulk_client
        .get_room(&parsed_rid)
        .ok_or_else(|| anyhow!("bulk client missing Saved Messages room"))?;
    let mut last_event_id = String::new();
    for i in 0..415usize {
        let resp = bulk_room
            .send(RoomMessageEventContent::text_plain(format!("filler-{i}")))
            .await
            .with_context(|| format!("send filler {i}"))?;
        if i == 414 {
            last_event_id = resp.response.event_id.to_string();
        }
    }
    assert!(last_event_id.starts_with('$'));
    drop(bulk_client);
    let _ = std::fs::remove_dir_all(&dir_bulk);

    // 3. Enable key backup on Device A so Device B can decrypt the ancient snapshot event.
    let recovery_key = matrix_api::enable_key_backup(None).await?;
    assert!(!recovery_key.is_empty());

    // 4. Verify raw HTTP room account data `im.brisk.saved_tags_head` contains an opaque
    // `$event_id` and leaks ZERO tag names or target message IDs.
    let encode_seg = |s: &str| -> String {
        s.chars()
            .flat_map(|c| match c {
                '!' => "%21".chars().collect::<Vec<_>>(),
                '@' => "%40".chars().collect::<Vec<_>>(),
                ':' => "%3A".chars().collect::<Vec<_>>(),
                other => vec![other],
            })
            .collect()
    };
    let head_url = format!(
        "{}/_matrix/client/v3/user/{}/rooms/{}/account_data/im.brisk.saved_tags_head",
        url.trim_end_matches('/'),
        encode_seg(&session_a.user_id),
        encode_seg(&room_id)
    );
    let http = reqwest::Client::builder()
        .timeout(Duration::from_secs(10))
        .build()?;
    let head_raw = http
        .get(&head_url)
        .bearer_auth(&session_a.access_token)
        .send()
        .await?
        .error_for_status()?
        .text()
        .await?;
    assert!(head_raw.contains("event_id"), "head pointer missing event_id: {head_raw}");
    assert!(!head_raw.contains(&ancient_en), "head pointer leaked ASCII tag!");
    assert!(!head_raw.contains(&ancient_fa), "head pointer leaked Persian tag!");
    assert!(!head_raw.contains(&m1_event_id), "head pointer leaked target message id!");

    // 5. Fresh Device B (clean SQLite store): sync, restore key backup, measure
    // O(1) load_saved_message_tags time, and verify `$m1` tags survive > 400 events!
    let client_b_init = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_b, Some("s400-pass-b"))
        .build()
        .await?;
    let login_b = client_b_init
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name("Brisk Saved 400 B")
        .send()
        .await?;
    let session_b = matrix_api::SessionDto {
        user_id: login_b.user_id.to_string(),
        device_id: login_b.device_id.to_string(),
        homeserver_url: url.clone(),
        server_name: login_b.user_id.server_name().to_string(),
        access_token: login_b.access_token,
        refresh_token: login_b.refresh_token,
    };
    for _ in 0..20 {
        let _ = client_b_init
            .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        if client_b_init.get_room(&parsed_rid).is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    drop(client_b_init);

    matrix_api::restore_session(
        session_b,
        dir_b.to_string_lossy().to_string(),
        "s400-pass-b".to_string(),
    )
    .await?;
    let recovered = matrix_api::restore_key_backup(recovery_key.clone()).await?;
    assert!(recovered);

    let t0 = std::time::Instant::now();
    let loaded_b = matrix_api::load_saved_message_tags(room_id.clone()).await?;
    let elapsed_ms = t0.elapsed().as_millis();
    println!("saved_messages_03: Device B load_saved_message_tags over 415+ events took {elapsed_ms} ms");

    let ancient_b = loaded_b
        .iter()
        .find(|d| d.event_id == m1_event_id)
        .ok_or_else(|| anyhow!("ancient tag for $m1 vanished past 400 events on Device B!"))?;
    assert_eq!(ancient_b.tags, vec![ancient_en.clone(), ancient_fa.clone()]);

    // 6. Device B tags recent `$last_event_id` with `fresh_tag`; verify BOTH
    // ancient `$m1` AND recent `$last_event_id` remain present on Device B and
    // on a fresh Device A check client!
    matrix_api::set_saved_message_tags(
        room_id.clone(),
        last_event_id.clone(),
        vec!["fresh_tag".to_string()],
    )
    .await?;
    let loaded_b2 = matrix_api::load_saved_message_tags(room_id.clone()).await?;
    assert_eq!(
        loaded_b2
            .iter()
            .find(|d| d.event_id == m1_event_id)
            .map(|d| d.tags.clone()),
        Some(vec![ancient_en.clone(), ancient_fa.clone()]),
        "ancient tag must remain after Device B tags a newer message"
    );
    assert_eq!(
        loaded_b2
            .iter()
            .find(|d| d.event_id == last_event_id)
            .map(|d| d.tags.clone()),
        Some(vec!["fresh_tag".to_string()]),
        "fresh tag must be stored on Device B"
    );

    // Fresh Device C (simulating returning Device A) reads via head pointer only.
    let client_c_init = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_a_check, Some("s400-pass-ac"))
        .build()
        .await?;
    let login_c = client_c_init
        .matrix_auth()
        .login_username(&username, &password)
        .initial_device_display_name("Brisk Saved 400 C")
        .send()
        .await?;
    let session_c = matrix_api::SessionDto {
        user_id: login_c.user_id.to_string(),
        device_id: login_c.device_id.to_string(),
        homeserver_url: url.clone(),
        server_name: login_c.user_id.server_name().to_string(),
        access_token: login_c.access_token,
        refresh_token: login_c.refresh_token,
    };
    for _ in 0..20 {
        let _ = client_c_init
            .sync_once(SyncSettings::default().timeout(Duration::from_secs(0)))
            .await?;
        if client_c_init.get_room(&parsed_rid).is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    drop(client_c_init);

    matrix_api::restore_session(
        session_c,
        dir_a_check.to_string_lossy().to_string(),
        "s400-pass-ac".to_string(),
    )
    .await?;
    let _ = matrix_api::restore_key_backup(recovery_key).await?;

    let t1 = std::time::Instant::now();
    let loaded_c = matrix_api::load_saved_message_tags(room_id.clone()).await?;
    let elapsed_c_ms = t1.elapsed().as_millis();
    println!("saved_messages_03: Device C load_saved_message_tags over 415+ events took {elapsed_c_ms} ms");

    assert_eq!(
        loaded_c
            .iter()
            .find(|d| d.event_id == m1_event_id)
            .map(|d| d.tags.clone()),
        Some(vec![ancient_en, ancient_fa]),
        "Device C must read ancient tag past 400 events"
    );
    assert_eq!(
        loaded_c
            .iter()
            .find(|d| d.event_id == last_event_id)
            .map(|d| d.tags.clone()),
        Some(vec!["fresh_tag".to_string()]),
        "Device C must read fresh tag from Device B"
    );

    let _ = matrix_api::logout().await;
    let _ = std::fs::remove_dir_all(&dir_a);
    let _ = std::fs::remove_dir_all(&dir_b);
    let _ = std::fs::remove_dir_all(&dir_a_check);
    Ok(())
}
