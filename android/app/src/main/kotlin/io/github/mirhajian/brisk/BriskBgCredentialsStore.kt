package io.github.mirhajian.brisk

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Android Keystore (AES-256-GCM) credential store for the
 * opt-in background sync service. Access tokens are never persisted in
 * plaintext; turning off background notifications or logging out wipes the
 * encrypted blob immediately.
 */
object BriskBgCredentialsStore {

    private const val PREFS_NAME = "brisk_bg_sync_secure"
    private const val KEY_ENABLED = "bg_sync_enabled"
    private const val KEY_ENCRYPTED_CONFIG = "bg_sync_config_enc"
    private const val KEY_IV = "bg_sync_config_iv"
    private const val KEY_SYNC_TOKENS_PREFIX = "since_"
    private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
    private const val KEY_ALIAS = "brisk_bg_sync_aes_v1"
    private const val GCM_TAG_BITS = 128

    data class AccountConfig(
        val userId: String,
        val homeserverUrl: String,
        val accessToken: String,
        val displayName: String,
        val mutedRoomIds: Set<String>,
        val muteAll: Boolean,
    )

    data class SyncConfig(
        val enabled: Boolean,
        val notificationsEnabled: Boolean,
        val hideOnLockScreen: Boolean,
        val isAppLocked: Boolean,
        val accounts: List<AccountConfig>,
    )

    private val lock = Any()

    fun isEnabled(context: Context): Boolean {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getBoolean(KEY_ENABLED, false)
    }

    fun saveConfig(context: Context, config: SyncConfig) {
        synchronized(lock) {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!config.enabled || config.accounts.isEmpty()) {
                clearLocked(prefs)
                return
            }

            val root = JSONObject().apply {
                put("notificationsEnabled", config.notificationsEnabled)
                put("hideOnLockScreen", config.hideOnLockScreen)
                put("isAppLocked", config.isAppLocked)
                val arr = JSONArray()
                for (acc in config.accounts) {
                    if (acc.userId.isBlank() || acc.homeserverUrl.isBlank() || acc.accessToken.isBlank()) {
                        continue
                    }
                    val muted = JSONArray()
                    for (rid in acc.mutedRoomIds) {
                        muted.put(rid)
                    }
                    arr.put(
                        JSONObject().apply {
                            put("userId", acc.userId)
                            put("homeserverUrl", acc.homeserverUrl)
                            put("accessToken", acc.accessToken)
                            put("displayName", acc.displayName)
                            put("mutedRoomIds", muted)
                            put("muteAll", acc.muteAll)
                        },
                    )
                }
                put("accounts", arr)
            }

            val plaintext = root.toString().toByteArray(Charsets.UTF_8)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
            val iv = cipher.iv
            val ciphertext = cipher.doFinal(plaintext)

            prefs.edit()
                .putBoolean(KEY_ENABLED, true)
                .putString(KEY_IV, Base64.encodeToString(iv, Base64.NO_WRAP))
                .putString(KEY_ENCRYPTED_CONFIG, Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                .apply()
        }
    }

    fun loadConfig(context: Context): SyncConfig? {
        synchronized(lock) {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_ENABLED, false)) return null
            val ivB64 = prefs.getString(KEY_IV, null) ?: return null
            val encB64 = prefs.getString(KEY_ENCRYPTED_CONFIG, null) ?: return null

            return try {
                val iv = Base64.decode(ivB64, Base64.NO_WRAP)
                val ciphertext = Base64.decode(encB64, Base64.NO_WRAP)
                val key = getExistingSecretKey() ?: return null
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
                val plaintext = cipher.doFinal(ciphertext)
                val root = JSONObject(String(plaintext, Charsets.UTF_8))

                val accounts = mutableListOf<AccountConfig>()
                val arr = root.optJSONArray("accounts") ?: JSONArray()
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val userId = obj.optString("userId", "").trim()
                    val homeserverUrl = obj.optString("homeserverUrl", "").trim()
                    val accessToken = obj.optString("accessToken", "").trim()
                    if (userId.isEmpty() || homeserverUrl.isEmpty() || accessToken.isEmpty()) continue
                    val mutedSet = mutableSetOf<String>()
                    val mutedArr = obj.optJSONArray("mutedRoomIds")
                    if (mutedArr != null) {
                        for (j in 0 until mutedArr.length()) {
                            val rid = mutedArr.optString(j, "")
                            if (rid.isNotEmpty()) mutedSet.add(rid)
                        }
                    }
                    accounts.add(
                        AccountConfig(
                            userId = userId,
                            homeserverUrl = homeserverUrl,
                            accessToken = accessToken,
                            displayName = obj.optString("displayName", ""),
                            mutedRoomIds = mutedSet,
                            muteAll = obj.optBoolean("muteAll", false),
                        ),
                    )
                }

                SyncConfig(
                    enabled = true,
                    notificationsEnabled = root.optBoolean("notificationsEnabled", true),
                    hideOnLockScreen = root.optBoolean("hideOnLockScreen", false),
                    isAppLocked = root.optBoolean("isAppLocked", false),
                    accounts = accounts,
                )
            } catch (_: Exception) {
                null
            }
        }
    }

    fun getSinceToken(context: Context, userId: String): String? {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString("$KEY_SYNC_TOKENS_PREFIX$userId", null)
    }

    fun saveSinceToken(context: Context, userId: String, token: String) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString("$KEY_SYNC_TOKENS_PREFIX$userId", token).apply()
    }

    fun clear(context: Context) {
        synchronized(lock) {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            clearLocked(prefs)
        }
    }

    private fun clearLocked(prefs: android.content.SharedPreferences) {
        prefs.edit().clear().apply()
    }

    private fun getExistingSecretKey(): SecretKey? {
        val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        return (keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.secretKey
    }

    private fun getOrCreateSecretKey(): SecretKey {
        getExistingSecretKey()?.let { return it }
        val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGen.init(spec)
        return keyGen.generateKey()
    }
}
