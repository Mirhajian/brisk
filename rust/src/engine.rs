use std::collections::HashMap;
use std::sync::Mutex;

use anyhow::{Result, anyhow};
use matrix_sdk::Client;
use once_cell::sync::Lazy;
use tokio::sync::watch;

struct AccountSlot {
    client: Client,
    server_name: String,
    sync_stop_tx: Option<watch::Sender<bool>>,
    epoch: u64,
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

pub fn set_client(client: Client, server_name: String) -> Result<()> {
    let user_id = client
        .user_id()
        .ok_or_else(|| anyhow!("Matrix client is missing user_id"))?
        .to_string();
    let mut state = ENGINE.lock().map_err(|_| anyhow!("engine lock poisoned"))?;

    if let Some(prev_uid) = state.active_user_id.clone() {
        if let Some(prev_slot) = state.slots.get_mut(&prev_uid) {
            stop_slot_sync(prev_slot);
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
            sync_stop_tx: None,
            epoch,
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
        }
    }

    state.active_epoch = state.active_epoch.wrapping_add(1);
    let epoch = state.active_epoch;
    if let Some(slot) = state.slots.get_mut(user_id) {
        stop_slot_sync(slot);
        slot.epoch = epoch;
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
            }
        }
        state.active_epoch = state.active_epoch.wrapping_add(1);
        let epoch = state.active_epoch;
        if let Some(slot) = state.slots.get_mut(user_id) {
            stop_slot_sync(slot);
            slot.server_name = server_name.to_string();
            slot.epoch = epoch;
        }
        state.active_user_id = Some(user_id.to_string());
        return Ok(true);
    }

    if let Some(mut stale) = state.slots.remove(user_id) {
        stop_slot_sync(&mut stale);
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
