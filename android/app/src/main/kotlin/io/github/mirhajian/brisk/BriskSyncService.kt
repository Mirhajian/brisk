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
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

/**
 * Opt-in background Matrix `/_matrix/client/v3/sync` foreground service for
 * closed-app notifications on Android without external push servers.
 *
 * Android 14/15 compliance:
 * - Declares `foregroundServiceType="remoteMessaging"` (designed for persistent
 *   messaging connections; NOT subject to the Android 15 6-hour `dataSync` cap
 *   and NOT blocked from `BOOT_COMPLETED`).
 * - Implements [onTimeout] defensively to stop cleanly if the OS ever signals a
 *   foreground service timeout.
 * - Uses [ConnectivityManager.NetworkCallback] to pause polling while offline
 *   and resume immediately on network transitions (Wi-Fi <-> cellular).
 * - Suspends its native HTTP poll whenever the Flutter UI process is active so
 *   Rust SDK sync and [BriskSyncService] never double-poll or double-notify.
 */
class BriskSyncService : Service() {

    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private val isNetworkAvailable = AtomicBoolean(true)
    private val running = AtomicBoolean(false)
    private val wakeSignal = Object()
    private val workerThreads = ConcurrentHashMap<String, Thread>()
    private val activeConnections = ConcurrentHashMap<String, HttpURLConnection>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannels(this)
        registerNetworkCallback()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannels(this)
        when (intent?.action) {
            ACTION_STOP -> {
                stopServiceCleanly()
                return START_NOT_STICKY
            }

            ACTION_REFRESH -> {
                if (!BriskBgCredentialsStore.isEnabled(this)) {
                    stopServiceCleanly()
                    return START_NOT_STICKY
                }
                if (running.get()) {
                    reconcileWorkers()
                    wakeAll()
                    return START_STICKY
                }
            }
        }

        val config = BriskBgCredentialsStore.loadConfig(this)
        if (config == null || !config.enabled || config.accounts.isEmpty()) {
            stopServiceCleanly()
            return START_NOT_STICKY
        }

        if (!startForegroundCompat(buildOngoingNotification())) {
            stopServiceCleanly()
            return START_NOT_STICKY
        }

        if (running.compareAndSet(false, true)) {
            isRunning.set(true)
            startedAtMs.set(System.currentTimeMillis())
        }
        reconcileWorkers()
        wakeAll()
        return START_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Defensive Android 14/15 timeout guard: stop cleanly within the OS grace window.
        stopServiceCleanly()
    }

    override fun onDestroy() {
        running.set(false)
        isRunning.set(false)
        unregisterNetworkCallback()
        stopAllWorkers()
        super.onDestroy()
    }

    private fun stopServiceCleanly() {
        running.set(false)
        isRunning.set(false)
        stopAllWorkers()
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (_: Exception) {
            // Ignore teardown errors.
        }
        stopSelf()
    }

    private fun startForegroundCompat(notification: Notification): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= 34) {
                ServiceCompat.startForeground(
                    this,
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (_: SecurityException) {
            false
        } catch (_: IllegalStateException) {
            // ForegroundServiceStartNotAllowedException subclasses IllegalStateException on API 31+.
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun buildOngoingNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            NOTIFICATION_ID,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, SYNC_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Brisk")
            .setContentText("Connected in the background for notifications")
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .setContentIntent(pendingIntent)
            .build()
    }

    private fun registerNetworkCallback() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        connectivityManager = cm
        isNetworkAvailable.set(hasValidatedInternet(cm))
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                isNetworkAvailable.set(true)
                networkTransitions.incrementAndGet()
                abortActiveConnections()
                wakeAll()
            }

            override fun onLost(network: Network) {
                val stillConnected = hasValidatedInternet(cm)
                isNetworkAvailable.set(stillConnected)
                networkTransitions.incrementAndGet()
                if (!stillConnected) {
                    abortActiveConnections()
                }
                wakeAll()
            }

            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities,
            ) {
                val connected = networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                if (connected != isNetworkAvailable.getAndSet(connected)) {
                    networkTransitions.incrementAndGet()
                    if (!connected) {
                        abortActiveConnections()
                    }
                    wakeAll()
                }
            }
        }
        networkCallback = callback
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                cm.registerDefaultNetworkCallback(callback)
            } else {
                val request = NetworkRequest.Builder()
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .build()
                cm.registerNetworkCallback(request, callback)
            }
        } catch (_: Exception) {
            isNetworkAvailable.set(true)
        }
    }

    private fun unregisterNetworkCallback() {
        val cm = connectivityManager ?: return
        val cb = networkCallback ?: return
        try {
            cm.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
            // Ignore already-unregistered callback.
        }
        networkCallback = null
    }

    private fun hasValidatedInternet(cm: ConnectivityManager): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val active = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(active) ?: return false
            return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        }
        @Suppress("DEPRECATION")
        return cm.activeNetworkInfo?.isConnected == true
    }

    private fun reconcileWorkers() {
        val config = BriskBgCredentialsStore.loadConfig(this)
        if (config == null || !config.enabled || config.accounts.isEmpty()) {
            stopAllWorkers()
            return
        }
        val desiredIds = config.accounts.map { it.userId }.toSet()
        for (existingId in workerThreads.keys.toList()) {
            if (!desiredIds.contains(existingId)) {
                stopWorker(existingId)
            }
        }
        for (acc in config.accounts) {
            if (workerThreads[acc.userId]?.isAlive == true) continue
            val t = Thread(
                { runAccountLoop(acc.userId) },
                "BriskBgSync-${acc.userId.hashCode()}",
            ).apply {
                isDaemon = true
                start()
            }
            workerThreads[acc.userId] = t
        }
    }

    private fun stopWorker(userId: String) {
        activeConnections.remove(userId)?.let {
            try {
                it.disconnect()
            } catch (_: Exception) {
            }
        }
        workerThreads.remove(userId)?.interrupt()
    }

    private fun stopAllWorkers() {
        abortActiveConnections()
        for (t in workerThreads.values) {
            t.interrupt()
        }
        workerThreads.clear()
        wakeAll()
    }

    private fun abortActiveConnections() {
        for (conn in activeConnections.values) {
            try {
                conn.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    private fun wakeAll() {
        synchronized(wakeSignal) {
            wakeSignal.notifyAll()
        }
    }

    private fun waitWithTimeout(ms: Long) {
        synchronized(wakeSignal) {
            try {
                wakeSignal.wait(ms)
            } catch (_: InterruptedException) {
                // Re-check running state on loop top.
            }
        }
    }

    private fun runAccountLoop(userId: String) {
        var backoffAttempt = 0
        val roomNames = HashMap<String, String>()
        val memberNames = HashMap<String, String>()

        while (running.get() && !Thread.currentThread().isInterrupted) {
            // While Flutter UI is alive, Rust SDK owns /sync (including E2EE decryption).
            // Keeping this FGS running prevents OOM kill without double-polling.
            if (isFlutterUiActive.get()) {
                backoffAttempt = 0
                waitWithTimeout(15_000L)
                continue
            }

            if (!isNetworkAvailable.get()) {
                waitWithTimeout(30_000L)
                continue
            }

            val config = BriskBgCredentialsStore.loadConfig(this)
            val account = config?.accounts?.firstOrNull { it.userId == userId }
            if (config == null || !config.enabled || account == null) {
                break
            }
            if (!config.notificationsEnabled || account.muteAll) {
                waitWithTimeout(30_000L)
                continue
            }

            var conn: HttpURLConnection? = null
            try {
                val base = account.homeserverUrl.trimEnd('/')
                val since = BriskBgCredentialsStore.getSinceToken(this, userId)
                val filterEnc = URLEncoder.encode(MINIMAL_SYNC_FILTER, "UTF-8")
                val urlStr = buildString {
                    append(base)
                    append("/_matrix/client/v3/sync?filter=")
                    append(filterEnc)
                    append("&timeout=")
                    append(if (since == null) 0 else SYNC_TIMEOUT_MS)
                    if (!since.isNullOrEmpty()) {
                        append("&since=")
                        append(URLEncoder.encode(since, "UTF-8"))
                    }
                }

                val url = URL(urlStr)
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 15_000
                    readTimeout = SYNC_TIMEOUT_MS + 15_000
                    useCaches = false
                    setRequestProperty("Authorization", "Bearer ${account.accessToken}")
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("Accept-Encoding", "gzip")
                }
                activeConnections[userId] = conn
                bytesSent.addAndGet(urlStr.length.toLong() + 180L)

                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                val rawBytes = if (stream != null) readAllBytes(stream, conn.contentEncoding) else ByteArray(0)
                bytesReceived.addAndGet(rawBytes.size.toLong())
                syncCycles.incrementAndGet()

                if (code == 401 || code == 403) {
                    // Revoked or expired session; stop polling this account until re-authenticated.
                    break
                }
                if (code !in 200..299) {
                    backoffAttempt++
                    waitWithTimeout(backoffMs(backoffAttempt))
                    continue
                }

                backoffAttempt = 0
                val root = JSONObject(String(rawBytes, Charsets.UTF_8))
                val nextBatch = root.optString("next_batch", "")
                val wasInitialSync = since == null
                if (nextBatch.isNotEmpty()) {
                    BriskBgCredentialsStore.saveSinceToken(this, userId, nextBatch)
                }

                // Never flood notifications on initial sync token acquisition; only process deltas
                // and only while the Flutter UI is closed.
                if (!wasInitialSync && !isFlutterUiActive.get()) {
                    processSyncResponse(root, config, account, roomNames, memberNames)
                }
            } catch (_: Exception) {
                if (!running.get() || Thread.currentThread().isInterrupted) break
                if (isNetworkAvailable.get() && !isFlutterUiActive.get()) {
                    backoffAttempt++
                    waitWithTimeout(backoffMs(backoffAttempt))
                }
            } finally {
                activeConnections.remove(userId)
                try {
                    conn?.disconnect()
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun readAllBytes(stream: java.io.InputStream, encoding: String?): ByteArray {
        val wrapped = if (encoding.equals("gzip", ignoreCase = true)) {
            java.util.zip.GZIPInputStream(BufferedInputStream(stream))
        } else {
            BufferedInputStream(stream)
        }
        wrapped.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(4096)
            var read: Int
            while (input.read(buf).also { read = it } != -1) {
                out.write(buf, 0, read)
            }
            return out.toByteArray()
        }
    }

    private fun processSyncResponse(
        root: JSONObject,
        config: BriskBgCredentialsStore.SyncConfig,
        account: BriskBgCredentialsStore.AccountConfig,
        roomNames: HashMap<String, String>,
        memberNames: HashMap<String, String>,
    ) {
        val rooms = root.optJSONObject("rooms") ?: return
        val join = rooms.optJSONObject("join") ?: return
        val roomIds = join.keys()
        while (roomIds.hasNext()) {
            val roomId = roomIds.next()
            if (account.mutedRoomIds.contains(roomId)) continue
            val roomObj = join.optJSONObject(roomId) ?: continue

            val stateEvents = roomObj.optJSONObject("state")?.optJSONArray("events")
            if (stateEvents != null) {
                for (i in 0 until stateEvents.length()) {
                    val ev = stateEvents.optJSONObject(i) ?: continue
                    val type = ev.optString("type", "")
                    val content = ev.optJSONObject("content") ?: continue
                    if (type == "m.room.name") {
                        val name = content.optString("name", "").trim()
                        if (name.isNotEmpty()) roomNames[roomId] = name
                    } else if (type == "m.room.member") {
                        val stateKey = ev.optString("state_key", "")
                        val dn = content.optString("displayname", "").trim()
                        if (stateKey.isNotEmpty() && dn.isNotEmpty()) {
                            memberNames[stateKey] = dn
                        }
                    }
                }
            }

            val timeline = roomObj.optJSONObject("timeline")?.optJSONArray("events") ?: continue
            for (i in 0 until timeline.length()) {
                val ev = timeline.optJSONObject(i) ?: continue
                val type = ev.optString("type", "")
                val sender = ev.optString("sender", "")
                val eventId = ev.optString("event_id", "")
                if (sender.isEmpty() || sender == account.userId) continue
                if (type != "m.room.message" && type != "m.room.encrypted" && type != "m.call.invite") {
                    continue
                }

                val content = ev.optJSONObject("content")
                if (type == "m.room.message") {
                    val rel = content?.optJSONObject("m.relates_to")
                    if (rel?.optString("rel_type") == "m.replace") continue
                    if (content?.optString("msgtype") == "m.notice") {
                        val noticeBody = content.optString("body", "")
                        if (CALL_ENDED_REGEX.containsMatchIn(noticeBody)) continue
                    }
                }

                val dedupeKey = if (eventId.isNotEmpty()) "${account.userId}:$eventId" else ""
                if (dedupeKey.isNotEmpty() && !BriskNotifDedupe.markIfNew(this, dedupeKey)) {
                    continue
                }

                val senderDisplay = memberNames[sender]
                    ?: sender.removePrefix("@").substringBefore(':')
                val roomTitle = roomNames[roomId] ?: senderDisplay
                val isCall = type == "m.call.invite"
                val preview = when {
                    isCall -> "Incoming call"
                    type == "m.room.encrypted" -> "Encrypted message"
                    else -> extractPreview(content)
                }

                postBackgroundNotification(
                    notifKey = dedupeKey.ifEmpty { "bg-${account.userId}-$roomId-${System.currentTimeMillis()}" },
                    title = roomTitle,
                    senderName = senderDisplay,
                    body = preview,
                    accountLabel = account.displayName.ifBlank { account.userId },
                    roomId = roomId,
                    accountUserId = account.userId,
                    isCall = isCall,
                    maskContent = config.hideOnLockScreen || config.isAppLocked,
                )
            }
        }
    }

    private fun extractPreview(content: JSONObject?): String {
        if (content == null) return "New message"
        return when (content.optString("msgtype", "")) {
            "m.image" -> "Photo"
            "m.video" -> "Video"
            "m.file" -> "File"
            "m.audio" -> "Audio"
            else -> content.optString("body", "").trim().ifEmpty { "New message" }
        }
    }

    private fun postBackgroundNotification(
        notifKey: String,
        title: String,
        senderName: String,
        body: String,
        accountLabel: String,
        roomId: String,
        accountUserId: String,
        isCall: Boolean,
        maskContent: Boolean,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }

        val tapIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            putExtra(MainActivity.EXTRA_FROM_NOTIFICATION, true)
            putExtra(MainActivity.EXTRA_ROOM_ID, roomId)
            putExtra(MainActivity.EXTRA_ACCOUNT_USER_ID, accountUserId)
        }
        val rawId = notifKey.hashCode()
        val notificationId = if (rawId == NOTIFICATION_ID || rawId == BriskCallService.NOTIFICATION_ID) {
            rawId + 17
        } else {
            rawId
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            notificationId,
            tapIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val channelId = if (isCall) BriskCallService.CHANNEL_ID else MainActivity.MESSAGE_CHANNEL_ID
        val publicNotification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Brisk")
            .setContentText(if (isCall) "Incoming call" else "New message")
            .setCategory(if (isCall) NotificationCompat.CATEGORY_CALL else NotificationCompat.CATEGORY_MESSAGE)
            .build()

        val displayTitle = if (maskContent) "Brisk" else title
        val displayBody = if (maskContent) {
            if (isCall) "Incoming call" else "New message"
        } else if (title != senderName) {
            "$senderName: $body"
        } else {
            body
        }

        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(displayTitle)
            .setContentText(displayBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(displayBody))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(!isCall)
            .setContentIntent(pendingIntent)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicNotification)
            .setCategory(if (isCall) NotificationCompat.CATEGORY_CALL else NotificationCompat.CATEGORY_MESSAGE)

        if (!maskContent && accountLabel.isNotBlank()) {
            builder.setSubText(accountLabel)
        }
        if (isCall) {
            builder.setFullScreenIntent(pendingIntent, true)
                .setOngoing(true)
                .setTimeoutAfter(60_000L)
        }

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(notificationId, builder.build())
        notificationsPosted.incrementAndGet()
    }

    private fun backoffMs(attempt: Int): Long = when {
        attempt <= 1 -> 5_000L
        attempt == 2 -> 15_000L
        attempt == 3 -> 30_000L
        else -> 60_000L
    }

    companion object {
        const val NOTIFICATION_ID = 41002
        const val SYNC_CHANNEL_ID = "brisk_bg_sync"

        private const val ACTION_START = "io.github.mirhajian.brisk.bg.START"
        private const val ACTION_REFRESH = "io.github.mirhajian.brisk.bg.REFRESH"
        private const val ACTION_STOP = "io.github.mirhajian.brisk.bg.STOP"
        private const val SYNC_TIMEOUT_MS = 30_000

        private const val MINIMAL_SYNC_FILTER =
            """{"presence":{"not_types":["*"]},"account_data":{"not_types":["*"]},"room":{"ephemeral":{"not_types":["*"]},"account_data":{"not_types":["*"]},"state":{"lazy_load_members":true,"types":["m.room.name","m.room.member"]},"timeline":{"limit":5,"types":["m.room.message","m.room.encrypted","m.call.invite"]}}}"""

        private val CALL_ENDED_REGEX = Regex(
            """(?i)\b(?:call\s+(?:ended|finished|declined|rejected|cancelled|canceled|disconnected|missed)|missed\s+(?:a|an)?\s*(?:audio|voice|video)?\s*call)\b""",
        )

        private val isFlutterUiActive = AtomicBoolean(false)
        private val isRunning = AtomicBoolean(false)
        private val syncCycles = AtomicLong(0L)
        private val bytesReceived = AtomicLong(0L)
        private val bytesSent = AtomicLong(0L)
        private val notificationsPosted = AtomicLong(0L)
        private val networkTransitions = AtomicLong(0L)
        private val startedAtMs = AtomicLong(0L)

        fun setFlutterUiActive(context: Context, active: Boolean) {
            val prev = isFlutterUiActive.getAndSet(active)
            if (prev != active && isRunning.get()) {
                val intent = Intent(context.applicationContext, BriskSyncService::class.java).apply {
                    action = ACTION_REFRESH
                }
                try {
                    context.applicationContext.startService(intent)
                } catch (_: Exception) {
                    // Service may be stopped or restricted; ignore safely.
                }
            }
        }

        fun start(context: Context) {
            val appCtx = context.applicationContext
            ensureChannels(appCtx)
            val intent = Intent(appCtx, BriskSyncService::class.java).apply {
                action = ACTION_START
            }
            try {
                ContextCompat.startForegroundService(appCtx, intent)
            } catch (_: Exception) {
                // Gracefully swallow ForegroundServiceStartNotAllowedException on restricted OEMs.
            }
        }

        fun refresh(context: Context) {
            val appCtx = context.applicationContext
            if (!BriskBgCredentialsStore.isEnabled(appCtx)) {
                stop(appCtx)
                return
            }
            if (!isRunning.get()) {
                start(appCtx)
                return
            }
            val intent = Intent(appCtx, BriskSyncService::class.java).apply {
                action = ACTION_REFRESH
            }
            try {
                appCtx.startService(intent)
            } catch (_: Exception) {
            }
        }

        fun stop(context: Context) {
            val appCtx = context.applicationContext
            val intent = Intent(appCtx, BriskSyncService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                appCtx.startService(intent)
            } catch (_: Exception) {
                try {
                    appCtx.stopService(Intent(appCtx, BriskSyncService::class.java))
                } catch (_: Exception) {
                }
            }
        }

        fun getStats(): Map<String, Any> {
            val start = startedAtMs.get()
            val uptimeSec = if (isRunning.get() && start > 0L) {
                ((System.currentTimeMillis() - start) / 1000L).coerceAtLeast(0L)
            } else {
                0L
            }
            return mapOf(
                "active" to isRunning.get(),
                "syncCycles" to syncCycles.get(),
                "bytesReceived" to bytesReceived.get(),
                "bytesSent" to bytesSent.get(),
                "notificationsPosted" to notificationsPosted.get(),
                "networkTransitions" to networkTransitions.get(),
                "uptimeSeconds" to uptimeSec,
            )
        }

        fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val existing = manager.getNotificationChannel(SYNC_CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    SYNC_CHANNEL_ID,
                    "Background connection",
                    NotificationManager.IMPORTANCE_MIN,
                ).apply {
                    description = "Keeps Brisk connected for notifications when the app is closed"
                    setShowBadge(false)
                    enableVibration(false)
                    enableLights(false)
                    setSound(null, null)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }
}
