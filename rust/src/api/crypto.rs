use std::time::Duration;

use anyhow::{Result, anyhow};
use matrix_sdk::encryption::recovery::RecoveryError;
use matrix_sdk::encryption::secret_storage::{ImportError, SecretStorageError};
use matrix_sdk::ruma::OwnedRoomId;

use crate::engine;

use super::matrix_api::EncryptionStatusDto;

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
}
