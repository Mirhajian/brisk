use std::collections::HashMap;
use std::sync::Mutex;
use std::time::Duration;

use anyhow::{Context, Result, anyhow};
use matrix_sdk::encryption::recovery::RecoveryError;
use matrix_sdk::encryption::secret_storage::{ImportError, SecretStorageError};
use matrix_sdk::encryption::verification::{
    CancelInfo, Emoji, SasState, SasVerification, Verification, VerificationRequest,
    VerificationRequestState,
};
use matrix_sdk::ruma::events::key::verification::VerificationMethod;
use matrix_sdk::ruma::{DeviceId, OwnedRoomId};
use once_cell::sync::Lazy;

use crate::engine;

use super::matrix_api::{
    EncryptionStatusDto, SasEmojiDto, SasVerificationStateDto, normalize_user_id,
};

struct OwnDeviceVerificationState {
    is_verified: bool,
    is_cross_signed_by_owner: bool,
    is_verified_with_cross_signing: bool,
}

/// Computes true cross-signing readiness from matrix-sdk's local private
/// cross-signing key status and the current device's verification chain.
///
/// Simply checking `cross_signing_status().await.is_some()` is wrong because
/// matrix-sdk returns `Some(CrossSigningStatus { false, false, false })`
/// whenever an `OlmMachine` exists (i.e. on every logged-in account).
fn is_cross_signing_ready_from_state(
    status: Option<&matrix_sdk::encryption::CrossSigningStatus>,
    own_device: Option<OwnDeviceVerificationState>,
) -> bool {
    let Some(status) = status else {
        return false;
    };
    let Some(device) = own_device else {
        return false;
    };
    status.is_complete()
        && device.is_verified
        && device.is_cross_signed_by_owner
        && device.is_verified_with_cross_signing
}

pub(crate) async fn get_encryption_status() -> Result<EncryptionStatusDto> {
    let (client, _) = engine::current_client()?;
    let user_id = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let device_id = client.device_id().map(|d| d.to_string()).unwrap_or_default();
    let recovery_state = format!("{:?}", client.encryption().recovery().state());
    let backup_state = format!("{:?}", client.encryption().backups().state());
    let cross_signing_status = client.encryption().cross_signing_status().await;
    let own_device_state = client
        .encryption()
        .get_own_device()
        .await
        .ok()
        .flatten()
        .map(|device| OwnDeviceVerificationState {
            is_verified: device.is_verified(),
            is_cross_signed_by_owner: device.is_cross_signed_by_owner(),
            is_verified_with_cross_signing: device.is_verified_with_cross_signing(),
        });
    let is_cross_signing_ready =
        is_cross_signing_ready_from_state(cross_signing_status.as_ref(), own_device_state);
    let backup_exists_on_server = client
        .encryption()
        .backups()
        .fetch_exists_on_server()
        .await
        .unwrap_or(false);

    Ok(EncryptionStatusDto {
        user_id,
        device_id,
        recovery_state,
        backup_state,
        is_cross_signing_ready,
        backup_exists_on_server,
    })
}

const BACKUP_EXISTS_ERROR: &str = "BACKUP_EXISTS_ON_SERVER: A key backup already exists on this account (e.g. from Element or another device). Use 'Restore with Recovery Key' with your existing recovery key, or use Export / Import Room Keys.";

fn format_recovery_error(err: &RecoveryError) -> anyhow::Error {
    let details = format!("{err:#}");
    match err {
        RecoveryError::BackupExistsOnServer => anyhow!(BACKUP_EXISTS_ERROR),
        RecoveryError::SecretStorage(SecretStorageError::MissingKeyInfo { key_id: None }) => {
            anyhow!(
                "NO_SECRET_STORAGE: No recovery key/secret storage is set up on the server for this account yet. Enable Key Backup from your trusted device first, or use Export / Import Room Keys."
            )
        }
        RecoveryError::SecretStorage(SecretStorageError::MissingKeyInfo { key_id: Some(id) }) => {
            anyhow!(
                "MISSING_SECRET_STORAGE_KEY: Secret storage references key '{id}', but its key info event is missing on the server. Enable/reset Key Backup from your trusted device first, or use Export / Import Room Keys. Details: {details}"
            )
        }
        RecoveryError::SecretStorage(
            SecretStorageError::SecretStorageKey(_) | SecretStorageError::Decryption(_),
        ) => anyhow!(
            "INVALID_RECOVERY_KEY: That recovery key or passphrase didn't match this account's encrypted backup. Check for typos or try your Element passphrase/security key. Details: {details}"
        ),
        RecoveryError::SecretStorage(SecretStorageError::InconsistentBackupDecryptionKey) => {
            anyhow!(
                "INCONSISTENT_BACKUP_KEY: Your recovery key unlocked secret storage, but the stored key backup decryption key does not match the latest backup version on the server. Your server backup was NOT modified or deleted. Use Export / Import Room Keys from a trusted device if needed. Details: {details}"
            )
        }
        RecoveryError::SecretStorage(SecretStorageError::MissingOrInvalidBackupDecryptionKey) => {
            anyhow!(
                "MISSING_BACKUP_KEY: Your recovery key unlocked secret storage, but the key backup decryption key is missing or unreadable in secret storage. Your server backup was NOT modified or deleted. Use Export / Import Room Keys from a trusted device if needed. Details: {details}"
            )
        }
        RecoveryError::SecretStorage(SecretStorageError::ImportError {
            name,
            error: ImportError::Decryption(_),
        }) => anyhow!(
            "INVALID_RECOVERY_KEY: That recovery key or passphrase didn't match the encrypted secret '{name}' in this account's backup. Check for typos or try your Element passphrase/security key. Details: {details}"
        ),
        RecoveryError::SecretStorage(SecretStorageError::ImportError { name, .. }) => anyhow!(
            "SECRET_IMPORT_FAILED: Failed to import encrypted secret '{name}': {details}"
        ),
        RecoveryError::SecretStorage(SecretStorageError::Json(_)) => anyhow!(
            "NO_SECRET_STORAGE: Secret storage metadata on the server is empty, disabled, or invalid (this can happen if recovery was previously disabled). Enable Key Backup from your trusted device first, or use Export / Import Room Keys. Details: {details}"
        ),
        other => anyhow!("Failed to recover encryption keys: {other:#}"),
    }
}

pub(crate) async fn enable_key_backup(passphrase: Option<String>) -> Result<String> {
    let (client, _) = engine::current_client()?;
    let backups = client.encryption().backups();
    let secret_storage = client.encryption().secret_storage();

    let local_backups_enabled = backups.are_enabled().await;
    let backup_exists_on_server = backups
        .fetch_exists_on_server()
        .await
        .map_err(|err| anyhow!("Failed to check existing key backup on server: {err:#}"))?;
    let secret_storage_enabled = secret_storage
        .is_enabled()
        .await
        .map_err(|err| anyhow!("Failed to check secret storage status on server: {err:#}"))?;

    if backup_exists_on_server && !local_backups_enabled {
        return Err(anyhow!(BACKUP_EXISTS_ERROR));
    }

    let recovery = client.encryption().recovery();
    let clean_passphrase = passphrase
        .map(|p| p.trim().to_string())
        .filter(|p| !p.is_empty());

    let recovery_key = match clean_passphrase.as_deref() {
        Some(pass) => recovery.enable().with_passphrase(pass).await,
        None => recovery.enable().await,
    }
    .map_err(|err| match err {
        RecoveryError::BackupExistsOnServer => anyhow!(BACKUP_EXISTS_ERROR),
        other if secret_storage_enabled && !local_backups_enabled => anyhow!(
            "Failed to enable key backup (secret storage was already enabled on this account): {other:#}"
        ),
        other => anyhow!("Failed to enable key backup: {other:#}"),
    })?;

    // `recovery.enable()` and `wait_for_steady_state()` both trigger backup
    // upload internally; bound the wait so a slow upload never fails creation.
    let _ = tokio::time::timeout(
        Duration::from_secs(15),
        backups.wait_for_steady_state(),
    )
    .await;

    Ok(recovery_key)
}

/// Validates that this device holds all secrets required to safely rotate the
/// account's recovery key without deleting or losing the server key backup.
fn validate_recovery_key_rotation_readiness(
    cross_signing: Option<&matrix_sdk::encryption::CrossSigningStatus>,
    backup_exists_on_server: bool,
    local_backups_enabled: bool,
) -> Result<()> {
    let cross_signing_complete = cross_signing.is_some_and(|status| status.is_complete());
    if !cross_signing_complete {
        return Err(anyhow!(
            "MISSING_SECRETS_CROSS_SIGNING: This device does not hold all private cross-signing keys needed to rotate your recovery key safely. Verify this device or restore with your existing recovery key first. Nothing was changed."
        ));
    }
    if backup_exists_on_server && !local_backups_enabled {
        return Err(anyhow!(
            "MISSING_SECRETS_BACKUP_KEY: A key backup exists on the server, but this device does not have the backup decryption key loaded. Rotating now could leave older backed-up messages unrecoverable. Restore with your existing recovery key first. Nothing was changed."
        ));
    }
    if !backup_exists_on_server && !local_backups_enabled {
        return Err(anyhow!(
            "NO_ACTIVE_BACKUP: No active key backup is configured on this account yet. Use 'Enable key backup' instead of creating a new recovery key."
        ));
    }
    Ok(())
}

/// Rotates the account's secret storage recovery key using matrix-sdk's
/// `Recovery::reset_key()`, re-uploading all locally held secrets (including
/// cross-signing private keys and the existing `m.megolm_backup.v1` backup
/// decryption key) **without** deleting or recreating the server key backup.
///
/// The returned key is never logged or persisted by Rust.
pub(crate) async fn reset_recovery_key() -> Result<String> {
    let (client, _) = engine::current_client()?;
    let backups = client.encryption().backups();

    let cross_signing_status = client.encryption().cross_signing_status().await;
    let backup_exists_on_server = backups
        .fetch_exists_on_server()
        .await
        .map_err(|err| anyhow!("Failed to check existing key backup on server: {err:#}"))?;
    let local_backups_enabled = backups.are_enabled().await;

    validate_recovery_key_rotation_readiness(
        cross_signing_status.as_ref(),
        backup_exists_on_server,
        local_backups_enabled,
    )?;

    let new_recovery_key = client
        .encryption()
        .recovery()
        .reset_key()
        .await
        .map_err(|err| anyhow!("Failed to rotate recovery key: {err:#}"))?;

    Ok(new_recovery_key)
}

pub(crate) async fn restore_key_backup(recovery_key: String) -> Result<bool> {
    let (client, _) = engine::current_client()?;
    let trimmed = recovery_key.trim().to_string();
    if trimmed.is_empty() {
        return Err(anyhow!("Recovery key cannot be empty"));
    }
    let compact: String = trimmed.split_whitespace().collect();

    let recovery = client.encryption().recovery();
    if let Err(err) = recovery.recover(&trimmed).await {
        let is_decode_or_mac = matches!(
            &err,
            RecoveryError::SecretStorage(
                SecretStorageError::SecretStorageKey(_) | SecretStorageError::Decryption(_)
            )
        );
        if is_decode_or_mac && !compact.is_empty() && compact != trimmed {
            if let Err(compact_err) = recovery.recover(&compact).await {
                return Err(format_recovery_error(&compact_err));
            }
        } else {
            return Err(format_recovery_error(&err));
        }
    }

    let backups = client.encryption().backups();
    let backups_enabled = backups.are_enabled().await;
    let backup_exists_on_server = backups.fetch_exists_on_server().await.unwrap_or(false);
    if backups_enabled {
        for room in client.joined_rooms() {
            let is_encrypted = room
                .latest_encryption_state()
                .await
                .map(|s| s.is_encrypted())
                .unwrap_or(false);
            if is_encrypted {
                let _ = backups.download_room_keys_for_room(room.room_id()).await;
            }
        }
        Ok(true)
    } else if backup_exists_on_server {
        Err(anyhow!(
            "BACKUP_KEY_NOT_LOADED: Your recovery key unlocked secret storage, but the server-side key backup could not be activated on this device (the backup decryption key may be missing or stored separately). Your server backup was NOT modified or deleted. Use Export / Import Room Keys if older messages remain undecrypted."
        ))
    } else {
        Ok(false)
    }
}

pub(crate) async fn export_room_keys(path: String, passphrase: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let trimmed_path = path.trim();
    if trimmed_path.is_empty() {
        return Err(anyhow!("Export path cannot be empty"));
    }
    if passphrase.is_empty() {
        return Err(anyhow!("Passphrase cannot be empty"));
    }

    client
        .encryption()
        .export_room_keys(std::path::PathBuf::from(trimmed_path), &passphrase, |_| true)
        .await
        .map_err(|err| anyhow!("Failed to export room keys: {err:#}"))?;
    Ok(())
}

pub(crate) async fn import_room_keys(path: String, passphrase: String) -> Result<u64> {
    let (client, _) = engine::current_client()?;
    let trimmed_path = path.trim();
    if trimmed_path.is_empty() {
        return Err(anyhow!("Import path cannot be empty"));
    }
    if passphrase.is_empty() {
        return Err(anyhow!("Passphrase cannot be empty"));
    }

    let result = client
        .encryption()
        .import_room_keys(std::path::PathBuf::from(trimmed_path), &passphrase)
        .await
        .map_err(|err| anyhow!("Failed to import room keys: {err:#}"))?;
    Ok(result.imported_count as u64)
}

pub(crate) async fn download_room_keys(room_id: String) -> Result<()> {
    let (client, _) = engine::current_client()?;
    let owned_id: OwnedRoomId = room_id
        .parse()
        .map_err(|err| anyhow!("Invalid room_id: {err:#}"))?;
    if client.encryption().backups().are_enabled().await {
        client
            .encryption()
            .backups()
            .download_room_keys_for_room(&owned_id)
            .await
            .map_err(|err| anyhow!("Failed to download room keys: {err:#}"))?;
    }
    Ok(())
}

// --- Stage D #17b: Interactive SAS Emoji Verification ---

const MAX_TRACKED_VERIFICATIONS_PER_ACCOUNT: usize = 64;

static TRACKED_VERIFICATIONS: Lazy<Mutex<HashMap<String, Vec<(String, String)>>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

pub(crate) fn record_tracked_verification(
    own_user_id: &str,
    other_user_id: &str,
    flow_id: &str,
) {
    let own = own_user_id.trim();
    let other = other_user_id.trim();
    let flow = flow_id.trim();
    if own.is_empty() || other.is_empty() || flow.is_empty() {
        return;
    }
    let Ok(mut map) = TRACKED_VERIFICATIONS.lock() else {
        return;
    };
    let list = map.entry(own.to_string()).or_default();
    let entry = (other.to_string(), flow.to_string());
    if !list.contains(&entry) {
        if list.len() >= MAX_TRACKED_VERIFICATIONS_PER_ACCOUNT {
            list.remove(0);
        }
        list.push(entry);
    }
}

pub(crate) fn remove_tracked_verification(
    own_user_id: &str,
    other_user_id: &str,
    flow_id: &str,
) {
    let Ok(mut map) = TRACKED_VERIFICATIONS.lock() else {
        return;
    };
    if let Some(list) = map.get_mut(own_user_id.trim()) {
        list.retain(|(u, f)| !(u == other_user_id.trim() && f == flow_id.trim()));
    }
}

fn tracked_verifications_for(own_user_id: &str) -> Vec<(String, String)> {
    let Ok(map) = TRACKED_VERIFICATIONS.lock() else {
        return Vec::new();
    };
    map.get(own_user_id.trim()).cloned().unwrap_or_default()
}

pub(crate) fn validate_verification_flow_id(flow_id: &str) -> Result<String> {
    let trimmed = flow_id.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("Verification flow_id cannot be empty"));
    }
    Ok(trimmed.to_string())
}

pub(crate) fn map_sas_emojis(emojis: Option<[Emoji; 7]>) -> Vec<SasEmojiDto> {
    emojis
        .map(|arr| {
            arr.into_iter()
                .map(|e| SasEmojiDto {
                    symbol: e.symbol.to_string(),
                    description: e.description.to_string(),
                })
                .collect()
        })
        .unwrap_or_default()
}

pub(crate) fn format_sas_cancel_reason(info: &CancelInfo) -> String {
    let reason = info.reason().trim();
    if !reason.is_empty() {
        reason.to_string()
    } else {
        info.cancel_code().to_string()
    }
}

pub(crate) fn classify_sas_state(
    state: &SasState,
    fallback_emojis: Option<[Emoji; 7]>,
) -> (&'static str, Vec<SasEmojiDto>, Option<String>) {
    match state {
        SasState::Created { .. } | SasState::Started { .. } | SasState::Accepted { .. } => {
            ("started", Vec::new(), None)
        }
        SasState::KeysExchanged { emojis, .. } => {
            let mapped =
                map_sas_emojis(emojis.as_ref().map(|e| e.emojis.clone()).or(fallback_emojis));
            ("emojis", mapped, None)
        }
        SasState::Confirmed => ("confirmed", map_sas_emojis(fallback_emojis), None),
        SasState::Done { .. } => ("done", Vec::new(), None),
        SasState::Cancelled(info) => ("cancelled", Vec::new(), Some(format_sas_cancel_reason(info))),
    }
}

pub(crate) fn build_sas_state_dto(
    flow_id: String,
    other_user_id: String,
    other_device_id: Option<String>,
    phase: &str,
    emojis: Vec<SasEmojiDto>,
    cancel_reason: Option<String>,
    is_incoming: bool,
) -> SasVerificationStateDto {
    SasVerificationStateDto {
        flow_id,
        other_user_id,
        other_device_id,
        phase: phase.to_string(),
        emojis,
        cancel_reason,
        is_incoming,
    }
}

fn map_sas_verification_to_dto(sas: &SasVerification, flow_id: &str) -> SasVerificationStateDto {
    let state = sas.state();
    let (phase, emojis, cancel_reason) = classify_sas_state(&state, sas.emoji());
    build_sas_state_dto(
        flow_id.to_string(),
        sas.other_user_id().to_string(),
        Some(sas.other_device().device_id().to_string()),
        phase,
        emojis,
        cancel_reason,
        !sas.we_started(),
    )
}

fn map_verification_request_to_dto(req: &VerificationRequest) -> SasVerificationStateDto {
    let flow_id = req.flow_id().to_string();
    let other_user_id = req.other_user_id().to_string();
    let is_incoming = !req.we_started();

    match req.state() {
        VerificationRequestState::Created { .. } => build_sas_state_dto(
            flow_id,
            other_user_id,
            None,
            "requested",
            Vec::new(),
            None,
            false,
        ),
        VerificationRequestState::Requested {
            other_device_data, ..
        } => build_sas_state_dto(
            flow_id,
            other_user_id,
            Some(other_device_data.device_id().to_string()),
            "requested",
            Vec::new(),
            None,
            true,
        ),
        VerificationRequestState::Ready {
            other_device_data, ..
        } => build_sas_state_dto(
            flow_id,
            other_user_id,
            Some(other_device_data.device_id().to_string()),
            "ready",
            Vec::new(),
            None,
            is_incoming,
        ),
        VerificationRequestState::Transitioned { verification } => match verification {
            Verification::SasV1(sas) => map_sas_verification_to_dto(&sas, &flow_id),
            _ => build_sas_state_dto(
                flow_id,
                other_user_id,
                None,
                "started",
                Vec::new(),
                None,
                is_incoming,
            ),
        },
        VerificationRequestState::Done => build_sas_state_dto(
            flow_id,
            other_user_id,
            None,
            "done",
            Vec::new(),
            None,
            is_incoming,
        ),
        VerificationRequestState::Cancelled(info) => build_sas_state_dto(
            flow_id,
            other_user_id,
            None,
            "cancelled",
            Vec::new(),
            Some(format_sas_cancel_reason(&info)),
            is_incoming,
        ),
    }
}

pub(crate) async fn start_sas_verification(
    user_id: String,
    device_id: Option<String>,
) -> Result<SasVerificationStateDto> {
    let (client, server_name) = engine::current_client()?;
    let target_uid = normalize_user_id(&user_id, &server_name)?;
    let own_uid = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let methods = vec![VerificationMethod::SasV1];

    let req = if let Some(dev_str) = device_id
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let dev_id: &DeviceId = dev_str.into();
        let device = client
            .encryption()
            .get_device(&target_uid, dev_id)
            .await
            .map_err(|err| anyhow!("Failed to load device '{dev_str}': {err:#}"))?
            .ok_or_else(|| anyhow!("Device '{dev_str}' not found for {target_uid}"))?;
        device
            .request_verification_with_methods(methods)
            .await
            .map_err(|err| anyhow!("Failed to request device verification: {err:#}"))?
    } else {
        let identity = client
            .encryption()
            .get_user_identity(&target_uid)
            .await
            .map_err(|err| anyhow!("Failed to load user identity for {target_uid}: {err:#}"))?
            .ok_or_else(|| anyhow!("User identity not found for {target_uid}"))?;
        identity
            .request_verification_with_methods(methods)
            .await
            .map_err(|err| anyhow!("Failed to request user verification: {err:#}"))?
    };

    let flow_id = req.flow_id().to_string();
    record_tracked_verification(&own_uid, target_uid.as_str(), &flow_id);

    if req.is_ready() {
        if let Ok(Some(sas)) = req.start_sas().await {
            return Ok(map_sas_verification_to_dto(&sas, &flow_id));
        }
    }

    Ok(map_verification_request_to_dto(&req))
}

pub(crate) async fn get_sas_verification_state(
    user_id: String,
    flow_id: String,
) -> Result<Option<SasVerificationStateDto>> {
    let clean_flow = validate_verification_flow_id(&flow_id)?;
    let (client, server_name) = engine::current_client()?;
    let target_uid = normalize_user_id(&user_id, &server_name)?;

    if let Some(Verification::SasV1(sas)) = client
        .encryption()
        .get_verification(&target_uid, &clean_flow)
        .await
    {
        // Once a verification flow has been accepted/initiated and the peer
        // sends m.key.verification.start, advance SAS key exchange so the
        // 7 emojis become available promptly on the next poll.
        if matches!(sas.state(), SasState::Started { .. }) && sas.started_from_request() {
            let _ = sas.accept().await;
        }
        return Ok(Some(map_sas_verification_to_dto(&sas, &clean_flow)));
    }

    if let Some(req) = client
        .encryption()
        .get_verification_request(&target_uid, &clean_flow)
        .await
    {
        if req.is_ready() && req.we_started() {
            if let Ok(Some(sas)) = req.start_sas().await {
                return Ok(Some(map_sas_verification_to_dto(&sas, &clean_flow)));
            }
        }
        return Ok(Some(map_verification_request_to_dto(&req)));
    }

    Ok(None)
}

pub(crate) async fn accept_sas_verification(
    user_id: String,
    flow_id: String,
) -> Result<SasVerificationStateDto> {
    let clean_flow = validate_verification_flow_id(&flow_id)?;
    let (client, server_name) = engine::current_client()?;
    let target_uid = normalize_user_id(&user_id, &server_name)?;

    if let Some(req) = client
        .encryption()
        .get_verification_request(&target_uid, &clean_flow)
        .await
    {
        req.accept_with_methods(vec![VerificationMethod::SasV1])
            .await
            .map_err(|err| anyhow!("Failed to accept verification request: {err:#}"))?;

        if let Some(Verification::SasV1(sas)) = client
            .encryption()
            .get_verification(&target_uid, &clean_flow)
            .await
        {
            if matches!(sas.state(), SasState::Started { .. }) {
                let _ = sas.accept().await;
            }
            return Ok(map_sas_verification_to_dto(&sas, &clean_flow));
        }

        if req.is_ready() {
            if let Ok(Some(sas)) = req.start_sas().await {
                return Ok(map_sas_verification_to_dto(&sas, &clean_flow));
            }
        }

        return Ok(map_verification_request_to_dto(&req));
    }

    if let Some(Verification::SasV1(sas)) = client
        .encryption()
        .get_verification(&target_uid, &clean_flow)
        .await
    {
        sas.accept()
            .await
            .map_err(|err| anyhow!("Failed to accept SAS verification: {err:#}"))?;
        return Ok(map_sas_verification_to_dto(&sas, &clean_flow));
    }

    Err(anyhow!(
        "Verification request not found for flow_id '{clean_flow}'"
    ))
}

pub(crate) async fn confirm_sas_verification(
    user_id: String,
    flow_id: String,
) -> Result<SasVerificationStateDto> {
    let clean_flow = validate_verification_flow_id(&flow_id)?;
    let (client, server_name) = engine::current_client()?;
    let target_uid = normalize_user_id(&user_id, &server_name)?;

    let sas = client
        .encryption()
        .get_verification(&target_uid, &clean_flow)
        .await
        .and_then(|v| v.sas())
        .ok_or_else(|| anyhow!("Active SAS verification not found for flow_id '{clean_flow}'"))?;

    sas.confirm()
        .await
        .context("Failed to confirm SAS verification")?;

    Ok(map_sas_verification_to_dto(&sas, &clean_flow))
}

pub(crate) async fn cancel_sas_verification(
    user_id: String,
    flow_id: String,
    mismatch: bool,
) -> Result<()> {
    let clean_flow = validate_verification_flow_id(&flow_id)?;
    let (client, server_name) = engine::current_client()?;
    let target_uid = normalize_user_id(&user_id, &server_name)?;
    let own_uid = client.user_id().map(|u| u.to_string()).unwrap_or_default();

    if let Some(Verification::SasV1(sas)) = client
        .encryption()
        .get_verification(&target_uid, &clean_flow)
        .await
    {
        if mismatch {
            sas.mismatch()
                .await
                .map_err(|err| anyhow!("Failed to report SAS mismatch: {err:#}"))?;
        } else {
            sas.cancel()
                .await
                .map_err(|err| anyhow!("Failed to cancel SAS verification: {err:#}"))?;
        }
        remove_tracked_verification(&own_uid, target_uid.as_str(), &clean_flow);
        return Ok(());
    }

    if let Some(req) = client
        .encryption()
        .get_verification_request(&target_uid, &clean_flow)
        .await
    {
        req.cancel()
            .await
            .map_err(|err| anyhow!("Failed to cancel verification request: {err:#}"))?;
        remove_tracked_verification(&own_uid, target_uid.as_str(), &clean_flow);
        return Ok(());
    }

    remove_tracked_verification(&own_uid, target_uid.as_str(), &clean_flow);
    Ok(())
}

pub(crate) async fn list_pending_verifications() -> Result<Vec<SasVerificationStateDto>> {
    let (client, server_name) = engine::current_client()?;
    let own_uid = client.user_id().map(|u| u.to_string()).unwrap_or_default();
    let tracked = tracked_verifications_for(&own_uid);
    let mut pending = Vec::new();
    let mut stale = Vec::new();

    for (other_user_id, flow_id) in tracked {
        let Ok(target_uid) = normalize_user_id(&other_user_id, &server_name) else {
            stale.push((other_user_id, flow_id));
            continue;
        };

        let dto = if let Some(Verification::SasV1(sas)) = client
            .encryption()
            .get_verification(&target_uid, &flow_id)
            .await
        {
            Some(map_sas_verification_to_dto(&sas, &flow_id))
        } else if let Some(req) = client
            .encryption()
            .get_verification_request(&target_uid, &flow_id)
            .await
        {
            Some(map_verification_request_to_dto(&req))
        } else {
            None
        };

        match dto {
            Some(state) if state.phase != "done" && state.phase != "cancelled" => {
                pending.push(state);
            }
            _ => {
                stale.push((other_user_id, flow_id));
            }
        }
    }

    for (other_user_id, flow_id) in stale {
        remove_tracked_verification(&own_uid, &other_user_id, &flow_id);
    }

    Ok(pending)
}

#[cfg(test)]
mod tests {
    use super::*;

    // --- BUG-015 cross-signing readiness tests ---
    fn complete_status() -> matrix_sdk::encryption::CrossSigningStatus {
        matrix_sdk::encryption::CrossSigningStatus {
            has_master: true,
            has_self_signing: true,
            has_user_signing: true,
        }
    }

    fn verified_own_device() -> OwnDeviceVerificationState {
        OwnDeviceVerificationState {
            is_verified: true,
            is_cross_signed_by_owner: true,
            is_verified_with_cross_signing: true,
        }
    }

    #[test]
    fn bug015_none_cross_signing_status_is_not_ready() {
        assert!(!is_cross_signing_ready_from_state(
            None,
            Some(verified_own_device()),
        ));
    }

    #[test]
    fn bug015_empty_cross_signing_status_is_not_ready() {
        let status = matrix_sdk::encryption::CrossSigningStatus {
            has_master: false,
            has_self_signing: false,
            has_user_signing: false,
        };
        assert!(!is_cross_signing_ready_from_state(
            Some(&status),
            Some(verified_own_device()),
        ));
    }

    #[test]
    fn bug015_partial_cross_signing_keys_are_not_ready() {
        let missing_master = matrix_sdk::encryption::CrossSigningStatus {
            has_master: false,
            has_self_signing: true,
            has_user_signing: true,
        };
        assert!(!is_cross_signing_ready_from_state(
            Some(&missing_master),
            Some(verified_own_device()),
        ));

        let missing_self = matrix_sdk::encryption::CrossSigningStatus {
            has_master: true,
            has_self_signing: false,
            has_user_signing: true,
        };
        assert!(!is_cross_signing_ready_from_state(
            Some(&missing_self),
            Some(verified_own_device()),
        ));

        let missing_user = matrix_sdk::encryption::CrossSigningStatus {
            has_master: true,
            has_self_signing: true,
            has_user_signing: false,
        };
        assert!(!is_cross_signing_ready_from_state(
            Some(&missing_user),
            Some(verified_own_device()),
        ));
    }

    #[test]
    fn bug015_complete_status_without_own_device_is_not_ready() {
        assert!(!is_cross_signing_ready_from_state(
            Some(&complete_status()),
            None,
        ));
    }

    #[test]
    fn bug015_complete_status_with_unverified_own_device_is_not_ready() {
        let unverified = OwnDeviceVerificationState {
            is_verified: false,
            is_cross_signed_by_owner: false,
            is_verified_with_cross_signing: false,
        };
        assert!(!is_cross_signing_ready_from_state(
            Some(&complete_status()),
            Some(unverified),
        ));
    }

    #[test]
    fn bug015_complete_status_with_only_local_trust_is_not_ready() {
        let locally_trusted_only = OwnDeviceVerificationState {
            is_verified: true,
            is_cross_signed_by_owner: false,
            is_verified_with_cross_signing: false,
        };
        assert!(!is_cross_signing_ready_from_state(
            Some(&complete_status()),
            Some(locally_trusted_only),
        ));
    }

    #[test]
    fn bug015_complete_status_with_cross_signed_but_unverified_identity_is_not_ready() {
        let unverified_identity = OwnDeviceVerificationState {
            is_verified: true,
            is_cross_signed_by_owner: true,
            is_verified_with_cross_signing: false,
        };
        assert!(!is_cross_signing_ready_from_state(
            Some(&complete_status()),
            Some(unverified_identity),
        ));
    }

    #[test]
    fn bug015_complete_status_with_verified_cross_signed_own_device_is_ready() {
        assert!(is_cross_signing_ready_from_state(
            Some(&complete_status()),
            Some(verified_own_device()),
        ));
    }

    // --- Recovery key rotation readiness tests ---
    #[test]
    fn recovery_rotation_refuses_when_cross_signing_missing_or_partial() {
        let err_none = validate_recovery_key_rotation_readiness(None, true, true)
            .expect_err("must refuse when cross-signing status is None");
        assert!(err_none.to_string().starts_with("MISSING_SECRETS_CROSS_SIGNING:"));

        let partial = matrix_sdk::encryption::CrossSigningStatus {
            has_master: true,
            has_self_signing: false,
            has_user_signing: true,
        };
        let err_partial = validate_recovery_key_rotation_readiness(Some(&partial), true, true)
            .expect_err("must refuse when cross-signing keys are partial");
        assert!(err_partial.to_string().starts_with("MISSING_SECRETS_CROSS_SIGNING:"));
    }

    #[test]
    fn recovery_rotation_refuses_when_server_backup_exists_without_local_key() {
        let err = validate_recovery_key_rotation_readiness(Some(&complete_status()), true, false)
            .expect_err("must refuse when server backup exists without local decryption key");
        assert!(err.to_string().starts_with("MISSING_SECRETS_BACKUP_KEY:"));
    }

    #[test]
    fn recovery_rotation_refuses_when_no_active_backup_exists() {
        let err = validate_recovery_key_rotation_readiness(Some(&complete_status()), false, false)
            .expect_err("must refuse when no backup exists yet");
        assert!(err.to_string().starts_with("NO_ACTIVE_BACKUP:"));
    }

    #[test]
    fn recovery_rotation_allows_when_all_secrets_and_local_backup_are_present() {
        validate_recovery_key_rotation_readiness(Some(&complete_status()), true, true)
            .expect("complete cross-signing + active local backup must be allowed");
    }

    // --- Stage D #17b: SAS Emoji Verification unit tests ---

    fn sample_seven_emojis() -> [Emoji; 7] {
        [
            Emoji { symbol: "🐶", description: "Dog" },
            Emoji { symbol: "🐱", description: "Cat" },
            Emoji { symbol: "🦁", description: "Lion" },
            Emoji { symbol: "🐎", description: "Horse" },
            Emoji { symbol: "🦄", description: "Unicorn" },
            Emoji { symbol: "🐷", description: "Pig" },
            Emoji { symbol: "🐘", description: "Elephant" },
        ]
    }

    #[test]
    fn stage_d_17b_map_sas_emojis_preserves_all_seven_in_order() {
        assert!(map_sas_emojis(None).is_empty());

        let mapped = map_sas_emojis(Some(sample_seven_emojis()));
        assert_eq!(mapped.len(), 7);
        assert_eq!(mapped[0].symbol, "🐶");
        assert_eq!(mapped[0].description, "Dog");
        assert_eq!(mapped[6].symbol, "🐘");
        assert_eq!(mapped[6].description, "Elephant");
    }

    #[test]
    fn stage_d_17b_classify_sas_state_maps_all_phases() {
        let (phase_confirmed, emojis_confirmed, reason_confirmed) =
            classify_sas_state(&SasState::Confirmed, Some(sample_seven_emojis()));
        assert_eq!(phase_confirmed, "confirmed");
        assert_eq!(emojis_confirmed.len(), 7);
        assert!(reason_confirmed.is_none());

        let (phase_done, emojis_done, reason_done) = classify_sas_state(
            &SasState::Done {
                verified_devices: Vec::new(),
                verified_identities: Vec::new(),
            },
            None,
        );
        assert_eq!(phase_done, "done");
        assert!(emojis_done.is_empty());
        assert!(reason_done.is_none());

        let (phase_exchanged, emojis_exchanged, reason_exchanged) = classify_sas_state(
            &SasState::KeysExchanged {
                emojis: None,
                decimals: (1234, 5678, 9012),
            },
            Some(sample_seven_emojis()),
        );
        assert_eq!(phase_exchanged, "emojis");
        assert_eq!(emojis_exchanged.len(), 7);
        assert!(reason_exchanged.is_none());
    }

    #[test]
    fn stage_d_17b_validation_and_tracked_verification_registry_are_isolated() {
        assert!(validate_verification_flow_id("").is_err());
        assert!(validate_verification_flow_id("   ").is_err());
        assert_eq!(
            validate_verification_flow_id("  flow-123  ").unwrap(),
            "flow-123"
        );

        let acc_a = "@test_sas_a:example.org";
        let acc_b = "@test_sas_b:example.org";
        record_tracked_verification(acc_a, "@peer:example.org", "txn-1");
        record_tracked_verification(acc_a, "@peer:example.org", "txn-1"); // dedupe
        record_tracked_verification(acc_b, "@other:example.org", "txn-2");

        let list_a = tracked_verifications_for(acc_a);
        let list_b = tracked_verifications_for(acc_b);
        assert_eq!(list_a, vec![("@peer:example.org".to_string(), "txn-1".to_string())]);
        assert_eq!(list_b, vec![("@other:example.org".to_string(), "txn-2".to_string())]);

        remove_tracked_verification(acc_a, "@peer:example.org", "txn-1");
        remove_tracked_verification(acc_b, "@other:example.org", "txn-2");
        assert!(tracked_verifications_for(acc_a).is_empty());
        assert!(tracked_verifications_for(acc_b).is_empty());

        let dto = build_sas_state_dto(
            "flow-abc".to_string(),
            "@bob:example.org".to_string(),
            Some("DEV1".to_string()),
            "requested",
            Vec::new(),
            None,
            true,
        );
        assert_eq!(dto.flow_id, "flow-abc");
        assert_eq!(dto.other_device_id.as_deref(), Some("DEV1"));
        assert_eq!(dto.phase, "requested");
        assert!(dto.is_incoming);
    }
}
