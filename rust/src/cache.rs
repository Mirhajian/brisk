use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use matrix_sdk::media::MediaRetentionPolicy;
use matrix_sdk::ruma::{OwnedMxcUri, OwnedRoomId};
use matrix_sdk::store::{StateStoreDataKey, StateStoreDataValue};
use matrix_sdk::{Client, ComposerDraft, ComposerDraftType};
use serde::{Deserialize, Serialize};

use crate::engine;

use crate::api::matrix_api::{CacheUsageDto, RoomCacheUsageDto};

const POLICY_FILENAME: &str = "brisk_cache_policy.json";
const INDEX_FILENAME: &str = "brisk_cache_index.json";
const DRAFTS_STORE_ROOM_ID: &str = "!brisk_drafts:brisk.local";

pub const DEFAULT_MAX_CACHE_SIZE_MB: u64 = 512;
pub const DEFAULT_MAX_FILE_SIZE_MB: u64 = 50;
pub const DEFAULT_EXPIRY_DAYS: u32 = 30;
pub const DEFAULT_CLEANUP_FREQUENCY_HOURS: u64 = 24;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub(crate) struct CachePolicyConfig {
    pub max_cache_size_mb: u64,
    pub max_file_size_mb: u64,
    pub expiry_days: u32,
    pub cleanup_frequency_hours: u64,
}

impl Default for CachePolicyConfig {
    fn default() -> Self {
        Self {
            max_cache_size_mb: DEFAULT_MAX_CACHE_SIZE_MB,
            max_file_size_mb: DEFAULT_MAX_FILE_SIZE_MB,
            expiry_days: DEFAULT_EXPIRY_DAYS,
            cleanup_frequency_hours: DEFAULT_CLEANUP_FREQUENCY_HOURS,
        }
    }
}

impl CachePolicyConfig {
    pub(crate) fn to_sdk_policy(&self) -> MediaRetentionPolicy {
        let mut p = MediaRetentionPolicy::empty();
        if self.max_cache_size_mb > 0 {
            p = p.with_max_cache_size(Some(self.max_cache_size_mb * 1024 * 1024));
        }
        if self.max_file_size_mb > 0 {
            p = p.with_max_file_size(Some(self.max_file_size_mb * 1024 * 1024));
        }
        if self.expiry_days > 0 {
            p = p.with_last_access_expiry(Some(Duration::from_secs(
                self.expiry_days as u64 * 86_400,
            )));
        }
        if self.cleanup_frequency_hours > 0 {
            p = p.with_cleanup_frequency(Some(Duration::from_secs(
                self.cleanup_frequency_hours * 3_600,
            )));
        }
        p
    }
}

/// Metadata-only cache index entry.
///
/// Security contract: NEVER stores plaintext message bodies, decrypted media
/// bytes, filenames, or Matrix file decryption keys/IVs (`key`/`iv` from
/// `EncryptedFile`). Stores only an opaque hash, public `mxc://` URI (for
/// per-room removal via `remove_media_content_for_uri`), room ID, kind, size,
/// and last-access timestamp.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct CacheIndexEntry {
    key_hash: String,
    #[serde(default)]
    mxc_uri: Option<String>,
    room_id: String,
    media_kind: String,
    byte_size: u64,
    last_access_ms: i64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct CacheIndex {
    entries: HashMap<String, CacheIndexEntry>,
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64
}

fn fnv1a_hex(input: &str) -> String {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for b in input.as_bytes() {
        hash ^= *b as u64;
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{hash:016x}")
}

pub(crate) fn extract_mxc_uri_from_source_json(source_json: &str) -> Option<String> {
    let val: serde_json::Value = serde_json::from_str(source_json).ok()?;
    let url = val
        .get("url")
        .or_else(|| val.get("file").and_then(|f| f.get("url")))
        .and_then(|v| v.as_str())?
        .trim();
    if url.starts_with("mxc://") {
        Some(url.to_string())
    } else {
        None
    }
}

fn policy_path(store_path: &str) -> PathBuf {
    Path::new(store_path).join(POLICY_FILENAME)
}

fn index_path(store_path: &str) -> PathBuf {
    Path::new(store_path).join(INDEX_FILENAME)
}

pub(crate) fn load_policy(store_path: &str) -> CachePolicyConfig {
    let path = policy_path(store_path);
    std::fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

pub(crate) fn save_policy(store_path: &str, cfg: &CachePolicyConfig) -> Result<()> {
    let path = policy_path(store_path);
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).ok();
    }
    let payload = serde_json::to_string_pretty(cfg).context("serialize cache policy")?;
    std::fs::write(path, payload).context("write cache policy")?;
    Ok(())
}

fn load_index(store_path: &str) -> CacheIndex {
    let path = index_path(store_path);
    std::fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

fn save_index(store_path: &str, idx: &CacheIndex) {
    let path = index_path(store_path);
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    if let Ok(payload) = serde_json::to_string(idx) {
        let tmp = path.with_extension("json.tmp");
        if std::fs::write(&tmp, &payload).is_ok() {
            if std::fs::rename(&tmp, &path).is_err() {
                let _ = std::fs::write(&path, &payload);
                let _ = std::fs::remove_file(&tmp);
            }
        }
    }
}

fn normalize_media_kind(raw: Option<&str>) -> String {
    match raw.map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        Some("image") => "image".to_string(),
        Some("video") => "video".to_string(),
        Some("audio") => "audio".to_string(),
        Some("avatar") => "avatar".to_string(),
        _ => "file".to_string(),
    }
}

pub(crate) fn record_media_entry(
    store_path: &str,
    lookup_key: &str,
    mxc_uri: Option<String>,
    room_id: Option<&str>,
    media_kind: Option<&str>,
    byte_size: u64,
) {
    if store_path.is_empty() || lookup_key.is_empty() {
        return;
    }
    let key_hash = fnv1a_hex(lookup_key);
    let mut idx = load_index(store_path);
    let entry = CacheIndexEntry {
        key_hash: key_hash.clone(),
        mxc_uri,
        room_id: room_id.unwrap_or("").trim().to_string(),
        media_kind: normalize_media_kind(media_kind),
        byte_size,
        last_access_ms: now_ms(),
    };
    idx.entries.insert(key_hash, entry);
    save_index(store_path, &idx);
}

fn sum_db_family_bytes(store_path: &str, db_name: &str) -> u64 {
    let base = Path::new(store_path);
    let mut total = 0u64;
    for suffix in ["", "-wal", "-shm"] {
        let p = base.join(format!("{db_name}{suffix}"));
        if let Ok(meta) = std::fs::metadata(p) {
            total = total.saturating_add(meta.len());
        }
    }
    total
}

fn prune_index_by_policy(store_path: &str, cfg: &CachePolicyConfig) {
    let mut idx = load_index(store_path);
    if cfg.expiry_days > 0 {
        let cutoff = now_ms().saturating_sub(cfg.expiry_days as i64 * 86_400_000);
        idx.entries.retain(|_, e| e.last_access_ms >= cutoff);
    }
    if cfg.max_file_size_mb > 0 {
        let max_file = cfg.max_file_size_mb * 1024 * 1024;
        idx.entries.retain(|_, e| e.byte_size <= max_file);
    }
    if cfg.max_cache_size_mb > 0 {
        let limit = cfg.max_cache_size_mb * 1024 * 1024;
        let mut total: u64 = idx.entries.values().map(|e| e.byte_size).sum();
        if total > limit {
            let mut by_age: Vec<(String, i64, u64)> = idx
                .entries
                .values()
                .map(|e| (e.key_hash.clone(), e.last_access_ms, e.byte_size))
                .collect();
            by_age.sort_by_key(|(_, ts, _)| *ts);
            for (k, _, sz) in by_age {
                if total <= limit {
                    break;
                }
                idx.entries.remove(&k);
                total = total.saturating_sub(sz);
            }
        }
    }
    save_index(store_path, &idx);
}

pub(crate) async fn apply_policy_for_client(client: &Client, store_path: &str) {
    if store_path.is_empty() {
        return;
    }
    let cfg = load_policy(store_path);
    let _ = client
        .media()
        .set_media_retention_policy(cfg.to_sdk_policy())
        .await;
}

pub(crate) fn compute_cache_usage_from_disk(store_path: &str) -> CacheUsageDto {
    let cfg = load_policy(store_path);
    let idx = load_index(store_path);

    let messages_bytes = sum_db_family_bytes(store_path, "matrix-sdk-event-cache.sqlite3");
    let media_db_bytes = sum_db_family_bytes(store_path, "matrix-sdk-media.sqlite3");

    let mut images_bytes = 0u64;
    let mut videos_bytes = 0u64;
    let mut audio_bytes = 0u64;
    let mut files_bytes = 0u64;
    let mut avatars_bytes = 0u64;
    let mut by_room_map: HashMap<String, (u64, u32)> = HashMap::new();

    for e in idx.entries.values() {
        match e.media_kind.as_str() {
            "image" => images_bytes = images_bytes.saturating_add(e.byte_size),
            "video" => videos_bytes = videos_bytes.saturating_add(e.byte_size),
            "audio" => audio_bytes = audio_bytes.saturating_add(e.byte_size),
            "avatar" => avatars_bytes = avatars_bytes.saturating_add(e.byte_size),
            _ => files_bytes = files_bytes.saturating_add(e.byte_size),
        }
        if !e.room_id.is_empty() {
            let entry = by_room_map.entry(e.room_id.clone()).or_insert((0, 0));
            entry.0 = entry.0.saturating_add(e.byte_size);
            entry.1 = entry.1.saturating_add(1);
        }
    }

    let indexed_media = images_bytes
        .saturating_add(videos_bytes)
        .saturating_add(audio_bytes)
        .saturating_add(files_bytes)
        .saturating_add(avatars_bytes);
    let other_media_bytes = media_db_bytes.saturating_sub(indexed_media);
    let media_total = media_db_bytes.max(indexed_media);
    let total_bytes = messages_bytes.saturating_add(media_total);

    let mut by_room: Vec<RoomCacheUsageDto> = by_room_map
        .into_iter()
        .map(|(room_id, (total_bytes, item_count))| RoomCacheUsageDto {
            room_id,
            total_bytes,
            item_count,
        })
        .collect();
    by_room.sort_by(|a, b| b.total_bytes.cmp(&a.total_bytes).then_with(|| a.room_id.cmp(&b.room_id)));

    CacheUsageDto {
        total_bytes,
        messages_bytes,
        images_bytes,
        videos_bytes,
        audio_bytes,
        files_bytes,
        avatars_bytes,
        other_media_bytes,
        max_cache_size_mb: cfg.max_cache_size_mb,
        expiry_days: cfg.expiry_days,
        by_room,
    }
}

pub(crate) async fn get_cache_usage() -> Result<CacheUsageDto> {
    let store_path = engine::current_store_path()?;
    Ok(compute_cache_usage_from_disk(&store_path))
}

pub(crate) async fn set_cache_policy(
    max_cache_size_mb: u64,
    expiry_days: u32,
) -> Result<CacheUsageDto> {
    let (client, _) = engine::current_client()?;
    let store_path = engine::current_store_path()?;
    let mut cfg = load_policy(&store_path);
    cfg.max_cache_size_mb = max_cache_size_mb;
    cfg.expiry_days = expiry_days;
    save_policy(&store_path, &cfg)?;

    client
        .media()
        .set_media_retention_policy(cfg.to_sdk_policy())
        .await
        .context("failed to apply media retention policy")?;
    let _ = client.media().clean().await;
    if let Ok(store) = client.media_store().lock().await {
        let _ = store.optimize().await;
    }
    prune_index_by_policy(&store_path, &cfg);
    Ok(compute_cache_usage_from_disk(&store_path))
}

pub(crate) async fn clear_cache(
    clear_media: bool,
    clear_messages: bool,
    room_id: Option<String>,
) -> Result<CacheUsageDto> {
    let (client, _, user_id, _epoch) = engine::current_client_with_account()?;
    let store_path = engine::current_store_path()?;
    clear_cache_for_account(
        &client,
        &user_id,
        &store_path,
        clear_media,
        clear_messages,
        room_id,
    )
    .await
}

pub(crate) async fn clear_cache_for_account(
    client: &Client,
    user_id: &str,
    store_path: &str,
    clear_media: bool,
    clear_messages: bool,
    room_id: Option<String>,
) -> Result<CacheUsageDto> {
    let saved_cfg = load_policy(store_path);

    if let Some(target_room) = room_id.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        if clear_media {
            let mut idx = load_index(store_path);
            let mut uris_to_remove: Vec<String> = Vec::new();
            idx.entries.retain(|_, e| {
                if e.room_id == target_room {
                    if let Some(uri) = &e.mxc_uri {
                        uris_to_remove.push(uri.clone());
                    }
                    false
                } else {
                    true
                }
            });
            for uri_str in uris_to_remove {
                let mxc: OwnedMxcUri = uri_str.into();
                let _ = client.media().remove_media_content_for_uri(&mxc).await;
            }
            save_index(store_path, &idx);
            if let Ok(store) = client.media_store().lock().await {
                let _ = store.optimize().await;
            }
        }
        if clear_messages {
            if let Ok(rid) = target_room.parse::<OwnedRoomId>() {
                if let Some(ec) = client.event_cache() {
                    let _ = ec.forget_room(&rid).await;
                }
            }
            engine::remove_account_timeline(user_id, target_room);
            let _ = crate::search_index::clear_index_for_client(
                client,
                user_id,
                Some(target_room),
            )
            .await;
        }
        return Ok(compute_cache_usage_from_disk(store_path));
    }

    if clear_media {
        // Use max_cache_size(Some(0)) so SqliteMediaStore removes all cached
        // media while strictly preserving entries marked IgnoreMediaRetentionPolicy::Yes
        // (such as unsent SendQueue attachments).
        let purge_policy = MediaRetentionPolicy::empty()
            .with_max_cache_size(Some(0))
            .with_cleanup_frequency(Some(Duration::ZERO));
        client
            .media()
            .set_media_retention_policy(purge_policy)
            .await
            .context("failed to set temporary media purge policy")?;
        let clean_res = client.media().clean().await;
        // Always restore the user's configured policy afterwards.
        let _ = client
            .media()
            .set_media_retention_policy(saved_cfg.to_sdk_policy())
            .await;
        clean_res.context("failed to clean media cache")?;
        if let Ok(store) = client.media_store().lock().await {
            let _ = store.optimize().await;
        }
        save_index(store_path, &CacheIndex::default());
    }

    if clear_messages {
        // Only clears EventCache rooms and the encrypted search index; NEVER
        // touches crypto_store, state_store session state, SendQueue, or drafts.
        if let Some(ec) = client.event_cache() {
            ec.clear_all_rooms()
                .await
                .context("failed to clear cached room timelines")?;
        }
        engine::clear_account_timelines(user_id);
        let _ = crate::search_index::clear_index_for_client(client, user_id, None).await;
    }

    Ok(compute_cache_usage_from_disk(store_path))
}

pub(crate) async fn close_account_client(user_id: String) -> Result<()> {
    if user_id.trim().is_empty() {
        return Err(anyhow!("user_id cannot be empty"));
    }
    crate::search_index::evict_memory_index(&user_id);
    if let Some(client) = engine::remove_account_client(&user_id)? {
        crate::api::saved_messages::clear_cached_room_id(&user_id);
        crate::api::send_queue::abort_all_pending_and_disable(&client).await;
    }
    Ok(())
}

/// Persists the active account's serialized per-room drafts inside
/// `matrix-sdk-sqlite`'s encrypted `StateStore` (`StoreCipher` keyed from the
/// account's `storePassphrase`). Never writes plaintext drafts to disk.
pub(crate) async fn save_drafts_json_for_client(
    client: &Client,
    drafts_json: String,
) -> Result<()> {
    let sentinel: OwnedRoomId = DRAFTS_STORE_ROOM_ID
        .parse()
        .context("invalid sentinel drafts room id")?;
    let trimmed = drafts_json.trim();
    if trimmed.is_empty() || trimmed == "{}" {
        client
            .state_store()
            .remove_kv_data(StateStoreDataKey::ComposerDraft(&sentinel, None))
            .await
            .context("failed to remove encrypted drafts from state store")?;
        return Ok(());
    }
    let draft = ComposerDraft {
        plain_text: drafts_json,
        html_text: None,
        draft_type: ComposerDraftType::NewMessage,
        attachments: Vec::new(),
    };
    client
        .state_store()
        .set_kv_data(
            StateStoreDataKey::ComposerDraft(&sentinel, None),
            StateStoreDataValue::ComposerDraft(draft),
        )
        .await
        .context("failed to save encrypted drafts to state store")?;
    Ok(())
}

/// Loads the active account's encrypted drafts JSON from `matrix-sdk-sqlite`'s
/// `StateStore`.
pub(crate) async fn load_drafts_json_for_client(client: &Client) -> Result<Option<String>> {
    let sentinel: OwnedRoomId = DRAFTS_STORE_ROOM_ID
        .parse()
        .context("invalid sentinel drafts room id")?;
    let data = client
        .state_store()
        .get_kv_data(StateStoreDataKey::ComposerDraft(&sentinel, None))
        .await
        .context("failed to load encrypted drafts from state store")?;
    Ok(data
        .and_then(|v| v.into_composer_draft())
        .map(|d| d.plain_text))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extract_mxc_uri_handles_plain_and_encrypted_without_leaking_keys() {
        let plain = r#"{"url":"mxc://example.org/abc123"}"#;
        assert_eq!(
            extract_mxc_uri_from_source_json(plain).as_deref(),
            Some("mxc://example.org/abc123")
        );

        let encrypted = r#"{"file":{"url":"mxc://example.org/enc999","key":{"k":"SECRET_KEY"},"iv":"SECRET_IV"}}"#;
        let uri = extract_mxc_uri_from_source_json(encrypted);
        assert_eq!(uri.as_deref(), Some("mxc://example.org/enc999"));
        assert!(!uri.unwrap().contains("SECRET_KEY"));
    }

    #[test]
    fn metadata_index_never_persists_decryption_keys_or_filenames() {
        let dir = std::env::temp_dir().join(format!("brisk_cache_idx_test_{}", now_ms()));
        std::fs::create_dir_all(&dir).unwrap();
        let sp = dir.to_string_lossy().to_string();

        let secret_source =
            r#"{"file":{"url":"mxc://example.org/secret","key":{"k":"TOP_SECRET_JWK"},"iv":"IV99"}}"#;
        record_media_entry(
            &sp,
            secret_source,
            extract_mxc_uri_from_source_json(secret_source),
            Some("!room1:example.org"),
            Some("image"),
            4096,
        );
        let raw = std::fs::read_to_string(index_path(&sp)).unwrap();
        assert!(!raw.contains("TOP_SECRET_JWK"), "index must never store JWK key");
        assert!(!raw.contains("IV99"), "index must never store IV");

        let usage = compute_cache_usage_from_disk(&sp);
        assert_eq!(usage.images_bytes, 4096);
        assert_eq!(usage.by_room.len(), 1);
        assert_eq!(usage.by_room[0].room_id, "!room1:example.org");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn policy_roundtrips_and_unlimited_maps_to_none() {
        let dir = std::env::temp_dir().join(format!("brisk_cache_pol_test_{}", now_ms()));
        std::fs::create_dir_all(&dir).unwrap();
        let sp = dir.to_string_lossy().to_string();

        let cfg = CachePolicyConfig {
            max_cache_size_mb: 0,
            max_file_size_mb: 50,
            expiry_days: 0,
            cleanup_frequency_hours: 24,
        };
        save_policy(&sp, &cfg).unwrap();
        assert_eq!(load_policy(&sp), cfg);
        let sdk = cfg.to_sdk_policy();
        assert_eq!(sdk.max_cache_size, None);
        assert_eq!(sdk.last_access_expiry, None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn bug_a2_11_clear_cache_messages_evicts_cached_timelines() {
        use std::sync::Arc;
        use matrix_sdk::authentication::matrix::MatrixSession;
        use matrix_sdk::ruma::{OwnedDeviceId, OwnedUserId};
        use matrix_sdk::{RoomInfo, RoomState, SessionMeta, SessionTokens, StateChanges};
        use matrix_sdk_ui::timeline::TimelineBuilder;

        let dir = std::env::temp_dir().join(format!(
            "brisk_cache_tl_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let sp = dir.to_string_lossy().to_string();

        let user_id: OwnedUserId = "@bug_a2_11_cache:example.org".parse().unwrap();
        let device_id: OwnedDeviceId = "BUG_A2_11_DEV".into();
        let room_a_id: OwnedRoomId = "!room_a:example.org".parse().unwrap();
        let room_b_id: OwnedRoomId = "!room_b:example.org".parse().unwrap();

        let make_session = || MatrixSession {
            meta: SessionMeta {
                user_id: user_id.clone(),
                device_id: device_id.clone(),
            },
            tokens: SessionTokens {
                access_token: "tok_bug_a2_11".to_string(),
                refresh_token: None,
            },
        };

        // 1. Seed two joined rooms into the SQLite state store offline.
        {
            let seed_client = Client::builder()
                .homeserver_url("https://example.org")
                .sqlite_store(&dir, None)
                .build()
                .await
                .expect("build seed client");
            seed_client
                .restore_session(make_session())
                .await
                .expect("restore seed session");
            let mut changes = StateChanges::default();
            changes.add_room(RoomInfo::new(&room_a_id, RoomState::Joined));
            changes.add_room(RoomInfo::new(&room_b_id, RoomState::Joined));
            seed_client
                .state_store()
                .save_changes(&changes)
                .await
                .expect("save seeded rooms");
        }

        // 2. Re-open client so both rooms are loaded in memory, build real Timelines,
        //    and register them in AccountSlot.timelines.
        let client = Client::builder()
            .homeserver_url("https://example.org")
            .sqlite_store(&dir, None)
            .build()
            .await
            .expect("build test client");
        client
            .restore_session(make_session())
            .await
            .expect("restore test session");

        let room_a = client.get_room(&room_a_id).expect("room_a loaded");
        let room_b = client.get_room(&room_b_id).expect("room_b loaded");
        let tl_a = Arc::new(
            TimelineBuilder::new(&room_a)
                .build()
                .await
                .expect("build timeline a"),
        );
        let tl_b = Arc::new(
            TimelineBuilder::new(&room_b)
                .build()
                .await
                .expect("build timeline b"),
        );

        let uid_str = engine::insert_test_account_slot(
            client.clone(),
            "example.org".to_string(),
            sp.clone(),
        )
        .expect("insert test account slot");
        assert!(engine::insert_test_timeline(&uid_str, room_a_id.as_str(), tl_a));
        assert!(engine::insert_test_timeline(&uid_str, room_b_id.as_str(), tl_b));
        assert_eq!(engine::cached_timeline_count_for_user(&uid_str), 2);

        // Clearing only media must preserve cached timelines.
        let _ = clear_cache_for_account(&client, &uid_str, &sp, true, false, None)
            .await
            .expect("clear media only");
        assert_eq!(engine::cached_timeline_count_for_user(&uid_str), 2);

        // Room-scoped message clear must evict only that room's cached Timeline.
        let _ = clear_cache_for_account(
            &client,
            &uid_str,
            &sp,
            false,
            true,
            Some(room_a_id.to_string()),
        )
        .await
        .expect("clear room_a messages");
        let room_a_still_cached =
            engine::has_cached_timeline_for_user(&uid_str, room_a_id.as_str());
        let room_b_still_cached =
            engine::has_cached_timeline_for_user(&uid_str, room_b_id.as_str());

        // Global message clear must evict all remaining cached Timelines.
        let _ = clear_cache_for_account(&client, &uid_str, &sp, false, true, None)
            .await
            .expect("clear all messages");
        let remaining_after_global = engine::cached_timeline_count_for_user(&uid_str);

        // Clean up ENGINE slot and temp dir before assertions so hygiene holds on failure.
        let _ = engine::remove_account_client(&uid_str);
        let _ = std::fs::remove_dir_all(&dir);

        assert!(
            !room_a_still_cached,
            "room-scoped clear_cache(clear_messages: true) must evict target room Timeline"
        );
        assert!(
            room_b_still_cached,
            "room-scoped clear_cache(clear_messages: true) must not evict unrelated room Timeline"
        );
        assert_eq!(
            remaining_after_global, 0,
            "global clear_cache(clear_messages: true) must evict all cached Timelines"
        );
    }

    #[tokio::test]
    async fn bug_a2_12_drafts_encrypted_on_disk_roundtrip() {
        let dir = std::env::temp_dir().join(format!(
            "brisk_bug_a2_12_drafts_{}_{}",
            std::process::id(),
            now_ms()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let passphrase = "brisk-test-store-passphrase-a2-12";
        let secret_draft_text = "TOP_SECRET_ENCRYPTED_DRAFT_BODY_9911";
        let secret_reply_body = "SUPER_SECRET_REPLY_SNIPPET_4422";
        let payload = serde_json::json!({
            "!encRoom:example.org": {
                "text": secret_draft_text,
                "replyToEventId": "$ev_secret_1",
                "replyToSender": "Alice",
                "replyToBody": secret_reply_body,
            }
        })
        .to_string();

        // 1. Open encrypted SQLite store with passphrase and save drafts.
        {
            let client = Client::builder()
                .homeserver_url("https://example.org")
                .sqlite_store(&dir, Some(passphrase))
                .build()
                .await
                .expect("build encrypted client");
            save_drafts_json_for_client(&client, payload.clone())
                .await
                .expect("save encrypted drafts");
        }

        // 2. Inspect EVERY file on disk in the store dir: plaintext must NEVER appear!
        let mut inspected_files = 0usize;
        let mut stack = vec![dir.clone()];
        while let Some(cur) = stack.pop() {
            if let Ok(entries) = std::fs::read_dir(&cur) {
                for entry in entries.flatten() {
                    let path = entry.path();
                    if path.is_dir() {
                        stack.push(path);
                    } else if let Ok(bytes) = std::fs::read(&path) {
                        inspected_files += 1;
                        assert!(
                            !bytes
                                .windows(secret_draft_text.len())
                                .any(|w| w == secret_draft_text.as_bytes()),
                            "plaintext draft leaked on disk in {}",
                            path.display()
                        );
                        assert!(
                            !bytes
                                .windows(secret_reply_body.len())
                                .any(|w| w == secret_reply_body.as_bytes()),
                            "plaintext reply snippet leaked on disk in {}",
                            path.display()
                        );
                    }
                }
            }
        }
        assert!(inspected_files > 0, "expected SQLite store files on disk");

        // 3. Reopen encrypted store from disk (simulating cold restart) and verify roundtrip.
        {
            let reopened = Client::builder()
                .homeserver_url("https://example.org")
                .sqlite_store(&dir, Some(passphrase))
                .build()
                .await
                .expect("reopen encrypted client");
            let loaded = load_drafts_json_for_client(&reopened)
                .await
                .expect("load encrypted drafts");
            assert_eq!(loaded.as_deref(), Some(payload.as_str()));

            // Clearing with empty JSON removes the stored draft record.
            save_drafts_json_for_client(&reopened, "{}".to_string())
                .await
                .expect("clear encrypted drafts");
            let after_clear = load_drafts_json_for_client(&reopened)
                .await
                .expect("load after clear");
            assert_eq!(after_clear, None);
        }

        let _ = std::fs::remove_dir_all(&dir);
    }
}
