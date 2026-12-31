package io.github.mirhajian.brisk

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Lightweight foreground service keeping active Brisk calls (and optional
 * MediaProjection screen sharing) alive when the app enters background or
 * system Picture-in-Picture mode.
 */
class BriskCallService : Service() {

    private var currentTitle: String = DEFAULT_TITLE
    private var currentSubtitle: String = DEFAULT_SUBTITLE
    private var currentCameraOn: Boolean = false
    private var currentMicMuted: Boolean = false
    private var isScreenSharing: Boolean = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureCallChannel(this)

        when (intent?.action) {
            ACTION_STOP -> {
                isServiceActive.set(false)
                isScreenSharing = false
                notifyScreenShareCallbacks(false)
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                manager?.cancel(NOTIFICATION_ID)
                stopSelf()
                return START_NOT_STICKY
            }

            ACTION_START_SCREEN_SHARE -> {
                isServiceActive.set(true)
                intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }?.let {
                    currentTitle = it
                }
                if (intent.hasExtra(EXTRA_CAMERA_ON)) {
                    currentCameraOn = intent.getBooleanExtra(EXTRA_CAMERA_ON, currentCameraOn)
                }
                if (intent.hasExtra(EXTRA_MIC_MUTED)) {
                    currentMicMuted = intent.getBooleanExtra(EXTRA_MIC_MUTED, currentMicMuted)
                }
                isScreenSharing = true
                currentSubtitle = resolveSubtitle(intent.getStringExtra(EXTRA_SUBTITLE), screenShare = true)
                val notification = buildCallNotification(currentTitle, currentSubtitle)
                val projectionActive = startForegroundCompat(notification, currentCameraOn, screenShare = true)
                notifyScreenShareCallbacks(projectionActive)
                return START_STICKY
            }

            ACTION_STOP_SCREEN_SHARE -> {
                if (!isServiceActive.get()) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }?.let {
                    currentTitle = it
                }
                if (intent.hasExtra(EXTRA_CAMERA_ON)) {
                    currentCameraOn = intent.getBooleanExtra(EXTRA_CAMERA_ON, currentCameraOn)
                }
                if (intent.hasExtra(EXTRA_MIC_MUTED)) {
                    currentMicMuted = intent.getBooleanExtra(EXTRA_MIC_MUTED, currentMicMuted)
                }
                isScreenSharing = false
                currentSubtitle = resolveSubtitle(intent.getStringExtra(EXTRA_SUBTITLE), screenShare = false)
                val notification = buildCallNotification(currentTitle, currentSubtitle)
                startForegroundCompat(notification, currentCameraOn, screenShare = false)
                return START_STICKY
            }

            ACTION_UPDATE -> {
                // Never resurrect a foreground notification after ACTION_STOP / hangup.
                if (!isServiceActive.get()) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                val previousCameraOn = currentCameraOn
                val previousScreenSharing = isScreenSharing
                intent.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() }?.let {
                    currentTitle = it
                }
                if (intent.hasExtra(EXTRA_CAMERA_ON)) {
                    currentCameraOn = intent.getBooleanExtra(EXTRA_CAMERA_ON, currentCameraOn)
                }
                if (intent.hasExtra(EXTRA_MIC_MUTED)) {
                    currentMicMuted = intent.getBooleanExtra(EXTRA_MIC_MUTED, currentMicMuted)
                }
                if (intent.hasExtra(EXTRA_SCREEN_SHARE)) {
                    isScreenSharing = intent.getBooleanExtra(EXTRA_SCREEN_SHARE, isScreenSharing)
                }
                currentSubtitle = resolveSubtitle(intent.getStringExtra(EXTRA_SUBTITLE), isScreenSharing)
                val notification = buildCallNotification(currentTitle, currentSubtitle)
                if (previousCameraOn != currentCameraOn || previousScreenSharing != isScreenSharing) {
                    startForegroundCompat(notification, currentCameraOn, isScreenSharing)
                } else {
                    val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    manager.notify(NOTIFICATION_ID, notification)
                }
                return START_STICKY
            }

            else -> {
                isServiceActive.set(true)
                currentTitle = intent?.getStringExtra(EXTRA_TITLE)?.takeIf { it.isNotBlank() } ?: DEFAULT_TITLE
                currentCameraOn = intent?.getBooleanExtra(EXTRA_CAMERA_ON, false) ?: false
                currentMicMuted = intent?.getBooleanExtra(EXTRA_MIC_MUTED, false) ?: false
                // Never attempt to restore MEDIA_PROJECTION on null-intent OS restart (no consent token).
                isScreenSharing = intent?.getBooleanExtra(EXTRA_SCREEN_SHARE, false) ?: false
                currentSubtitle = resolveSubtitle(intent?.getStringExtra(EXTRA_SUBTITLE), isScreenSharing)
                val notification = buildCallNotification(currentTitle, currentSubtitle)
                startForegroundCompat(notification, currentCameraOn, isScreenSharing)
                return START_STICKY
            }
        }
    }

    override fun onDestroy() {
        isServiceActive.set(false)
        isScreenSharing = false
        notifyScreenShareCallbacks(false)
        super.onDestroy()
    }

    private fun resolveSubtitle(rawSubtitle: String?, screenShare: Boolean): String {
        if (screenShare) {
            return when {
                rawSubtitle.isNullOrBlank() || rawSubtitle == DEFAULT_SUBTITLE -> SCREEN_SHARE_SUBTITLE
                rawSubtitle.contains("Screen sharing", ignoreCase = true) -> rawSubtitle
                else -> "Screen sharing · $rawSubtitle"
            }
        }
        return rawSubtitle?.takeIf { it.isNotBlank() } ?: DEFAULT_SUBTITLE
    }

    /**
     * Starts or updates the foreground service with the appropriate FGS types.
     * Returns `true` if `MEDIA_PROJECTION` was requested and accepted (or not requested),
     * and `false` if the OS rejected `MEDIA_PROJECTION` via [SecurityException].
     */
    private fun startForegroundCompat(
        notification: Notification,
        cameraOn: Boolean,
        screenShare: Boolean,
    ): Boolean {
        if (Build.VERSION.SDK_INT >= 34) {
            var baseType = 0
            if (hasPermission(Manifest.permission.RECORD_AUDIO)) {
                baseType = baseType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            if (cameraOn && hasPermission(Manifest.permission.CAMERA)) {
                baseType = baseType or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            if (baseType == 0) {
                baseType = ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL
            }

            val serviceType = if (screenShare) {
                baseType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            } else {
                baseType
            }

            try {
                ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, serviceType)
                return true
            } catch (_: SecurityException) {
                // If MEDIA_PROJECTION is denied (e.g., missing/expired consent token on Android 14+),
                // fall back cleanly to the base call FGS type so the ongoing call stays alive.
                isScreenSharing = false
                val fallbackNotification = if (screenShare) {
                    currentSubtitle = resolveSubtitle(null, screenShare = false)
                    buildCallNotification(currentTitle, currentSubtitle)
                } else {
                    notification
                }
                try {
                    ServiceCompat.startForeground(this, NOTIFICATION_ID, fallbackNotification, baseType)
                } catch (_: SecurityException) {
                    // Fall back to plain notification if the OS denies the requested FGS type
                    // (e.g., phoneCall without dialer role or revoked runtime permission).
                    val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    manager.notify(NOTIFICATION_ID, fallbackNotification)
                }
                return !screenShare
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val serviceType = if (screenShare) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            } else {
                0
            }
            try {
                ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, serviceType)
                return true
            } catch (_: SecurityException) {
                isScreenSharing = false
                val fallbackNotification = if (screenShare) {
                    currentSubtitle = resolveSubtitle(null, screenShare = false)
                    buildCallNotification(currentTitle, currentSubtitle)
                } else {
                    notification
                }
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.notify(NOTIFICATION_ID, fallbackNotification)
                return !screenShare
            }
        } else {
            ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, 0)
            return true
        }
    }

    private fun hasPermission(permission: String): Boolean =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    private fun buildCallNotification(title: String, subtitle: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(this, ONGOING_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setAutoCancel(false)
            .setContentIntent(contentIntent)
            .build()
    }

    companion object {
        const val CHANNEL_ID = "brisk_calls"
        const val ONGOING_CHANNEL_ID = "brisk_calls_ongoing"
        const val NOTIFICATION_ID = 4201

        const val DEFAULT_TITLE = "Brisk Call"
        const val DEFAULT_SUBTITLE = "Call in progress"
        const val SCREEN_SHARE_SUBTITLE = "Screen sharing · Call in progress"

        const val ACTION_START = "io.github.mirhajian.brisk.action.CALL_START"
        const val ACTION_UPDATE = "io.github.mirhajian.brisk.action.CALL_UPDATE"
        const val ACTION_STOP = "io.github.mirhajian.brisk.action.CALL_STOP"
        const val ACTION_START_SCREEN_SHARE = "io.github.mirhajian.brisk.action.SCREEN_SHARE_START"
        const val ACTION_STOP_SCREEN_SHARE = "io.github.mirhajian.brisk.action.SCREEN_SHARE_STOP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE = "subtitle"
        const val EXTRA_CAMERA_ON = "cameraOn"
        const val EXTRA_MIC_MUTED = "micMuted"
        const val EXTRA_SCREEN_SHARE = "screenShare"

        private val isServiceActive = AtomicBoolean(false)
        private val mainHandler = Handler(Looper.getMainLooper())
        private val pendingScreenShareCallbacks = mutableListOf<(Boolean) -> Unit>()

        private fun notifyScreenShareCallbacks(granted: Boolean) {
            val callbacks = synchronized(pendingScreenShareCallbacks) {
                if (pendingScreenShareCallbacks.isEmpty()) return
                val copy = pendingScreenShareCallbacks.toList()
                pendingScreenShareCallbacks.clear()
                copy
            }
            for (cb in callbacks) {
                cb(granted)
            }
        }

        fun ensureCallChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Calls",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Incoming Brisk calls"
                    setSound(null, null)
                    enableVibration(true)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(channel)
            }
            if (manager.getNotificationChannel(ONGOING_CHANNEL_ID) == null) {
                val ongoingChannel = NotificationChannel(
                    ONGOING_CHANNEL_ID,
                    "Ongoing Calls",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Silent ongoing Brisk call status"
                    setSound(null, null)
                    enableVibration(false)
                    setShowBadge(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(ongoingChannel)
            }
        }

        fun start(
            context: Context,
            title: String,
            subtitle: String,
            cameraOn: Boolean,
            micMuted: Boolean,
            screenShare: Boolean = false,
        ) {
            isServiceActive.set(true)
            val intent = Intent(context, BriskCallService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_SUBTITLE, subtitle)
                putExtra(EXTRA_CAMERA_ON, cameraOn)
                putExtra(EXTRA_MIC_MUTED, micMuted)
                putExtra(EXTRA_SCREEN_SHARE, screenShare)
            }
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (_: IllegalStateException) {
                isServiceActive.set(false)
                // App may be restricted from starting a foreground service in rare OS states.
            } catch (_: SecurityException) {
                isServiceActive.set(false)
                // Runtime permissions may not be granted yet.
            }
        }

        fun update(
            context: Context,
            title: String,
            subtitle: String,
            cameraOn: Boolean,
            micMuted: Boolean,
            screenShare: Boolean? = null,
        ) {
            if (!isServiceActive.get()) return
            val intent = Intent(context, BriskCallService::class.java).apply {
                action = ACTION_UPDATE
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_SUBTITLE, subtitle)
                putExtra(EXTRA_CAMERA_ON, cameraOn)
                putExtra(EXTRA_MIC_MUTED, micMuted)
                if (screenShare != null) {
                    putExtra(EXTRA_SCREEN_SHARE, screenShare)
                }
            }
            try {
                context.startService(intent)
            } catch (_: IllegalStateException) {
                // Ignore if service is not running in background-restricted state.
            }
        }

        /**
         * Starts or upgrades the foreground call service with
         * [ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION].
         *
         * Invokes [onReady] on the main thread after `startForeground` has
         * executed (or timed out / been denied) so callers do not race
         * `MediaProjectionManager.getMediaProjection()`.
         */
        fun startScreenShare(
            context: Context,
            title: String? = null,
            subtitle: String? = null,
            cameraOn: Boolean? = null,
            micMuted: Boolean? = null,
            onReady: ((Boolean) -> Unit)? = null,
        ) {
            val intent = Intent(context, BriskCallService::class.java).apply {
                action = ACTION_START_SCREEN_SHARE
                if (!title.isNullOrBlank()) putExtra(EXTRA_TITLE, title)
                if (!subtitle.isNullOrBlank()) putExtra(EXTRA_SUBTITLE, subtitle)
                if (cameraOn != null) putExtra(EXTRA_CAMERA_ON, cameraOn)
                if (micMuted != null) putExtra(EXTRA_MIC_MUTED, micMuted)
                putExtra(EXTRA_SCREEN_SHARE, true)
            }

            if (onReady == null) {
                try {
                    ContextCompat.startForegroundService(context, intent)
                } catch (_: IllegalStateException) {
                    // App may be restricted from starting a foreground service.
                } catch (_: SecurityException) {
                    // MediaProjection or foreground permission denied.
                }
                return
            }

            val completed = AtomicBoolean(false)
            lateinit var timeoutRunnable: Runnable
            val callback: (Boolean) -> Unit = { ok ->
                if (completed.compareAndSet(false, true)) {
                    mainHandler.removeCallbacks(timeoutRunnable)
                    onReady(ok)
                }
            }
            timeoutRunnable = Runnable {
                synchronized(pendingScreenShareCallbacks) {
                    pendingScreenShareCallbacks.remove(callback)
                }
                callback(false)
            }

            synchronized(pendingScreenShareCallbacks) {
                pendingScreenShareCallbacks.add(callback)
            }
            mainHandler.postDelayed(timeoutRunnable, 1500L)

            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (_: IllegalStateException) {
                synchronized(pendingScreenShareCallbacks) {
                    pendingScreenShareCallbacks.remove(callback)
                }
                callback(false)
            } catch (_: SecurityException) {
                synchronized(pendingScreenShareCallbacks) {
                    pendingScreenShareCallbacks.remove(callback)
                }
                callback(false)
            }
        }

        fun stopScreenShare(
            context: Context,
            title: String? = null,
            subtitle: String? = null,
            cameraOn: Boolean? = null,
            micMuted: Boolean? = null,
        ) {
            val intent = Intent(context, BriskCallService::class.java).apply {
                action = ACTION_STOP_SCREEN_SHARE
                if (!title.isNullOrBlank()) putExtra(EXTRA_TITLE, title)
                if (!subtitle.isNullOrBlank()) putExtra(EXTRA_SUBTITLE, subtitle)
                if (cameraOn != null) putExtra(EXTRA_CAMERA_ON, cameraOn)
                if (micMuted != null) putExtra(EXTRA_MIC_MUTED, micMuted)
                putExtra(EXTRA_SCREEN_SHARE, false)
            }
            try {
                context.startService(intent)
            } catch (_: IllegalStateException) {
                // Ignore if service is not running in background-restricted state.
            } catch (_: SecurityException) {
                // Ignore if restricted.
            }
        }

        fun stop(context: Context) {
            isServiceActive.set(false)
            val intent = Intent(context, BriskCallService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                context.startService(intent)
            } catch (_: IllegalStateException) {
                context.stopService(Intent(context, BriskCallService::class.java))
            }
            try {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                manager?.cancel(NOTIFICATION_ID)
            } catch (_: Exception) {
                // Ignore if NotificationManager is unavailable.
            }
        }
    }
}
