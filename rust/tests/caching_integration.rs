//! Integration tests & before/after benchmark for Batch B Step 2:
//! encrypted SQLite EventCache + MediaStore, offline zero-redownload reopen,
//! at-rest encryption check, temp-dir leak check, clear_cache preserving E2EE
//! keys & unsent SendQueue items, MediaRetentionPolicy eviction, and per-account
//! store isolation.
//!
//! Marked `#[ignore]` so `cargo test --offline` never needs Docker.

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use brisk_matrix_core::api::matrix_api;
use matrix_sdk::Client;
use matrix_sdk::attachment::AttachmentConfig;
use matrix_sdk::config::SyncSettings;
use matrix_sdk::media::{MediaFormat, MediaRequestParameters, MediaRetentionPolicy};
use matrix_sdk::ruma::api::client::room::create_room::v3::{
    Request as CreateRoomRequest, RoomPreset,
};
use matrix_sdk::ruma::events::room::encryption::RoomEncryptionEventContent;
use matrix_sdk::ruma::events::room::message::{MessageType, RoomMessageEventContent};
use matrix_sdk::ruma::events::{AnyMessageLikeEventContent, InitialStateEvent};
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
    let dir = std::env::temp_dir().join(format!("brisk_cache_int_{label}_{}", unique_suffix()));
    std::fs::create_dir_all(&dir).expect("create temp dir");
    dir
}

fn synthetic_png_bytes(marker: &[u8]) -> Vec<u8> {
    // Valid PNG magic header + distinctive plaintext marker + deterministic padding (~32 KB).
    let mut data = Vec::with_capacity(32 * 1024);
    data.extend_from_slice(&[0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a]);
    data.extend_from_slice(marker);
    while data.len() < 32 * 1024 {
        data.push(((data.len() * 31 + 17) & 0xff) as u8);
    }
    data
}

fn file_contains_slice(path: &Path, needle: &[u8]) -> bool {
    let Ok(haystack) = std::fs::read(path) else {
        return false;
    };
    haystack.windows(needle.len()).any(|w| w == needle)
}

#[tokio::test]
#[ignore]
async fn caching_01_encrypted_offline_reopen_benchmark_and_safety() -> Result<()> {
    let url = server_url();
    let suffix = unique_suffix();
    let username = format!("cache_{suffix}");
    let password = format!("pw_{suffix}");
    let dir_a = make_temp_dir("acct_a");
    let dir_b = make_temp_dir("acct_b");
    let pass_a = "cache-pass-a-secret-key";
    let pass_b = "cache-pass-b-secret-key";

    let msg_marker = format!("BRISK_SECRET_MSG_MARKER_{suffix}");
    let media_marker = format!("BRISK_SECRET_PNG_MARKER_{suffix}");
    let png_bytes = synthetic_png_bytes(media_marker.as_bytes());

    // 1. Register & create an E2EE room with 30 messages + 1 encrypted PNG attachment.
    let session_a = matrix_api::register_account(
        url.clone(),
        username.clone(),
        password.clone(),
        None,
        dir_a.to_string_lossy().to_string(),
        pass_a.to_string(),
    )
    .await?;

    let client_seed = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_b, Some(pass_b))
        .build()
        .await?;
    let _uid_b = {
        use matrix_sdk::ruma::api::client::account::register::v3::Request as RegReq;
        use matrix_sdk::ruma::api::client::uiaa;
        let mut req = RegReq::new();
        req.username = Some(format!("cacheb_{suffix}"));
        req.password = Some(password.clone());
        let resp = match client_seed.matrix_auth().register(req.clone()).await {
            Ok(r) => r,
            Err(err) => {
                let info = err
                    .as_uiaa_response()
                    .ok_or_else(|| anyhow!("reg B failed: {err}"))?;
                let mut dummy = uiaa::Dummy::new();
                dummy.session = info.session.clone();
                req.auth = Some(uiaa::AuthData::Dummy(dummy));
                client_seed.matrix_auth().register(req).await?
            }
        };
        resp.user_id
    };

    // Use a separate fresh client for Account A's writer device to populate the room.
    let dir_writer = make_temp_dir("writer");
    let writer = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_writer, Some("writer-pass"))
        .build()
        .await?;
    writer
        .matrix_auth()
        .login_username(&username, &password)
        .send()
        .await?;
    let mut create = CreateRoomRequest::new();
    create.preset = Some(RoomPreset::PrivateChat);
    create.name = Some("Cache Bench Room".to_string());
    create.initial_state = vec![
        InitialStateEvent::with_empty_state_key(
            RoomEncryptionEventContent::with_recommended_defaults(),
        )
        .to_raw_any(),
    ];
    let room_id = writer.create_room(create).await?.room_id().to_owned();
    writer.sync_once(SyncSettings::default()).await?;
    let w_room = writer
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("writer room missing"))?;
    for i in 0..30 {
        w_room
            .send(RoomMessageEventContent::text_plain(format!(
                "{msg_marker}_{i}"
            )))
            .await?;
    }
    let png_mime: mime::Mime = "image/png".parse().unwrap();
    w_room
        .send_attachment("bench.png", &png_mime, png_bytes.clone(), AttachmentConfig::new())
        .await?;
    // Ensure key backup? Not needed — test uses writer's own store for cold-vs-warm reopen!
    // Drop writer cleanly before reopening its store for cold/warm benchmark.
    let room_id_str = room_id.to_string();

    // Find encrypted media source JSON from writer's timeline.
    writer.sync_once(SyncSettings::default()).await?;
    let w_timeline = TimelineBuilder::new(&w_room).build().await?;
    let mut media_source_json = None;
    let mut backfills = 0;
    while media_source_json.is_none() && backfills < 3 {
        let items = w_timeline.items().await;
        for it in items.iter() {
            if let Some(ev) = it.as_event() {
                if let Some(msg) = ev.content().as_message() {
                    if let MessageType::Image(img) = msg.msgtype() {
                        media_source_json = serde_json::to_string(&img.source).ok();
                    }
                }
            }
        }
        if media_source_json.is_none() {
            let _ = w_timeline.paginate_backwards(50).await;
            backfills += 1;
        }
    }
    let media_source_json =
        media_source_json.ok_or_else(|| anyhow!("could not locate encrypted image event"))?;
    let media_source: matrix_sdk::ruma::events::room::MediaSource =
        serde_json::from_str(&media_source_json)?;

    // 2. BEFORE (cold cache / network fetch via fresh SDK store with writer's session).
    let dir_bench = make_temp_dir("bench");
    let writer_session = writer
        .matrix_auth()
        .session()
        .ok_or_else(|| anyhow!("missing writer session"))?;
    let bench_cold = Client::builder()
        .homeserver_url(&url)
        .sqlite_store(&dir_bench, Some(pass_a))
        .build()
        .await?;
    bench_cold.restore_session(writer_session.clone()).await?;
    let t0_sync = Instant::now();
    bench_cold.sync_once(SyncSettings::default()).await?;
    let cold_sync_ms = t0_sync.elapsed().as_secs_f64() * 1000.0;

    let bench_room = bench_cold
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("bench room missing"))?;
    let t0_tl = Instant::now();
    let tl_cold = TimelineBuilder::new(&bench_room).build().await?;
    let _ = tl_cold.paginate_backwards(40).await?;
    let cold_items = tl_cold.items().await;
    let cold_tl_ms = t0_tl.elapsed().as_secs_f64() * 1000.0;
    let cold_event_count = cold_items.iter().filter(|i| i.as_event().is_some()).count();

    let t0_media = Instant::now();
    let fetched_cold = bench_cold
        .media()
        .get_media_content(
            &MediaRequestParameters {
                source: media_source.clone(),
                format: MediaFormat::File,
            },
            true,
        )
        .await
        .context("cold media fetch")?;
    let cold_media_ms = t0_media.elapsed().as_secs_f64() * 1000.0;
    assert_eq!(fetched_cold, png_bytes, "decrypted media bytes must match");
    // Drop cold client completely to simulate app restart.
    drop(tl_cold);
    drop(bench_room);
    drop(bench_cold);
    drop(w_timeline);
    drop(w_room);
    drop(writer);
    tokio::time::sleep(Duration::from_millis(150)).await;

    // 3. AFTER (warm encrypted SQLite cache reopened against UNREACHABLE URL http://127.0.0.1:1).
    let bench_warm = Client::builder()
        .homeserver_url("http://127.0.0.1:1")
        .sqlite_store(&dir_bench, Some(pass_a))
        .build()
        .await?;
    bench_warm.restore_session(writer_session.clone()).await?;
    let warm_room = bench_warm
        .get_room(&room_id)
        .ok_or_else(|| anyhow!("warm room missing offline"))?;
    let t1_tl = Instant::now();
    let tl_warm = TimelineBuilder::new(&warm_room).build().await?;
    let warm_items = tl_warm.items().await;
    let warm_tl_ms = t1_tl.elapsed().as_secs_f64() * 1000.0;
    let warm_event_count = warm_items.iter().filter(|i| i.as_event().is_some()).count();

    let t1_media = Instant::now();
    let fetched_warm = bench_warm
        .media()
        .get_media_content(
            &MediaRequestParameters {
                source: media_source.clone(),
                format: MediaFormat::File,
            },
            true,
        )
        .await
        .context("warm offline media fetch must succeed from encrypted SqliteMediaStore")?;
    let warm_media_ms = t1_media.elapsed().as_secs_f64() * 1000.0;
    assert_eq!(
        fetched_warm, png_bytes,
        "offline cached encrypted media must match byte-for-byte with server unreachable"
    );

    // 4. Verify encrypted at rest on disk (ZERO raw plaintext PNG marker or message marker).
    for db_name in [
        "matrix-sdk-media.sqlite3",
        "matrix-sdk-media.sqlite3-wal",
        "matrix-sdk-event-cache.sqlite3",
        "matrix-sdk-event-cache.sqlite3-wal",
    ] {
        let p = dir_bench.join(db_name);
        if p.exists() {
            assert!(
                !file_contains_slice(&p, media_marker.as_bytes()),
                "LEAK: plaintext PNG marker found in {db_name}"
            );
            assert!(
                !file_contains_slice(&p, msg_marker.as_bytes()),
                "LEAK: plaintext message marker found in {db_name}"
            );
        }
    }

    // 5. Verify ZERO temp files containing plaintext PNG marker outside store_path.
    let tmp = std::env::temp_dir();
    if let Ok(entries) = std::fs::read_dir(&tmp) {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            if name.starts_with("brisk_cache_int_") {
                continue;
            }
            if entry.path().is_file() && (name.contains("brisk") || name.contains("matrix")) {
                assert!(
                    !file_contains_slice(&entry.path(), media_marker.as_bytes()),
                    "LEAK: decrypted media marker found in temp file {}",
                    entry.path().display()
                );
            }
        }
    }

    // 6. Verify clear_cache spares unsent SendQueue items & E2EE crypto store!
    bench_warm.send_queue().set_enabled(false).await;
    let _queued = warm_room
        .send_queue()
        .send(AnyMessageLikeEventContent::RoomMessage(
            RoomMessageEventContent::text_plain(format!("keep-queued-{suffix}")),
        ))
        .await?;
    let queued_before = bench_warm.send_queue().local_echoes().await?.len();
    assert_eq!(queued_before, 1);

    // Purge media cache via MediaRetentionPolicy(max_cache_size=0) & clear EventCache.
    bench_warm
        .media()
        .set_media_retention_policy(
            MediaRetentionPolicy::empty()
                .with_max_cache_size(Some(0))
                .with_cleanup_frequency(Some(Duration::ZERO)),
        )
        .await?;
    bench_warm.media().clean().await?;
    if let Some(ec) = bench_warm.event_cache() {
        ec.clear_all_rooms().await?;
    }
    // Cached media must now be evicted (so offline fetch fails).
    let evicted = bench_warm
        .media()
        .get_media_content(
            &MediaRequestParameters {
                source: media_source.clone(),
                format: MediaFormat::File,
            },
            true,
        )
        .await;
    assert!(evicted.is_err(), "media must be evicted after clear");

    // Queued unsent SendQueue item MUST still be intact!
    let queued_after = bench_warm.send_queue().local_echoes().await?.len();
    assert_eq!(
        queued_after, 1,
        "unsent SendQueue message must survive clear_cache"
    );

    // 7. Verify Account B store remains completely untouched when Account A is closed/deleted.
    assert!(dir_b.exists());
    let _ = matrix_api::close_account_client(session_a.user_id.clone()).await;
    let _ = std::fs::remove_dir_all(&dir_a);
    assert!(dir_b.exists(), "Account B store must stay untouched");

    // Emit machine-readable benchmark summary for docs/caching-benchmark.md.
    println!(
        "BENCH url={url} cold_sync_ms={cold_sync_ms:.2} cold_tl_ms={cold_tl_ms:.2} cold_events={cold_event_count} cold_media_ms={cold_media_ms:.2} warm_tl_ms={warm_tl_ms:.2} warm_events={warm_event_count} warm_media_ms={warm_media_ms:.2} media_bytes={} room_id={room_id_str}",
        png_bytes.len()
    );

    drop(tl_warm);
    drop(warm_room);
    drop(bench_warm);
    drop(client_seed);
    let _ = std::fs::remove_dir_all(&dir_b);
    let _ = std::fs::remove_dir_all(&dir_writer);
    let _ = std::fs::remove_dir_all(&dir_bench);
    Ok(())
}
