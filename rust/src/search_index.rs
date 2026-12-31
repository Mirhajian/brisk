use std::collections::HashMap;
use std::sync::Mutex;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::ruma::OwnedRoomId;
use matrix_sdk::store::{StateStoreDataKey, StateStoreDataValue};
use matrix_sdk::{Client, ComposerDraft, ComposerDraftType};
use once_cell::sync::Lazy;
use rusqlite::{Connection, params};
use serde::{Deserialize, Serialize};

use crate::api::matrix_api::{ChatMessageDto, GlobalSearchHitDto, SearchIndexEntryDto};
use crate::engine;

/// Dedicated sentinel room ID stored inside `matrix-sdk-sqlite`'s `StateStore`
/// under `StateStoreDataKey::ComposerDraft`, which encrypts the payload with
/// `StoreCipher` (`XChaCha20Poly1305` keyed from the account's `storePassphrase`).
///
/// SECURITY INVARIANT: No plaintext FTS5 database or unencrypted message tokens
/// are ever written to disk. The SQLite FTS5 virtual table exists strictly in
/// process memory (`Connection::open_in_memory()`), while cold-start persistence
/// stores only encrypted blobs inside `StateStore`.
const FTS_INDEX_STORE_ROOM_ID: &str = "!brisk_fts5_index_v1:brisk.local";

/// Cap persisted & indexed records per account to keep memory and encrypted
/// snapshot serialization bounded.
pub(crate) const MAX_INDEXED_MESSAGES_PER_ACCOUNT: usize = 15_000;

const MAX_QUERY_TOKENS: usize = 24;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
struct IndexedRecord {
    room_id: String,
    event_id: String,
    sender_id: String,
    sender_name: String,
    body: String,
    timestamp_ms: i64,
}

#[derive(Debug, Serialize, Deserialize)]
struct PersistedSearchIndex {
    version: u32,
    records: Vec<IndexedRecord>,
}

struct AccountSearchIndex {
    conn: Connection,
    records: HashMap<(String, String), IndexedRecord>,
    rowids: HashMap<(String, String), i64>,
    hydrated: bool,
}

static SEARCH_INDICES: Lazy<Mutex<HashMap<String, AccountSearchIndex>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

impl AccountSearchIndex {
    fn new() -> Result<Self> {
        let conn = Connection::open_in_memory()
            .context("failed to open in-memory SQLite connection for FTS5 search")?;
        conn.execute_batch(
            "CREATE VIRTUAL TABLE messages_fts USING fts5(
                room_id UNINDEXED,
                event_id UNINDEXED,
                sender_id UNINDEXED,
                sender_name,
                body,
                timestamp_ms UNINDEXED,
                tokenize = 'unicode61'
            );",
        )
        .context("failed to initialize in-memory FTS5 virtual table")?;
        Ok(Self {
            conn,
            records: HashMap::new(),
            rowids: HashMap::new(),
            hydrated: false,
        })
    }

    fn upsert_records(&mut self, incoming: &[IndexedRecord]) -> Result<usize> {
        let mut changed = 0usize;
        if incoming.is_empty() {
            return Ok(0);
        }

        let tx = self
            .conn
            .unchecked_transaction()
            .context("failed to start in-memory FTS5 transaction")?;

        {
            let mut del_stmt = tx
                .prepare_cached("DELETE FROM messages_fts WHERE rowid = ?1")
                .context("failed to prepare FTS5 delete")?;
            let mut ins_stmt = tx
                .prepare_cached(
                    "INSERT INTO messages_fts (room_id, event_id, sender_id, sender_name, body, timestamp_ms)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                )
                .context("failed to prepare FTS5 insert")?;

            for rec in incoming {
                let room_id = rec.room_id.trim();
                let event_id = rec.event_id.trim();
                let body = rec.body.trim();
                if room_id.is_empty() || event_id.is_empty() || body.is_empty() {
                    continue;
                }
                let normalized = IndexedRecord {
                    room_id: room_id.to_string(),
                    event_id: event_id.to_string(),
                    sender_id: rec.sender_id.trim().to_string(),
                    sender_name: rec.sender_name.trim().to_string(),
                    body: rec.body.clone(),
                    timestamp_ms: rec.timestamp_ms,
                };
                let key = (normalized.room_id.clone(), normalized.event_id.clone());
                if self.records.get(&key) == Some(&normalized) {
                    continue;
                }
                if let Some(old_rowid) = self.rowids.remove(&key) {
                    del_stmt
                        .execute(params![old_rowid])
                        .context("failed to delete previous FTS5 row")?;
                }
                ins_stmt
                    .execute(params![
                        &normalized.room_id,
                        &normalized.event_id,
                        &normalized.sender_id,
                        &normalized.sender_name,
                        &normalized.body,
                        normalized.timestamp_ms,
                    ])
                    .context("failed to insert FTS5 row")?;
                let rowid = tx.last_insert_rowid();
                self.rowids.insert(key.clone(), rowid);
                self.records.insert(key, normalized);
                changed += 1;
            }
        }

        // Enforce per-account record cap by evicting oldest messages.
        if self.records.len() > MAX_INDEXED_MESSAGES_PER_ACCOUNT {
            let overflow = self.records.len() - MAX_INDEXED_MESSAGES_PER_ACCOUNT;
            let mut by_age: Vec<((String, String), i64)> = self
                .records
                .iter()
                .map(|(k, v)| (k.clone(), v.timestamp_ms))
                .collect();
            by_age.sort_by(|a, b| a.1.cmp(&b.1).then_with(|| a.0.cmp(&b.0)));

            let mut del_stmt = tx
                .prepare_cached("DELETE FROM messages_fts WHERE rowid = ?1")
                .context("failed to prepare FTS5 eviction delete")?;
            for (key, _) in by_age.into_iter().take(overflow) {
                self.records.remove(&key);
                if let Some(rowid) = self.rowids.remove(&key) {
                    del_stmt
                        .execute(params![rowid])
                        .context("failed to evict oldest FTS5 row")?;
                }
            }
        }

        tx.commit().context("failed to commit FTS5 transaction")?;
        Ok(changed)
    }

    fn remove_room(&mut self, room_id: &str) -> Result<usize> {
        let keys: Vec<(String, String)> = self
            .records
            .keys()
            .filter(|(rid, _)| rid == room_id)
            .cloned()
            .collect();
        if keys.is_empty() {
            return Ok(0);
        }
        let tx = self
            .conn
            .unchecked_transaction()
            .context("failed to start FTS5 room removal transaction")?;
        {
            let mut del_stmt = tx
                .prepare_cached("DELETE FROM messages_fts WHERE rowid = ?1")
                .context("failed to prepare FTS5 room delete")?;
            for key in &keys {
                self.records.remove(key);
                if let Some(rowid) = self.rowids.remove(key) {
                    del_stmt
                        .execute(params![rowid])
                        .context("failed to delete room FTS5 row")?;
                }
            }
        }
        tx.commit()
            .context("failed to commit FTS5 room removal transaction")?;
        Ok(keys.len())
    }

    fn clear(&mut self) -> Result<()> {
        self.conn
            .execute("DELETE FROM messages_fts", [])
            .context("failed to clear FTS5 table")?;
        self.records.clear();
        self.rowids.clear();
        Ok(())
    }

    fn search(
        &self,
        query: &str,
        room_id: Option<&str>,
        limit: u32,
    ) -> Result<Vec<GlobalSearchHitDto>> {
        let Some(fts_query) = sanitize_fts5_query(query) else {
            return Ok(Vec::new());
        };
        let limit_i64 = limit.clamp(1, 200) as i64;
        let room_filter = room_id.map(str::trim).filter(|s| !s.is_empty());

        let mut hits = Vec::new();
        if let Some(rid) = room_filter {
            let mut stmt = self
                .conn
                .prepare(
                    "SELECT room_id, event_id, sender_id, sender_name, body,
                            snippet(messages_fts, 4, '', '', '...', 16) AS snip,
                            timestamp_ms
                     FROM messages_fts
                     WHERE messages_fts MATCH ?1 AND room_id = ?2
                     ORDER BY timestamp_ms DESC, bm25(messages_fts) ASC
                     LIMIT ?3",
                )
                .context("failed to prepare room-scoped FTS5 search")?;
            let rows = stmt
                .query_map(params![fts_query, rid, limit_i64], map_hit_row)
                .context("failed to execute room-scoped FTS5 search")?;
            for row in rows {
                hits.push(row.context("failed to read FTS5 hit row")?);
            }
        } else {
            let mut stmt = self
                .conn
                .prepare(
                    "SELECT room_id, event_id, sender_id, sender_name, body,
                            snippet(messages_fts, 4, '', '', '...', 16) AS snip,
                            timestamp_ms
                     FROM messages_fts
                     WHERE messages_fts MATCH ?1
                     ORDER BY timestamp_ms DESC, bm25(messages_fts) ASC
                     LIMIT ?2",
                )
                .context("failed to prepare global FTS5 search")?;
            let rows = stmt
                .query_map(params![fts_query, limit_i64], map_hit_row)
                .context("failed to execute global FTS5 search")?;
            for row in rows {
                hits.push(row.context("failed to read FTS5 hit row")?);
            }
        }
        Ok(hits)
    }

    fn snapshot_records(&self) -> Vec<IndexedRecord> {
        let mut list: Vec<IndexedRecord> = self.records.values().cloned().collect();
        list.sort_by(|a, b| {
            b.timestamp_ms
                .cmp(&a.timestamp_ms)
                .then_with(|| a.room_id.cmp(&b.room_id))
                .then_with(|| a.event_id.cmp(&b.event_id))
        });
        list
    }
}

fn map_hit_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<GlobalSearchHitDto> {
    let body: String = row.get(4)?;
    let raw_snippet: Option<String> = row.get(5)?;
    let snippet = raw_snippet
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| body.clone());
    Ok(GlobalSearchHitDto {
        room_id: row.get(0)?,
        event_id: row.get(1)?,
        sender_id: row.get(2)?,
        sender_name: row.get(3)?,
        body,
        snippet,
        timestamp_ms: row.get(6)?,
    })
}

/// Sanitizes arbitrary user search input into a safe SQLite FTS5 `MATCH` query
/// with prefix matching (`"token"*`) across Latin, Persian/Arabic, and other
/// Unicode scripts.
///
/// Punctuation, unbalanced quotes, and FTS5 boolean operators (`AND`, `OR`,
/// `NOT`, `NEAR`, `*`, `:`, `^`, `(`, `)`) can never cause an SQLite syntax
/// error because every token is extracted strictly from Unicode alphanumeric
/// runs and quoted as a literal prefix phrase.
pub(crate) fn sanitize_fts5_query(raw: &str) -> Option<String> {
    let mut tokens: Vec<String> = Vec::new();
    let mut current = String::new();

    for ch in raw.chars() {
        if ch.is_alphanumeric() {
            current.push(ch);
        } else if !current.is_empty() {
            tokens.push(std::mem::take(&mut current));
            if tokens.len() >= MAX_QUERY_TOKENS {
                break;
            }
        }
    }
    if !current.is_empty() && tokens.len() < MAX_QUERY_TOKENS {
        tokens.push(current);
    }

    if tokens.is_empty() {
        return None;
    }

    let query = tokens
        .into_iter()
        .map(|tok| format!("\"{}\"*", tok.replace('"', "")))
        .collect::<Vec<_>>()
        .join(" ");
    Some(query)
}

fn sentinel_room_id() -> Result<OwnedRoomId> {
    FTS_INDEX_STORE_ROOM_ID
        .parse()
        .context("invalid sentinel FTS5 search index room id")
}

async fn load_persisted_records(client: &Client) -> Result<Vec<IndexedRecord>> {
    let sentinel = sentinel_room_id()?;
    let data = client
        .state_store()
        .get_kv_data(StateStoreDataKey::ComposerDraft(&sentinel, None))
        .await
        .context("failed to load encrypted search index from state store")?;
    let Some(json) = data
        .and_then(|v| v.into_composer_draft())
        .map(|d| d.plain_text)
    else {
        return Ok(Vec::new());
    };
    if json.trim().is_empty() {
        return Ok(Vec::new());
    }
    match serde_json::from_str::<PersistedSearchIndex>(&json) {
        Ok(parsed) => Ok(parsed.records),
        Err(_) => Ok(Vec::new()),
    }
}

async fn save_persisted_records(client: &Client, records: Vec<IndexedRecord>) -> Result<()> {
    let sentinel = sentinel_room_id()?;
    if records.is_empty() {
        client
            .state_store()
            .remove_kv_data(StateStoreDataKey::ComposerDraft(&sentinel, None))
            .await
            .context("failed to remove encrypted search index from state store")?;
        return Ok(());
    }
    let payload = serde_json::to_string(&PersistedSearchIndex {
        version: 1,
        records,
    })
    .context("failed to serialize search index snapshot")?;
    let draft = ComposerDraft {
        plain_text: payload,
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
        .context("failed to persist encrypted search index to state store")?;
    Ok(())
}

async fn ensure_hydrated_for_client(client: &Client, user_id: &str) -> Result<()> {
    let already_hydrated = {
        let map = SEARCH_INDICES
            .lock()
            .map_err(|_| anyhow!("search index lock poisoned"))?;
        map.get(user_id).is_some_and(|idx| idx.hydrated)
    };
    if already_hydrated {
        return Ok(());
    }

    let persisted = load_persisted_records(client).await?;
    let mut map = SEARCH_INDICES
        .lock()
        .map_err(|_| anyhow!("search index lock poisoned"))?;
    let idx = match map.entry(user_id.to_string()) {
        std::collections::hash_map::Entry::Occupied(e) => e.into_mut(),
        std::collections::hash_map::Entry::Vacant(e) => e.insert(AccountSearchIndex::new()?),
    };
    if !idx.hydrated {
        if !persisted.is_empty() {
            idx.upsert_records(&persisted)?;
        }
        idx.hydrated = true;
    }
    Ok(())
}

pub(crate) async fn index_entries_for_client(
    client: &Client,
    user_id: &str,
    room_id: &str,
    entries: Vec<SearchIndexEntryDto>,
) -> Result<usize> {
    ensure_hydrated_for_client(client, user_id).await?;
    let fallback_room = room_id.trim();
    let records: Vec<IndexedRecord> = entries
        .into_iter()
        .map(|e| IndexedRecord {
            room_id: if e.room_id.trim().is_empty() {
                fallback_room.to_string()
            } else {
                e.room_id
            },
            event_id: e.event_id,
            sender_id: e.sender_id,
            sender_name: e.sender_name,
            body: e.body,
            timestamp_ms: e.timestamp_ms,
        })
        .collect();

    let (changed, snapshot) = {
        let mut map = SEARCH_INDICES
            .lock()
            .map_err(|_| anyhow!("search index lock poisoned"))?;
        let idx = match map.entry(user_id.to_string()) {
            std::collections::hash_map::Entry::Occupied(e) => e.into_mut(),
            std::collections::hash_map::Entry::Vacant(e) => e.insert(AccountSearchIndex::new()?),
        };
        let changed = idx.upsert_records(&records)?;
        let snapshot = if changed > 0 {
            Some(idx.snapshot_records())
        } else {
            None
        };
        (changed, snapshot)
    };

    if let Some(records_to_save) = snapshot {
        save_persisted_records(client, records_to_save).await?;
    }
    Ok(changed)
}

pub(crate) async fn index_chat_messages_for_client(
    client: &Client,
    user_id: &str,
    room_id: &str,
    msgs: &[ChatMessageDto],
) -> Result<usize> {
    let entries: Vec<SearchIndexEntryDto> = msgs
        .iter()
        .filter(|m| {
            !m.is_local_echo
                && m.call_kind.is_none()
                && m.system_event_kind.is_none()
                && !m.body.trim().is_empty()
                && m.id.starts_with('$')
        })
        .map(|m| SearchIndexEntryDto {
            room_id: m.room_id.clone(),
            event_id: m.id.clone(),
            sender_id: m.sender_id.clone(),
            sender_name: m.sender_name.clone(),
            body: m.body.clone(),
            timestamp_ms: m.timestamp_ms,
        })
        .collect();
    if entries.is_empty() {
        return Ok(0);
    }
    index_entries_for_client(client, user_id, room_id, entries).await
}

pub(crate) async fn search_for_client(
    client: &Client,
    user_id: &str,
    query: &str,
    room_id: Option<&str>,
    limit: u32,
) -> Result<Vec<GlobalSearchHitDto>> {
    ensure_hydrated_for_client(client, user_id).await?;
    let map = SEARCH_INDICES
        .lock()
        .map_err(|_| anyhow!("search index lock poisoned"))?;
    let Some(idx) = map.get(user_id) else {
        return Ok(Vec::new());
    };
    idx.search(query, room_id, limit)
}

pub(crate) async fn clear_index_for_client(
    client: &Client,
    user_id: &str,
    room_id: Option<&str>,
) -> Result<()> {
    if let Some(rid) = room_id.map(str::trim).filter(|s| !s.is_empty()) {
        ensure_hydrated_for_client(client, user_id).await?;
        let snapshot = {
            let mut map = SEARCH_INDICES
                .lock()
                .map_err(|_| anyhow!("search index lock poisoned"))?;
            if let Some(idx) = map.get_mut(user_id) {
                let removed = idx.remove_room(rid)?;
                if removed > 0 {
                    Some(idx.snapshot_records())
                } else {
                    None
                }
            } else {
                None
            }
        };
        if let Some(remaining) = snapshot {
            save_persisted_records(client, remaining).await?;
        }
        return Ok(());
    }

    {
        let mut map = SEARCH_INDICES
            .lock()
            .map_err(|_| anyhow!("search index lock poisoned"))?;
        if let Some(idx) = map.get_mut(user_id) {
            idx.clear()?;
            idx.hydrated = true;
        }
    }
    save_persisted_records(client, Vec::new()).await?;
    Ok(())
}

pub(crate) fn evict_memory_index(user_id: &str) {
    if let Ok(mut map) = SEARCH_INDICES.lock() {
        map.remove(user_id);
    }
}

pub(crate) async fn index_messages_for_search(
    room_id: String,
    messages: Vec<SearchIndexEntryDto>,
) -> Result<()> {
    let (client, _, user_id, _) = engine::current_client_with_account()?;
    let _ = index_entries_for_client(&client, &user_id, &room_id, messages).await?;
    Ok(())
}

pub(crate) async fn search_global_messages(
    query: String,
    room_id: Option<String>,
    limit: u32,
) -> Result<Vec<GlobalSearchHitDto>> {
    let (client, _, user_id, _) = engine::current_client_with_account()?;
    search_for_client(&client, &user_id, &query, room_id.as_deref(), limit).await
}

pub(crate) async fn clear_global_search_index() -> Result<()> {
    let (client, _, user_id, _) = engine::current_client_with_account()?;
    clear_index_for_client(&client, &user_id, None).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn unique_temp_dir(label: &str) -> std::path::PathBuf {
        let ns = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "brisk_fts5_{label}_{}_{}",
            std::process::id(),
            ns
        ));
        std::fs::create_dir_all(&dir).expect("create temp dir");
        dir
    }

    fn rec(
        room_id: &str,
        event_id: &str,
        sender_id: &str,
        sender_name: &str,
        body: &str,
        ts: i64,
    ) -> IndexedRecord {
        IndexedRecord {
            room_id: room_id.to_string(),
            event_id: event_id.to_string(),
            sender_id: sender_id.to_string(),
            sender_name: sender_name.to_string(),
            body: body.to_string(),
            timestamp_ms: ts,
        }
    }

    #[test]
    fn fts5_search_english_persian_prefix_room_filter_and_malformed_queries() {
        let mut idx = AccountSearchIndex::new().expect("create in-memory FTS5 index");
        let records = vec![
            rec(
                "!room1:example.org",
                "$ev1",
                "@alice:example.org",
                "Alice",
                "Quarterly architecture review starts tomorrow morning",
                1000,
            ),
            rec(
                "!room1:example.org",
                "$ev2",
                "@sara:example.org",
                "سارا",
                "سلام دوستان، جلسه برنامه‌نویسی فردا ساعت ده برگزار می‌شود",
                2000,
            ),
            rec(
                "!room2:example.org",
                "$ev3",
                "@bob:example.org",
                "Bob",
                "Architecture diagrams uploaded for mobile release",
                3000,
            ),
        ];
        assert_eq!(idx.upsert_records(&records).unwrap(), 3);

        // Global English search across 2 rooms, ordered newest first.
        let hits = idx.search("architecture", None, 20).unwrap();
        assert_eq!(hits.len(), 2);
        assert_eq!(hits[0].event_id, "$ev3");
        assert_eq!(hits[1].event_id, "$ev1");

        // Prefix search (English).
        let prefix_en = idx.search("archit", None, 20).unwrap();
        assert_eq!(prefix_en.len(), 2);

        // Persian Unicode search + prefix search.
        let persian = idx.search("برنامه", None, 20).unwrap();
        assert_eq!(persian.len(), 1);
        assert_eq!(persian[0].event_id, "$ev2");
        assert_eq!(persian[0].room_id, "!room1:example.org");

        let persian_prefix = idx.search("سلا", None, 20).unwrap();
        assert_eq!(persian_prefix.len(), 1);
        assert_eq!(persian_prefix[0].event_id, "$ev2");

        // Room filter restricts results to target room.
        let scoped = idx
            .search("architecture", Some("!room1:example.org"), 20)
            .unwrap();
        assert_eq!(scoped.len(), 1);
        assert_eq!(scoped[0].event_id, "$ev1");

        // Malformed / adversarial FTS5 syntax must NEVER error.
        for bad_query in [
            "",
            "   ",
            "\"unclosed AND *",
            "OR NOT NEAR(a, b)",
            "body:secret ^foo -bar *** (((",
            "\"\"\"\"\"",
        ] {
            let res = idx.search(bad_query, None, 20);
            assert!(res.is_ok(), "malformed query `{bad_query}` returned error: {res:?}");
        }

        // Upsert with same event_id updates message body cleanly without duplicates.
        let edited = vec![rec(
            "!room1:example.org",
            "$ev1",
            "@alice:example.org",
            "Alice",
            "Updated deployment checklist ready",
            1000,
        )];
        assert_eq!(idx.upsert_records(&edited).unwrap(), 1);
        assert_eq!(idx.search("quarterly", None, 20).unwrap().len(), 0);
        assert_eq!(idx.search("checklist", None, 20).unwrap().len(), 1);
    }

    #[tokio::test]
    async fn account_isolation_separates_indices_strictly() {
        let dir_a = unique_temp_dir("iso_a");
        let dir_b = unique_temp_dir("iso_b");
        let user_a = "@fts_iso_alice:example.org";
        let user_b = "@fts_iso_bob:example.org";

        let client_a = Client::builder()
            .homeserver_url("https://example.org")
            .sqlite_store(&dir_a, Some("pass-a"))
            .build()
            .await
            .expect("build client A");
        let client_b = Client::builder()
            .homeserver_url("https://example.org")
            .sqlite_store(&dir_b, Some("pass-b"))
            .build()
            .await
            .expect("build client B");

        evict_memory_index(user_a);
        evict_memory_index(user_b);

        index_entries_for_client(
            &client_a,
            user_a,
            "!roomA:example.org",
            vec![SearchIndexEntryDto {
                room_id: "!roomA:example.org".to_string(),
                event_id: "$a1".to_string(),
                sender_id: user_a.to_string(),
                sender_name: "Alice".to_string(),
                body: "ConfidentialZephyrProject alpha".to_string(),
                timestamp_ms: 5000,
            }],
        )
        .await
        .expect("index account A");

        let hits_a = search_for_client(&client_a, user_a, "ConfidentialZephyr", None, 10)
            .await
            .expect("search A");
        let hits_b = search_for_client(&client_b, user_b, "ConfidentialZephyr", None, 10)
            .await
            .expect("search B");

        evict_memory_index(user_a);
        evict_memory_index(user_b);
        let _ = std::fs::remove_dir_all(&dir_a);
        let _ = std::fs::remove_dir_all(&dir_b);

        assert_eq!(hits_a.len(), 1);
        assert_eq!(hits_a[0].event_id, "$a1");
        assert!(hits_b.is_empty(), "Account B must NEVER see Account A search index entries");
    }

    #[tokio::test]
    async fn disk_encryption_proof_zero_plaintext_and_cold_restart_and_clear() {
        let dir = unique_temp_dir("disk_enc_proof");
        let passphrase = "brisk-fts5-disk-encryption-passphrase";
        let user_id = "@fts_disk_proof:example.org";
        let secret_en = "ULTRA_SECRET_CRYPTOGRAPHIC_TOKEN_987654";
        let secret_fa = "رمزنگاری_محرمانه_آزمایشی_۷۷۸۸";

        evict_memory_index(user_id);

        // 1. Open encrypted SQLite store and index English + Persian secret messages.
        {
            let client = Client::builder()
                .homeserver_url("https://example.org")
                .sqlite_store(&dir, Some(passphrase))
                .build()
                .await
                .expect("build encrypted client");
            let added = index_entries_for_client(
                &client,
                user_id,
                "!encRoom:example.org",
                vec![
                    SearchIndexEntryDto {
                        room_id: "!encRoom:example.org".to_string(),
                        event_id: "$sec1".to_string(),
                        sender_id: "@alice:example.org".to_string(),
                        sender_name: "Alice".to_string(),
                        body: format!("Payload contains {secret_en} inside encrypted room"),
                        timestamp_ms: 10_000,
                    },
                    SearchIndexEntryDto {
                        room_id: "!encRoom:example.org".to_string(),
                        event_id: "$sec2".to_string(),
                        sender_id: "@sara:example.org".to_string(),
                        sender_name: "سارا".to_string(),
                        body: format!("پیام آزمایشی {secret_fa} در گفتگوی امن"),
                        timestamp_ms: 11_000,
                    },
                ],
            )
            .await
            .expect("index secret messages");
            assert_eq!(added, 2);
        }

        // 2. Walk EVERY file in the store directory and prove ZERO plaintext tokens exist on disk.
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
                        for forbidden in [
                            secret_en.as_bytes(),
                            b"ULTRA_SECRET",
                            b"CRYPTOGRAPHIC",
                            secret_fa.as_bytes(),
                            "محرمانه".as_bytes(),
                        ] {
                            assert!(
                                !bytes.windows(forbidden.len()).any(|w| w == forbidden),
                                "PLAINTEXT FTS5 TOKEN LEAKED ON DISK in {}",
                                path.display()
                            );
                        }
                    }
                }
            }
        }
        assert!(inspected_files > 0, "expected encrypted SQLite store files on disk");

        // 3. Simulate cold restart: evict in-memory FTS5 DB, reopen client from disk, search!
        evict_memory_index(user_id);
        {
            let reopened = Client::builder()
                .homeserver_url("https://example.org")
                .sqlite_store(&dir, Some(passphrase))
                .build()
                .await
                .expect("reopen encrypted client");

            let en_hits = search_for_client(&reopened, user_id, "ULTRA_SECRET", None, 10)
                .await
                .expect("search after cold restart (EN)");
            assert_eq!(en_hits.len(), 1);
            assert_eq!(en_hits[0].event_id, "$sec1");

            let fa_hits = search_for_client(&reopened, user_id, "محرمانه", None, 10)
                .await
                .expect("search after cold restart (FA)");
            assert_eq!(fa_hits.len(), 1);
            assert_eq!(fa_hits[0].event_id, "$sec2");

            // 4. Clear search index and prove hits are gone both in memory and after another cold restart.
            clear_index_for_client(&reopened, user_id, None)
                .await
                .expect("clear search index");
            let after_clear = search_for_client(&reopened, user_id, "ULTRA_SECRET", None, 10)
                .await
                .expect("search after clear");
            assert!(after_clear.is_empty());
        }

        evict_memory_index(user_id);
        {
            let reopened_after_clear = Client::builder()
                .homeserver_url("https://example.org")
                .sqlite_store(&dir, Some(passphrase))
                .build()
                .await
                .expect("reopen after clear");
            let persisted_after_clear =
                search_for_client(&reopened_after_clear, user_id, "ULTRA_SECRET", None, 10)
                    .await
                    .expect("search after clear + cold restart");
            assert!(persisted_after_clear.is_empty());
        }

        evict_memory_index(user_id);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
