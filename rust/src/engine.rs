use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex};

use anyhow::{Result, anyhow};
use matrix_sdk::Client;
use matrix_sdk_ui::Timeline;
use once_cell::sync::Lazy;
use tokio::sync::watch;

use crate::api::matrix_api::RoomSummaryDto;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SyncJoinedRoomUpdate {
    pub room_id: String,
    pub has_content_change: bool,
    pub has_other_message_event: bool,
    pub is_limited: bool,
    pub notification_count: u64,
    pub highlight_count: u64,
}

#[derive(Default, Clone, Debug)]
pub struct RoomListCache {
    pub summaries: HashMap<String, RoomSummaryDto>,
    pub dirty_rooms: HashSet<String>,
    pub seeded: bool,
    pub highlight_counts: HashMap<String, u64>,
    pub locally_read_rooms: HashSet<String>,
    pub preserved_unread_counts: HashMap<String, u64>,
}

impl RoomListCache {
    pub fn sorted_summaries(&self) -> Vec<RoomSummaryDto> {
        let mut out: Vec<RoomSummaryDto> = self.summaries.values().cloned().collect();
        out.sort_by(|a, b| match (a.last_timestamp_ms, b.last_timestamp_ms) {
            (Some(at), Some(bt)) => bt.cmp(&at).then_with(|| a.id.cmp(&b.id)),
            (Some(_), None) => std::cmp::Ordering::Less,
            (None, Some(_)) => std::cmp::Ordering::Greater,
            (None, None) => a.id.cmp(&b.id),
        });
        out
    }

    pub fn mark_room_dirty(&mut self, room_id: &str) {
        if !room_id.is_empty() {
            self.dirty_rooms.insert(room_id.to_string());
        }
    }

    pub fn mark_room_locally_read(&mut self, room_id: &str) {
        if room_id.is_empty() {
            return;
        }
        self.locally_read_rooms.insert(room_id.to_string());
        self.preserved_unread_counts.remove(room_id);
        if let Some(summary) = self.summaries.get_mut(room_id) {
            if !summary.is_invite {
                summary.unread_count = 0;
                summary.is_marked_unread = false;
            }
        }
        self.highlight_counts.remove(room_id);
        self.dirty_rooms.insert(room_id.to_string());
    }

    pub fn is_room_locally_read(&self, room_id: &str) -> bool {
        self.locally_read_rooms.contains(room_id)
    }

    pub fn effective_unread_count(&self, room_id: &str, raw_unread_count: u64) -> u64 {
        if self.locally_read_rooms.contains(room_id) {
            0
        } else if let Some(&preserved) = self.preserved_unread_counts.get(room_id) {
            raw_unread_count.min(preserved)
        } else {
            raw_unread_count
        }
    }

    pub fn clear_room_locally_read(&mut self, room_id: &str) -> bool {
        self.locally_read_rooms.remove(room_id)
    }

    pub fn remove_room(&mut self, room_id: &str) -> bool {
        let removed_summary = self.summaries.remove(room_id).is_some();
        let removed_dirty = self.dirty_rooms.remove(room_id);
        let removed_hl = self.highlight_counts.remove(room_id).is_some();
        let removed_local_read = self.locally_read_rooms.remove(room_id);
        let removed_preserved = self.preserved_unread_counts.remove(room_id).is_some();
        removed_summary || removed_dirty || removed_hl || removed_local_read || removed_preserved
    }

    /// Processes joined room updates from `/v3/sync`.
    ///
    /// - Real user messages from another sender (`has_other_message_event`),
    ///   or a `limited: true` sync gap with `notification_count > 0` (where
    ///   missed messages were truncated out of the timeline slice), clear any
    ///   local-read latch or preserved unread cap so unread badges and
    ///   notifications surface normally.
    /// - When a non-limited sync batch has NO real other-user message (e.g.,
    ///   `m.call.*`, `m.reaction`, `m.room.redaction`, `m.replace`, state
    ///   events, or own echoes), any local-read latch stays intact and a server
    ///   `.m.rule.encrypted` bump is NOT allowed to raise cached `unread_count`
    ///   (latched in `locally_read_rooms` if previous cached unread was `0`, or
    ///   clamped to the previous unread count until a real message arrives).
    pub fn apply_sync_room_updates(
        &mut self,
        joined_updates: &[SyncJoinedRoomUpdate],
        invited_ids: &[String],
        left_ids: &[String],
    ) -> bool {
        let mut joined_dirty = Vec::new();
        for upd in joined_updates {
            let limited_unread_gap = upd.is_limited && upd.notification_count > 0;
            if upd.has_other_message_event || limited_unread_gap || upd.notification_count == 0 {
                self.clear_room_locally_read(&upd.room_id);
                self.preserved_unread_counts.remove(&upd.room_id);
            } else if !self.is_room_locally_read(&upd.room_id) {
                if let Some(existing) = self.summaries.get(&upd.room_id) {
                    if !existing.is_invite {
                        if upd.notification_count > existing.unread_count {
                            if existing.unread_count == 0 {
                                self.locally_read_rooms.insert(upd.room_id.clone());
                                self.preserved_unread_counts.remove(&upd.room_id);
                            } else {
                                self.preserved_unread_counts
                                    .entry(upd.room_id.clone())
                                    .and_modify(|cap| *cap = (*cap).min(existing.unread_count))
                                    .or_insert(existing.unread_count);
                            }
                        } else if let Some(&cap) = self.preserved_unread_counts.get(&upd.room_id) {
                            if upd.notification_count <= cap {
                                self.preserved_unread_counts.remove(&upd.room_id);
                            }
                        }
                    }
                }
            }

            let effective_notif =
                self.effective_unread_count(&upd.room_id, upd.notification_count);
            let effective_hl = if self.is_room_locally_read(&upd.room_id) {
                0
            } else if self.preserved_unread_counts.contains_key(&upd.room_id) {
                self.highlight_counts
                    .get(&upd.room_id)
                    .copied()
                    .unwrap_or(0)
                    .min(upd.highlight_count)
            } else {
                upd.highlight_count
            };
            let unread_changed = self.is_joined_room_unread_changed(
                &upd.room_id,
                effective_notif,
                effective_hl,
            );
            self.set_highlight_count(&upd.room_id, effective_hl);
            if upd.has_content_change || unread_changed {
                joined_dirty.push(upd.room_id.clone());
            }
        }
        self.apply_sync_room_delta(&joined_dirty, invited_ids, left_ids)
    }

    /// Applies room deltas from a classic `/v3/sync` response.
    /// Returns `true` if the room cache changed (or has not been seeded yet),
    /// and `false` if only non-room data (e.g. typing/presence) arrived.
    pub fn apply_sync_room_delta(
        &mut self,
        joined_dirty: &[String],
        invited_dirty: &[String],
        left_ids: &[String],
    ) -> bool {
        let mut changed = !self.seeded;

        for room_id in left_ids {
            if self.remove_room(room_id) {
                changed = true;
            }
        }

        for room_id in invited_dirty {
            if room_id.is_empty() {
                continue;
            }
            if !self.summaries.contains_key(room_id) || self.dirty_rooms.insert(room_id.clone()) {
                self.dirty_rooms.insert(room_id.clone());
                changed = true;
            } else {
                changed = true;
            }
        }

        for room_id in joined_dirty {
            if room_id.is_empty() {
                continue;
            }
            self.dirty_rooms.insert(room_id.clone());
            changed = true;
        }

        changed
    }

    pub fn is_joined_room_unread_changed(
        &self,
        room_id: &str,
        notification_count: u64,
        highlight_count: u64,
    ) -> bool {
        let Some(existing) = self.summaries.get(room_id) else {
            return true;
        };
        let prev_hl = self.highlight_counts.get(room_id).copied().unwrap_or(0);
        existing.unread_count != notification_count || prev_hl != highlight_count
    }

    pub fn set_highlight_count(&mut self, room_id: &str, highlight_count: u64) {
        if highlight_count == 0 {
            self.highlight_counts.remove(room_id);
        } else {
            self.highlight_counts.insert(room_id.to_string(), highlight_count);
        }
    }

    pub fn plan_refresh(&mut self, present_ids: &HashSet<String>) -> Vec<String> {
        let stale_ids: Vec<String> = self
            .summaries
            .keys()
            .filter(|id| !present_ids.contains(*id))
            .cloned()
            .collect();
        for id in stale_ids {
            self.remove_room(&id);
        }
        self.dirty_rooms.retain(|id| present_ids.contains(id));

        if !self.seeded {
            return present_ids.iter().cloned().collect();
        }

        let mut to_refresh: HashSet<String> = self.dirty_rooms.iter().cloned().collect();
        for id in present_ids {
            if !self.summaries.contains_key(id) {
                to_refresh.insert(id.clone());
            }
        }
        to_refresh.into_iter().collect()
    }

    pub fn commit_refreshed(
        &mut self,
        present_ids: &HashSet<String>,
        updated: Vec<RoomSummaryDto>,
    ) -> Vec<RoomSummaryDto> {
        let stale_ids: Vec<String> = self
            .summaries
            .keys()
            .filter(|id| !present_ids.contains(*id))
            .cloned()
            .collect();
        for id in stale_ids {
            self.remove_room(&id);
        }
        for mut summary in updated {
            let id = summary.id.clone();
            if present_ids.contains(&id) {
                if !summary.is_invite {
                    summary.unread_count =
                        self.effective_unread_count(&id, summary.unread_count);
                }
                self.dirty_rooms.remove(&id);
                self.summaries.insert(id, summary);
            }
        }
        self.dirty_rooms.retain(|id| present_ids.contains(id));
        self.seeded = true;
        self.sorted_summaries()
    }
}

struct AccountSlot {
    client: Client,
    server_name: String,
    store_path: String,
    sync_stop_tx: Option<watch::Sender<bool>>,
    epoch: u64,
    room_cache: RoomListCache,
    max_upload_size: Option<u64>,
    timelines: HashMap<String, Arc<Timeline>>,
}

#[derive(Default)]
struct EngineState {
    slots: HashMap<String, AccountSlot>,
    active_user_id: Option<String>,
    active_epoch: u64,
}

static ENGINE: Lazy<Mutex<EngineState>> = Lazy::new(|| Mutex::new(EngineState::default()));

fn stop_slot_sync(slot: &mut AccountSlot) {
    if let Some(old) = slot.sync_stop_tx.take() {
        let _ = old.send(true);
    }
}

fn pause_client_send_queue(client: Client) {
    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn(async move {
            client.send_queue().set_enabled(false).await;
        });
    }
}

fn resume_client_send_queue(client: Client) {
    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn(async move {
            client.send_queue().enable_upload_progress(true);
            client.send_queue().set_enabled(true).await;
            client
                .send_queue()
                .respawn_tasks_for_rooms_with_unsent_requests()
                .await;
        });
    }
}

pub fn set_client(client: Client, server_name: String, store_path: String) -> Result<()> {
    let user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Matrix client is missing user_id"))?
        .to_string();
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;

    if let Some(prev_uid) = state.active_user_id.clone() {
        if let Some(prev_slot) = state.slots.get_mut(&prev_uid) {
            stop_slot_sync(prev_slot);
            if prev_uid != user_id {
                pause_client_send_queue(prev_slot.client.clone());
            }
        }
    }

    if let Some(mut old_slot) = state.slots.remove(&user_id) {
        stop_slot_sync(&mut old_slot);
    }

    state.active_epoch = state.active_epoch.wrapping_add(1);
    let epoch = state.active_epoch;
    state.slots.insert(
        user_id.clone(),
        AccountSlot {
            client,
            server_name,
            store_path,
            sync_stop_tx: None,
            epoch,
            room_cache: RoomListCache::default(),
            max_upload_size: None,
            timelines: HashMap::new(),
        },
    );
    state.active_user_id = Some(user_id);
    Ok(())
}

pub fn activate_account(user_id: &str) -> Result<bool> {
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    if !state.slots.contains_key(user_id) {
        return Ok(false);
    }

    if let Some(prev_uid) = state.active_user_id.clone() {
        if let Some(prev_slot) = state.slots.get_mut(&prev_uid) {
            stop_slot_sync(prev_slot);
            if prev_uid != user_id {
                pause_client_send_queue(prev_slot.client.clone());
            }
        }
    }

    state.active_epoch = state.active_epoch.wrapping_add(1);
    let epoch = state.active_epoch;
    if let Some(slot) = state.slots.get_mut(user_id) {
        stop_slot_sync(slot);
        slot.epoch = epoch;
        resume_client_send_queue(slot.client.clone());
    }
    state.active_user_id = Some(user_id.to_string());
    Ok(true)
}

/// Reuses an existing isolated client for `user_id` if its access token matches.
/// Otherwise removes and stops any stale slot for `user_id` so the caller can
/// open a fresh SQLite store without risking a duplicate lock.
pub fn try_reuse_client(user_id: &str, access_token: &str, server_name: &str) -> Result<bool> {
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;

    let token_matches = state
        .slots
        .get(user_id)
        .and_then(|s| s.client.access_token())
        .is_some_and(|t| t == access_token);

    if token_matches {
        if let Some(prev_uid) = state.active_user_id.clone() {
            if let Some(prev_slot) = state.slots.get_mut(&prev_uid) {
                stop_slot_sync(prev_slot);
                if prev_uid != user_id {
                    pause_client_send_queue(prev_slot.client.clone());
                }
            }
        }
        state.active_epoch = state.active_epoch.wrapping_add(1);
        let epoch = state.active_epoch;
        if let Some(slot) = state.slots.get_mut(user_id) {
            stop_slot_sync(slot);
            slot.server_name = server_name.to_string();
            slot.epoch = epoch;
            resume_client_send_queue(slot.client.clone());
        }
        state.active_user_id = Some(user_id.to_string());
        return Ok(true);
    }

    if let Some(mut stale) = state.slots.remove(user_id) {
        stop_slot_sync(&mut stale);
        pause_client_send_queue(stale.client.clone());
        if state.active_user_id.as_deref() == Some(user_id) {
            state.active_user_id = None;
            state.active_epoch = state.active_epoch.wrapping_add(1);
        }
    }
    Ok(false)
}

pub fn active_user_id() -> Option<String> {
    ENGINE.lock().ok()?.active_user_id.clone()
}

pub fn is_active(user_id: &str, epoch: u64) -> bool {
    let Ok(state) = ENGINE.lock() else {
        return false;
    };
    state.active_user_id.as_deref() == Some(user_id)
        && state.active_epoch == epoch
        && state
            .slots
            .get(user_id)
            .is_some_and(|slot| slot.epoch == epoch)
}

pub fn current_client() -> Result<(Client, String)> {
    let state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    let active_uid = state
        .active_user_id
        .as_deref()
        .ok_or_else(|| anyhow!("Matrix client not initialized"))?;
    let slot = state
        .slots
        .get(active_uid)
        .ok_or_else(|| anyhow!("Active Matrix account slot missing"))?;
    Ok((slot.client.clone(), slot.server_name.clone()))
}

pub fn begin_sync() -> Result<(Client, String, u64, watch::Receiver<bool>)> {
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    let active_uid = state
        .active_user_id
        .clone()
        .ok_or_else(|| anyhow!("Matrix client not initialized"))?;

    state.active_epoch = state.active_epoch.wrapping_add(1);
    let epoch = state.active_epoch;

    let slot = state
        .slots
        .get_mut(&active_uid)
        .ok_or_else(|| anyhow!("Active Matrix account slot missing"))?;
    stop_slot_sync(slot);
    let (tx, rx) = watch::channel(false);
    slot.sync_stop_tx = Some(tx);
    slot.epoch = epoch;

    Ok((slot.client.clone(), active_uid, epoch, rx))
}

pub fn replace_sync_stopper(tx: Option<watch::Sender<bool>>) -> Result<()> {
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    let Some(active_uid) = state.active_user_id.clone() else {
        if let Some(new_tx) = tx {
            let _ = new_tx.send(true);
        }
        return Ok(());
    };
    state.active_epoch = state.active_epoch.wrapping_add(1);
    let epoch = state.active_epoch;
    if let Some(slot) = state.slots.get_mut(&active_uid) {
        stop_slot_sync(slot);
        slot.sync_stop_tx = tx;
        slot.epoch = epoch;
    } else if let Some(new_tx) = tx {
        let _ = new_tx.send(true);
    }
    Ok(())
}

pub fn take_client() -> Result<Option<Client>> {
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    let Some(active_uid) = state.active_user_id.take() else {
        return Ok(None);
    };
    state.active_epoch = state.active_epoch.wrapping_add(1);
    if let Some(mut slot) = state.slots.remove(&active_uid) {
        stop_slot_sync(&mut slot);
        return Ok(Some(slot.client));
    }
    Ok(None)
}

pub fn remove_account_client(user_id: &str) -> Result<Option<Client>> {
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    if state.active_user_id.as_deref() == Some(user_id) {
        state.active_user_id = None;
        state.active_epoch = state.active_epoch.wrapping_add(1);
    }
    if let Some(mut slot) = state.slots.remove(user_id) {
        stop_slot_sync(&mut slot);
        return Ok(Some(slot.client));
    }
    Ok(None)
}

#[allow(dead_code)]
pub(crate) fn evict_client_slot(user_id: &str) {
    let _ = remove_account_client(user_id);
}

pub fn current_store_path() -> Result<String> {
    let state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    let active_uid = state
        .active_user_id
        .as_deref()
        .ok_or_else(|| anyhow!("Matrix client not initialized"))?;
    let slot = state
        .slots
        .get(active_uid)
        .ok_or_else(|| anyhow!("Matrix client not initialized"))?;
    Ok(slot.store_path.clone())
}

pub fn current_client_with_account() -> Result<(Client, String, String, u64)> {
    let state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    let active_uid = state
        .active_user_id
        .as_deref()
        .ok_or_else(|| anyhow!("Matrix client not initialized"))?;
    let slot = state
        .slots
        .get(active_uid)
        .ok_or_else(|| anyhow!("Active Matrix account slot missing"))?;
    Ok((
        slot.client.clone(),
        slot.server_name.clone(),
        active_uid.to_string(),
        slot.epoch,
    ))
}

pub fn mark_room_dirty(room_id: &str) {
    let Ok(mut state) = ENGINE.lock() else {
        return;
    };
    let Some(active_uid) = state.active_user_id.clone() else {
        return;
    };
    if let Some(slot) = state.slots.get_mut(&active_uid) {
        slot.room_cache.mark_room_dirty(room_id);
    }
}

pub fn mark_room_locally_read(room_id: &str) {
    let Ok(mut state) = ENGINE.lock() else {
        return;
    };
    let Some(active_uid) = state.active_user_id.clone() else {
        return;
    };
    if let Some(slot) = state.slots.get_mut(&active_uid) {
        slot.room_cache.mark_room_locally_read(room_id);
    }
}

pub fn is_room_locally_read(user_id: &str, room_id: &str) -> bool {
    let Ok(state) = ENGINE.lock() else {
        return false;
    };
    state
        .slots
        .get(user_id)
        .is_some_and(|slot| slot.room_cache.is_room_locally_read(room_id))
}

pub fn effective_unread_count(user_id: &str, room_id: &str, raw_unread_count: u64) -> u64 {
    let Ok(state) = ENGINE.lock() else {
        return raw_unread_count;
    };
    state
        .slots
        .get(user_id)
        .map(|slot| slot.room_cache.effective_unread_count(room_id, raw_unread_count))
        .unwrap_or(raw_unread_count)
}

#[allow(dead_code)]
pub fn clear_room_locally_read(user_id: &str, room_id: &str) {
    let Ok(mut state) = ENGINE.lock() else {
        return;
    };
    if let Some(slot) = state.slots.get_mut(user_id) {
        slot.room_cache.clear_room_locally_read(room_id);
    }
}

pub fn remove_cached_room(room_id: &str) {
    let Ok(mut state) = ENGINE.lock() else {
        return;
    };
    let Some(active_uid) = state.active_user_id.clone() else {
        return;
    };
    if let Some(slot) = state.slots.get_mut(&active_uid) {
        slot.room_cache.remove_room(room_id);
    }
}

pub fn cached_upload_size_limit() -> Option<u64> {
    let state = ENGINE.lock().ok()?;
    let active_uid = state.active_user_id.as_deref()?;
    state.slots.get(active_uid)?.max_upload_size
}

pub fn set_cached_upload_size_limit(limit: u64) {
    let Ok(mut state) = ENGINE.lock() else {
        return;
    };
    let Some(active_uid) = state.active_user_id.clone() else {
        return;
    };
    if let Some(slot) = state.slots.get_mut(&active_uid) {
        slot.max_upload_size = Some(limit);
    }
}

pub fn cached_timeline(user_id: &str, epoch: u64, room_id: &str) -> Option<Arc<Timeline>> {
    let state = ENGINE.lock().ok()?;
    if state.active_user_id.as_deref() != Some(user_id) || state.active_epoch != epoch {
        return None;
    }
    let slot = state.slots.get(user_id)?;
    if slot.epoch != epoch {
        return None;
    }
    slot.timelines.get(room_id).cloned()
}

pub fn insert_timeline(user_id: &str, epoch: u64, room_id: &str, timeline: Arc<Timeline>) -> bool {
    let Ok(mut state) = ENGINE.lock() else {
        return false;
    };
    if state.active_user_id.as_deref() != Some(user_id) || state.active_epoch != epoch {
        return false;
    }
    let Some(slot) = state.slots.get_mut(user_id) else {
        return false;
    };
    if slot.epoch != epoch {
        return false;
    }
    slot.timelines.insert(room_id.to_string(), timeline);
    true
}

/// Evicts all cached `matrix-sdk-ui` `Timeline` handles for `user_id` so
/// reopening any room constructs a fresh `Timeline` after cache clears.
pub fn clear_account_timelines(user_id: &str) -> usize {
    let Ok(mut state) = ENGINE.lock() else {
        return 0;
    };
    let Some(slot) = state.slots.get_mut(user_id) else {
        return 0;
    };
    let count = slot.timelines.len();
    slot.timelines.clear();
    count
}

/// Evicts the cached `matrix-sdk-ui` `Timeline` handle for a single room of
/// `user_id` so reopening that room constructs a fresh `Timeline`.
pub fn remove_account_timeline(user_id: &str, room_id: &str) -> bool {
    let Ok(mut state) = ENGINE.lock() else {
        return false;
    };
    let Some(slot) = state.slots.get_mut(user_id) else {
        return false;
    };
    slot.timelines.remove(room_id).is_some()
}

#[cfg(test)]
pub(crate) fn insert_test_account_slot(
    client: Client,
    server_name: String,
    store_path: String,
) -> Result<String> {
    let user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Matrix client is missing user_id"))?
        .to_string();
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;
    let epoch = state.active_epoch.wrapping_add(1);
    state.slots.insert(
        user_id.clone(),
        AccountSlot {
            client,
            server_name,
            store_path,
            sync_stop_tx: None,
            epoch,
            room_cache: RoomListCache::default(),
            max_upload_size: None,
            timelines: HashMap::new(),
        },
    );
    Ok(user_id)
}

#[cfg(test)]
pub(crate) fn insert_test_timeline(user_id: &str, room_id: &str, timeline: Arc<Timeline>) -> bool {
    let Ok(mut state) = ENGINE.lock() else {
        return false;
    };
    let Some(slot) = state.slots.get_mut(user_id) else {
        return false;
    };
    slot.timelines.insert(room_id.to_string(), timeline);
    true
}

#[cfg(test)]
pub(crate) fn has_cached_timeline_for_user(user_id: &str, room_id: &str) -> bool {
    let Ok(state) = ENGINE.lock() else {
        return false;
    };
    state
        .slots
        .get(user_id)
        .is_some_and(|slot| slot.timelines.contains_key(room_id))
}

#[cfg(test)]
pub(crate) fn cached_timeline_count_for_user(user_id: &str) -> usize {
    let Ok(state) = ENGINE.lock() else {
        return 0;
    };
    state
        .slots
        .get(user_id)
        .map(|slot| slot.timelines.len())
        .unwrap_or(0)
}

/// Applies joined/invited/left room deltas from a `/v3/sync` response to the
/// active account's `RoomListCache`.
pub fn apply_sync_room_delta(
    user_id: &str,
    epoch: u64,
    joined_updates: &[SyncJoinedRoomUpdate],
    invited_ids: &[String],
    left_ids: &[String],
) -> bool {
    let Ok(mut state) = ENGINE.lock() else {
        return false;
    };
    if state.active_user_id.as_deref() != Some(user_id) || state.active_epoch != epoch {
        return false;
    }
    let Some(slot) = state.slots.get_mut(user_id) else {
        return false;
    };
    if slot.epoch != epoch {
        return false;
    }

    slot.room_cache
        .apply_sync_room_updates(joined_updates, invited_ids, left_ids)
}

pub fn plan_room_cache_refresh(
    user_id: &str,
    epoch: u64,
    present_ids: &HashSet<String>,
) -> Option<Vec<String>> {
    let mut state = ENGINE.lock().ok()?;
    if state.active_user_id.as_deref() != Some(user_id) || state.active_epoch != epoch {
        return None;
    }
    let slot = state.slots.get_mut(user_id)?;
    if slot.epoch != epoch {
        return None;
    }
    Some(slot.room_cache.plan_refresh(present_ids))
}

pub fn commit_room_cache_refresh(
    user_id: &str,
    epoch: u64,
    present_ids: &HashSet<String>,
    updated: Vec<RoomSummaryDto>,
) -> Option<Vec<RoomSummaryDto>> {
    let mut state = ENGINE.lock().ok()?;
    if state.active_user_id.as_deref() != Some(user_id) || state.active_epoch != epoch {
        return None;
    }
    let slot = state.slots.get_mut(user_id)?;
    if slot.epoch != epoch {
        return None;
    }
    Some(slot.room_cache.commit_refreshed(present_ids, updated))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_room(id: &str, ts: Option<i64>, unread: u64, is_invite: bool) -> RoomSummaryDto {
        RoomSummaryDto {
            id: id.to_string(),
            display_name: id.to_string(),
            last_message: format!("msg-{id}"),
            unread_count: unread,
            is_direct: false,
            is_encrypted: false,
            encryption_state: "not_encrypted".to_string(),
            is_admin_room: false,
            is_pinned: false,
            pin_order: None,
            is_invite,
            member_count: 2,
            last_timestamp_ms: ts,
            canonical_alias: None,
            topic: None,
            pinned_event_ids: Vec::new(),
            avatar_url: None,
            direct_peer_user_id: None,
            can_pin_messages: true,
            can_redact_others: false,
            own_last_read_event_id: None,
            is_marked_unread: false,
            is_archived: false,
        }
    }

    #[test]
    fn room_list_cache_orders_desc_with_id_tiebreak_and_handles_add_remove() {
        let mut cache = RoomListCache::default();
        let present: HashSet<String> = ["!b", "!a", "!c", "!d"]
            .into_iter()
            .map(String::from)
            .collect();
        let seeded = cache.commit_refreshed(
            &present,
            vec![
                sample_room("!b", Some(200), 0, false),
                sample_room("!a", Some(200), 1, false),
                sample_room("!c", Some(300), 2, false),
                sample_room("!d", None, 0, false),
            ],
        );
        let ids: Vec<&str> = seeded.iter().map(|r| r.id.as_str()).collect();
        assert_eq!(ids, vec!["!c", "!a", "!b", "!d"]);

        // Reorder on newer timestamp + remove left room.
        cache.apply_sync_room_delta(&["!b".to_string()], &[], &["!c".to_string()]);
        let present2: HashSet<String> = ["!b", "!a", "!d"].into_iter().map(String::from).collect();
        let dirty = cache.plan_refresh(&present2);
        assert_eq!(dirty, vec!["!b".to_string()]);
        let updated = cache.commit_refreshed(&present2, vec![sample_room("!b", Some(999), 0, false)]);
        let ids2: Vec<&str> = updated.iter().map(|r| r.id.as_str()).collect();
        assert_eq!(ids2, vec!["!b", "!a", "!d"]);
    }

    #[test]
    fn typing_or_presence_only_sync_marks_zero_dirty_rooms() {
        let mut cache = RoomListCache::default();
        let present: HashSet<String> = ["!r1"].into_iter().map(String::from).collect();
        cache.commit_refreshed(&present, vec![sample_room("!r1", Some(100), 3, false)]);

        let changed = cache.apply_sync_room_delta(&[], &[], &[]);
        assert!(!changed);
        assert!(cache.dirty_rooms.is_empty());
        assert!(cache.plan_refresh(&present).is_empty());
        // Unread count unchanged -> not dirty.
        assert!(!cache.is_joined_room_unread_changed("!r1", 3, 0));
        // Unread count reset to 0 -> dirty.
        assert!(cache.is_joined_room_unread_changed("!r1", 0, 0));
    }

    #[test]
    fn two_account_room_caches_are_strictly_isolated() {
        let mut alice = RoomListCache::default();
        let mut bob = RoomListCache::default();

        let alice_present: HashSet<String> = ["!alice-only"].into_iter().map(String::from).collect();
        let bob_present: HashSet<String> = ["!bob-only"].into_iter().map(String::from).collect();

        alice.commit_refreshed(
            &alice_present,
            vec![sample_room("!alice-only", Some(500), 5, false)],
        );
        bob.commit_refreshed(
            &bob_present,
            vec![sample_room("!bob-only", Some(100), 1, true)],
        );

        alice.remove_room("!bob-only");
        assert!(bob.summaries.contains_key("!bob-only"));
        assert!(!alice.summaries.contains_key("!bob-only"));
        assert_eq!(alice.sorted_summaries()[0].unread_count, 5);
        assert_eq!(bob.sorted_summaries()[0].unread_count, 1);
        assert!(bob.sorted_summaries()[0].is_invite);
    }

    #[test]
    fn item9_locally_read_latch_zeroes_unread_until_sync_catches_up_or_new_message_arrives() {
        let mut cache = RoomListCache::default();
        let present: HashSet<String> = ["!dm:example.org"].into_iter().map(String::from).collect();
        cache.commit_refreshed(
            &present,
            vec![sample_room("!dm:example.org", Some(1000), 4, false)],
        );
        assert_eq!(cache.summaries["!dm:example.org"].unread_count, 4);

        // User reads room: latch immediately zeroes cached unread and marks dirty.
        cache.mark_room_locally_read("!dm:example.org");
        assert!(cache.is_room_locally_read("!dm:example.org"));
        assert_eq!(cache.summaries["!dm:example.org"].unread_count, 0);
        assert!(cache.dirty_rooms.contains("!dm:example.org"));

        // Immediate loadRooms() before /v3/sync returns still sees stale count 4 from SDK;
        // commit_refreshed clamps it to 0 while latch is active.
        let after_immediate_refresh = cache.commit_refreshed(
            &present,
            vec![sample_room("!dm:example.org", Some(1000), 4, false)],
        );
        assert_eq!(after_immediate_refresh[0].unread_count, 0);
        assert!(cache.is_room_locally_read("!dm:example.org"));

        // Stale pre-receipt /v3/sync echo (no other-user message events, notif still 4)
        // keeps latch active and does not resurrect unread count.
        let stale_changed = cache.apply_sync_room_updates(
            &[SyncJoinedRoomUpdate {
                room_id: "!dm:example.org".to_string(),
                has_content_change: false,
                has_other_message_event: false,
                is_limited: false,
                notification_count: 4,
                highlight_count: 0,
            }],
            &[],
            &[],
        );
        assert!(!stale_changed);
        assert!(cache.is_room_locally_read("!dm:example.org"));

        // New message arrives from another sender in /v3/sync: latch MUST clear and
        // room must refresh with real unread_count = 1.
        let incoming_changed = cache.apply_sync_room_updates(
            &[SyncJoinedRoomUpdate {
                room_id: "!dm:example.org".to_string(),
                has_content_change: true,
                has_other_message_event: true,
                is_limited: false,
                notification_count: 1,
                highlight_count: 0,
            }],
            &[],
            &[],
        );
        assert!(incoming_changed);
        assert!(!cache.is_room_locally_read("!dm:example.org"));
        assert_eq!(cache.plan_refresh(&present), vec!["!dm:example.org".to_string()]);
        let after_incoming = cache.commit_refreshed(
            &present,
            vec![sample_room("!dm:example.org", Some(2000), 1, false)],
        );
        assert_eq!(after_incoming[0].unread_count, 1);

        // Mark locally read again, then server catches up with notification_count == 0.
        cache.mark_room_locally_read("!dm:example.org");
        assert!(cache.is_room_locally_read("!dm:example.org"));
        let _ = cache.apply_sync_room_updates(
            &[SyncJoinedRoomUpdate {
                room_id: "!dm:example.org".to_string(),
                has_content_change: false,
                has_other_message_event: false,
                is_limited: false,
                notification_count: 0,
                highlight_count: 0,
            }],
            &[],
            &[],
        );
        assert!(!cache.is_room_locally_read("!dm:example.org"));
    }

    #[test]
    fn non_message_call_events_never_raise_cached_unread_count_or_clear_latch() {
        let mut cache = RoomListCache::default();
        let present: HashSet<String> = ["!dm:example.org", "!other:example.org"]
            .into_iter()
            .map(String::from)
            .collect();
        cache.commit_refreshed(
            &present,
            vec![
                sample_room("!dm:example.org", Some(1000), 0, false),
                sample_room("!other:example.org", Some(1000), 2, false),
            ],
        );

        // Encrypted m.call.hangup / m.call.sdp_stream_metadata_changed triggers
        // server .m.rule.encrypted bump (0 -> 1) on !dm and (2 -> 3) on !other.
        let changed = cache.apply_sync_room_updates(
            &[
                SyncJoinedRoomUpdate {
                    room_id: "!dm:example.org".to_string(),
                    has_content_change: false,
                    has_other_message_event: false,
                    is_limited: false,
                    notification_count: 1,
                    highlight_count: 0,
                },
                SyncJoinedRoomUpdate {
                    room_id: "!other:example.org".to_string(),
                    has_content_change: false,
                    has_other_message_event: false,
                    is_limited: false,
                    notification_count: 3,
                    highlight_count: 1,
                },
            ],
            &[],
            &[],
        );
        assert!(!changed);
        assert!(cache.is_room_locally_read("!dm:example.org"));
        assert_eq!(cache.effective_unread_count("!dm:example.org", 1), 0);
        assert_eq!(cache.effective_unread_count("!other:example.org", 3), 2);

        // Even if loadRooms() refreshes with raw server unread counts, cached
        // unread counts stay 0 and 2 respectively.
        let refreshed = cache.commit_refreshed(
            &present,
            vec![
                sample_room("!dm:example.org", Some(1000), 1, false),
                sample_room("!other:example.org", Some(1000), 3, false),
            ],
        );
        let dm = refreshed.iter().find(|r| r.id == "!dm:example.org").unwrap();
        let other = refreshed.iter().find(|r| r.id == "!other:example.org").unwrap();
        assert_eq!(dm.unread_count, 0);
        assert_eq!(other.unread_count, 2);

        // Now a REAL message arrives in both rooms -> latches/caps clear and
        // true server unread counts surface normally.
        let msg_changed = cache.apply_sync_room_updates(
            &[
                SyncJoinedRoomUpdate {
                    room_id: "!dm:example.org".to_string(),
                    has_content_change: true,
                    has_other_message_event: true,
                    is_limited: false,
                    notification_count: 2,
                    highlight_count: 0,
                },
                SyncJoinedRoomUpdate {
                    room_id: "!other:example.org".to_string(),
                    has_content_change: true,
                    has_other_message_event: true,
                    is_limited: false,
                    notification_count: 4,
                    highlight_count: 1,
                },
            ],
            &[],
            &[],
        );
        assert!(msg_changed);
        assert!(!cache.is_room_locally_read("!dm:example.org"));
        assert_eq!(cache.effective_unread_count("!dm:example.org", 2), 2);
        assert_eq!(cache.effective_unread_count("!other:example.org", 4), 4);
    }

    #[test]
    fn item9_locally_read_rooms_are_strictly_isolated_per_account() {
        let mut alice = RoomListCache::default();
        let mut bob = RoomListCache::default();
        let present: HashSet<String> = ["!shared:example.org"].into_iter().map(String::from).collect();

        alice.commit_refreshed(
            &present,
            vec![sample_room("!shared:example.org", Some(1000), 3, false)],
        );
        bob.commit_refreshed(
            &present,
            vec![sample_room("!shared:example.org", Some(1000), 3, false)],
        );

        alice.mark_room_locally_read("!shared:example.org");
        assert!(alice.is_room_locally_read("!shared:example.org"));
        assert_eq!(alice.summaries["!shared:example.org"].unread_count, 0);

        // Bob's account slot/cache is completely unaffected.
        assert!(!bob.is_room_locally_read("!shared:example.org"));
        assert_eq!(bob.summaries["!shared:example.org"].unread_count, 3);
    }

    #[test]
    fn bug_a2_06_limited_sync_gap_clears_locally_read_latch_while_non_limited_guard_stays() {
        let mut cache = RoomListCache::default();
        let present: HashSet<String> = ["!gap:example.org", "!call:example.org"]
            .into_iter()
            .map(String::from)
            .collect();
        cache.commit_refreshed(
            &present,
            vec![
                sample_room("!gap:example.org", Some(1000), 1, false),
                sample_room("!call:example.org", Some(1000), 1, false),
            ],
        );

        // User read both rooms -> both are locally latched at 0.
        cache.mark_room_locally_read("!gap:example.org");
        cache.mark_room_locally_read("!call:example.org");
        assert!(cache.is_room_locally_read("!gap:example.org"));
        assert!(cache.is_room_locally_read("!call:example.org"));

        // 1) A limited: true sync batch arrives for !gap (timeline truncated, tail only
        //    has a reaction/state event so has_other_message_event == false), with
        //    notification_count == 12. Must CLEAR latch and surface unread_count == 12.
        // 2) Simultaneously a non-limited sync batch arrives for !call (reaction/call
        //    event with server .m.rule.encrypted bump to 1). Must KEEP latch at 0!
        let changed = cache.apply_sync_room_updates(
            &[
                SyncJoinedRoomUpdate {
                    room_id: "!gap:example.org".to_string(),
                    has_content_change: true,
                    has_other_message_event: false,
                    is_limited: true,
                    notification_count: 12,
                    highlight_count: 1,
                },
                SyncJoinedRoomUpdate {
                    room_id: "!call:example.org".to_string(),
                    has_content_change: false,
                    has_other_message_event: false,
                    is_limited: false,
                    notification_count: 1,
                    highlight_count: 0,
                },
            ],
            &[],
            &[],
        );

        assert!(changed);
        assert!(
            !cache.is_room_locally_read("!gap:example.org"),
            "limited sync with unread_count > 0 must clear locally_read_rooms latch"
        );
        assert_eq!(cache.effective_unread_count("!gap:example.org", 12), 12);

        // Non-limited call/reaction room stays latched at 0 (no stuck unread badge regression).
        assert!(cache.is_room_locally_read("!call:example.org"));
        assert_eq!(cache.effective_unread_count("!call:example.org", 1), 0);

        let refreshed = cache.commit_refreshed(
            &present,
            vec![
                sample_room("!gap:example.org", Some(5000), 12, false),
                sample_room("!call:example.org", Some(1000), 1, false),
            ],
        );
        let gap = refreshed.iter().find(|r| r.id == "!gap:example.org").unwrap();
        let call = refreshed.iter().find(|r| r.id == "!call:example.org").unwrap();
        assert_eq!(gap.unread_count, 12);
        assert_eq!(call.unread_count, 0);
    }

    #[tokio::test]
    async fn bug_a2_19_try_reuse_client_pauses_previous_send_queue_and_resumes_target() {
        use matrix_sdk::authentication::matrix::MatrixSession;
        use matrix_sdk::ruma::{OwnedDeviceId, OwnedUserId};
        use matrix_sdk::{SessionMeta, SessionTokens};

        let alice_uid_str = "@alice_bug_a2_19:example.org";
        let bob_uid_str = "@bob_bug_a2_19:example.org";
        let alice_tok = "tok_alice_bug_a2_19";
        let bob_tok = "tok_bob_bug_a2_19";

        let make_client = |uid: &str, dev: &str, tok: &str| {
            let uid = uid.to_string();
            let dev = dev.to_string();
            let tok = tok.to_string();
            async move {
                let client = Client::builder()
                    .homeserver_url("https://example.org")
                    .build()
                    .await
                    .expect("build test client");
                let user_id: OwnedUserId = uid.parse().expect("valid user_id");
                let device_id: OwnedDeviceId = dev.into();
                client
                    .restore_session(MatrixSession {
                        meta: SessionMeta { user_id, device_id },
                        tokens: SessionTokens {
                            access_token: tok,
                            refresh_token: None,
                        },
                    })
                    .await
                    .expect("restore test session");
                client
            }
        };

        let alice = make_client(alice_uid_str, "ALICE19", alice_tok).await;
        let bob = make_client(bob_uid_str, "BOB19", bob_tok).await;

        // Start with Bob paused in an inactive slot and Alice active with SendQueue enabled.
        bob.send_queue().set_enabled(false).await;
        alice.send_queue().set_enabled(true).await;
        let _ = insert_test_account_slot(
            bob.clone(),
            "example.org".to_string(),
            "/tmp/bob_a2_19".to_string(),
        )
        .expect("insert bob slot");
        set_client(
            alice.clone(),
            "example.org".to_string(),
            "/tmp/alice_a2_19".to_string(),
        )
        .expect("set alice active");

        assert!(alice.send_queue().is_enabled());
        assert!(!bob.send_queue().is_enabled());

        // Switch from Alice to Bob by reusing Bob's existing slot.
        let reused = try_reuse_client(bob_uid_str, bob_tok, "example.org")
            .expect("try_reuse_client should succeed");
        assert!(reused, "expected existing bob slot to be reused");

        // Allow spawned async send_queue toggle tasks to complete.
        for _ in 0..40 {
            if !alice.send_queue().is_enabled() && bob.send_queue().is_enabled() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }

        let alice_enabled = alice.send_queue().is_enabled();
        let bob_enabled = bob.send_queue().is_enabled();

        evict_client_slot(alice_uid_str);
        evict_client_slot(bob_uid_str);

        assert!(
            !alice_enabled,
            "previous account SendQueue must be paused when try_reuse_client switches away"
        );
        assert!(
            bob_enabled,
            "reused target account SendQueue must be enabled when try_reuse_client switches in"
        );
    }
}
