package io.github.mirhajian.brisk

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Restarts [BriskSyncService] after device reboot or app update when the user
 * has explicitly opted into background notifications.
 *
 * Uses Android 14/15 `remoteMessaging` foreground service type (which is not
 * blocked from `BOOT_COMPLETED` and does not have the 6-hour `dataSync` cap),
 * and gracefully swallows `ForegroundServiceStartNotAllowedException` if OEM
 * battery restrictions deny background start.
 */
class BriskBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED &&
            action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }
        if (!BriskBgCredentialsStore.isEnabled(context)) return
        val cfg = BriskBgCredentialsStore.loadConfig(context) ?: return
        if (!cfg.enabled || cfg.accounts.isEmpty()) return
        BriskSyncService.start(context.applicationContext)
    }
}
