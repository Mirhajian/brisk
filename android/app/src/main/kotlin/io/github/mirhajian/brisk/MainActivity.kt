package io.github.mirhajian.brisk

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import kotlin.math.min
import kotlin.math.sqrt

class MainActivity : FlutterFragmentActivity() {

    private var nativeChannel: MethodChannel? = null
    private var miniPanelChannel: MethodChannel? = null

    private var isActivityResumed = false
    private var callPlayer: MediaPlayer? = null
    private val oneShotPlayers = mutableSetOf<MediaPlayer>()
    private var proximityWakeLock: PowerManager.WakeLock? = null
    private val activeCallNotificationIds = mutableSetOf<Int>()

    private var pendingNotificationPayload: Map<String, Any?>? = null
    private var pendingNotifPermissionResult: MethodChannel.Result? = null
    private var pendingMediaProjectionResult: MethodChannel.Result? = null
    private var requestedNotifPermissionAutomatically = false

    private var shakeToOpenEnabled = false
    private var sensorManager: SensorManager? = null
    private var lastShakeTimestampMs = 0L
    private val shakeListener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent?) {
            if (!shakeToOpenEnabled || !isActivityResumed || event == null) return
            val x = event.values[0] / SensorManager.GRAVITY_EARTH
            val y = event.values[1] / SensorManager.GRAVITY_EARTH
            val z = event.values[2] / SensorManager.GRAVITY_EARTH
            val gForce = sqrt((x * x + y * y + z * z).toDouble())
            if (gForce >= 2.65) {
                val now = System.currentTimeMillis()
                if (now - lastShakeTimestampMs >= 1800L) {
                    lastShakeTimestampMs = now
                    nativeChannel?.invokeMethod("onDeviceShake", null)
                }
            }
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        BriskSyncService.setFlutterUiActive(this, true)
        // Crossfade between orientations instead of stretching the previous frame buffer.
        window.attributes = window.attributes.apply {
            rotationAnimation = WindowManager.LayoutParams.ROTATION_ANIMATION_CROSSFADE
        }
        configureEdgeToEdge()
        ensureNotificationChannels()
        captureNotificationIntent(intent, deliverImmediately = false)
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        window.decorView.requestApplyInsets()
        window.decorView.requestLayout()
        if (!isInPictureInPictureMode) {
            configureEdgeToEdge()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureNotificationIntent(intent, deliverImmediately = true)
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        updateShakeRegistration()
        nativeChannel?.invokeMethod("windowFocusChanged", mapOf("focused" to true))
    }

    override fun onPause() {
        isActivityResumed = false
        unregisterShakeListener()
        nativeChannel?.invokeMethod("windowFocusChanged", mapOf("focused" to false))
        super.onPause()
    }

    override fun onDestroy() {
        unregisterShakeListener()
        BriskSyncService.setFlutterUiActive(this, false)
        pendingMediaProjectionResult = null
        pendingNotifPermissionResult = null
        setKeepScreenAwake(false)
        releaseProximityWakeLock()
        stopCallAudio()
        val players = oneShotPlayers.toList()
        oneShotPlayers.clear()
        for (player in players) {
            releasePlayerSafely(player)
        }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        val native = MethodChannel(messenger, NATIVE_CHANNEL)
        nativeChannel = native
        native.setMethodCallHandler { call, result ->
            handleNativeMethodCall(call, result)
        }

        val mini = MethodChannel(messenger, MINI_PANEL_CHANNEL)
        miniPanelChannel = mini
        mini.setMethodCallHandler { call, result ->
            handleMiniPanelCall(call, result)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotifPermissionResult?.success(granted)
            pendingNotifPermissionResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_MEDIA_PROJECTION) {
            val granted = resultCode == Activity.RESULT_OK && data != null
            pendingMediaProjectionResult?.success(granted)
            pendingMediaProjectionResult = null
        }
    }

    @Suppress("DEPRECATION")
    private fun configureEdgeToEdge() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
        }
        val isNight = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        WindowInsetsControllerCompat(window, window.decorView).apply {
            isAppearanceLightStatusBars = !isNight
            isAppearanceLightNavigationBars = !isNight
        }
    }

    private fun handleNativeMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isWindowFocused" -> {
                result.success(isActivityResumed)
                flushPendingNotification()
            }

            "reportFullyDrawn" -> {
                reportFullyDrawn()
                result.success(true)
            }

            "playSound" -> {
                val assetName = call.argument<String>("assetName") ?: ""
                val loop = call.argument<Boolean>("loop") ?: false
                result.success(playSound(assetName, loop))
            }

            "stopCallAudio", "stopSound" -> {
                stopCallAudio()
                result.success(true)
            }

            "showNotification" -> {
                showNotification(call)
                result.success(true)
            }

            "cancelNotification", "cancelCallNotifications" -> {
                cancelNotification(call.argument<String>("id"))
                result.success(true)
            }

            "setKeepScreenAwake" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                setKeepScreenAwake(enabled)
                result.success(true)
            }

            "setProximityScreenOff" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                result.success(setProximityScreenOff(enabled))
            }

            "requestNotificationPermission" -> {
                requestNotificationPermission(result)
            }

            "canUseBiometric", "canEvaluateBiometrics" -> {
                result.success(canUseBiometric())
            }

            "authenticateBiometric", "authenticateBiometrics" -> {
                val reason = call.argument<String>("reason") ?: "Unlock Brisk"
                authenticateBiometric(reason, result)
            }

            "saveBytesToDownloads" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val filename = call.argument<String>("filename") ?: "brisk_download"
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                saveBytesToDownloads(bytes, filename, mimeType, result)
            }

            "installUpdateApk" -> {
                val path = call.argument<String>("path")
                installUpdateApk(path, result)
            }

            "configureBackgroundSync" -> {
                configureBackgroundSync(call, result)
            }

            "stopBackgroundSync" -> {
                BriskBgCredentialsStore.clear(this)
                BriskSyncService.stop(this)
                result.success(true)
            }

            "getBackgroundSyncStats" -> {
                result.success(BriskSyncService.getStats())
            }

            "recordNotifiedEvent" -> {
                val key = call.argument<String>("key") ?: ""
                if (key.isNotBlank()) {
                    BriskNotifDedupe.record(this, key)
                }
                result.success(true)
            }

            "setShakeToOpenEnabled" -> {
                shakeToOpenEnabled = call.argument<Boolean>("enabled") ?: false
                updateShakeRegistration()
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    private fun handleMiniPanelCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "showMini" -> {
                val title = call.argument<String>("title") ?: BriskCallService.DEFAULT_TITLE
                val subtitle = call.argument<String>("subtitle") ?: BriskCallService.DEFAULT_SUBTITLE
                val cameraOn = call.argument<Boolean>("cameraOn") ?: false
                val micMuted = call.argument<Boolean>("micMuted") ?: false
                val screenShare = call.argument<Boolean>("screenShare") ?: false
                BriskCallService.start(this, title, subtitle, cameraOn, micMuted, screenShare)
                enterCallPipIfSupported()
                result.success(true)
            }

            "updateMini" -> {
                val title = call.argument<String>("title") ?: BriskCallService.DEFAULT_TITLE
                val subtitle = call.argument<String>("subtitle") ?: BriskCallService.DEFAULT_SUBTITLE
                val cameraOn = call.argument<Boolean>("cameraOn") ?: false
                val micMuted = call.argument<Boolean>("micMuted") ?: false
                val screenShare = call.argument<Boolean>("screenShare")
                BriskCallService.update(this, title, subtitle, cameraOn, micMuted, screenShare)
                result.success(true)
            }

            "hideMini" -> {
                BriskCallService.stop(this)
                result.success(true)
            }

            "startScreenShareService" -> {
                val title = call.argument<String>("title")
                val subtitle = call.argument<String>("subtitle")
                val cameraOn = call.argument<Boolean>("cameraOn")
                val micMuted = call.argument<Boolean>("micMuted")
                BriskCallService.startScreenShare(
                    context = this,
                    title = title,
                    subtitle = subtitle,
                    cameraOn = cameraOn,
                    micMuted = micMuted,
                ) { ok ->
                    result.success(ok)
                }
            }

            "stopScreenShareService" -> {
                val title = call.argument<String>("title")
                val subtitle = call.argument<String>("subtitle")
                val cameraOn = call.argument<Boolean>("cameraOn")
                val micMuted = call.argument<Boolean>("micMuted")
                BriskCallService.stopScreenShare(
                    context = this,
                    title = title,
                    subtitle = subtitle,
                    cameraOn = cameraOn,
                    micMuted = micMuted,
                )
                result.success(true)
            }

            "requestMediaProjectionPermission" -> {
                requestMediaProjectionPermission(result)
            }

            "setAlwaysOnTop",
            "attachMiniVideo",
            "detachMiniVideo",
            "updateMiniFrame",
            "clearMiniFrame",
            "updateMiniLocalFrame",
            "clearMiniLocalFrame",
            -> result.success(true)

            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun requestMediaProjectionPermission(result: MethodChannel.Result) {
        if (pendingMediaProjectionResult != null) {
            result.success(false)
            return
        }
        val projectionManager =
            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
        if (projectionManager == null) {
            result.success(false)
            return
        }
        val captureIntent = projectionManager.createScreenCaptureIntent()
        pendingMediaProjectionResult = result
        try {
            startActivityForResult(captureIntent, REQ_MEDIA_PROJECTION)
        } catch (_: ActivityNotFoundException) {
            pendingMediaProjectionResult = null
            result.success(false)
        } catch (_: SecurityException) {
            pendingMediaProjectionResult = null
            result.success(false)
        }
    }

    private fun enterCallPipIfSupported() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (isInPictureInPictureMode) return
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        try {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        } catch (_: IllegalStateException) {
            // Activity may not currently be in a state that permits entering PiP.
        } catch (_: SecurityException) {
            // PiP may be disabled by user settings.
        }
    }

    // region Audio Playback

    private fun playSound(rawAssetName: String, loop: Boolean): Boolean {
        val sanitized = rawAssetName.trim().removeSuffix(".wav")
        if (sanitized.isEmpty() || sanitized.contains('/') || sanitized.contains("..")) {
            return false
        }
        val assetKey = FlutterInjector.instance().flutterLoader()
            .getLookupKeyForAsset("assets/sounds/$sanitized.wav")

        return try {
            val afd = assets.openFd(assetKey)
            val usage = if (loop) {
                AudioAttributes.USAGE_NOTIFICATION_RINGTONE
            } else {
                AudioAttributes.USAGE_NOTIFICATION
            }
            val player = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(usage)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                afd.use { descriptor ->
                    setDataSource(descriptor.fileDescriptor, descriptor.startOffset, descriptor.length)
                }
                isLooping = loop
                prepare()
            }

            if (loop) {
                stopCallAudio()
                callPlayer = player
                player.setOnErrorListener { mp, _, _ ->
                    if (callPlayer === mp) callPlayer = null
                    releasePlayerSafely(mp)
                    true
                }
                player.start()
            } else {
                oneShotPlayers.add(player)
                player.setOnCompletionListener { mp ->
                    oneShotPlayers.remove(mp)
                    releasePlayerSafely(mp)
                }
                player.setOnErrorListener { mp, _, _ ->
                    oneShotPlayers.remove(mp)
                    releasePlayerSafely(mp)
                    true
                }
                player.start()
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun stopCallAudio() {
        val player = callPlayer ?: return
        callPlayer = null
        releasePlayerSafely(player)
    }

    private fun releasePlayerSafely(player: MediaPlayer) {
        try {
            if (player.isPlaying) {
                player.stop()
            }
        } catch (_: IllegalStateException) {
            // Ignore invalid state during teardown.
        }
        try {
            player.reset()
        } catch (_: IllegalStateException) {
            // Ignore.
        }
        try {
            player.release()
        } catch (_: Exception) {
            // Ignore.
        }
    }

    // endregion

    // region Notifications

    private fun ensureNotificationChannels() {
        BriskCallService.ensureCallChannel(this)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(MESSAGE_CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                MESSAGE_CHANNEL_ID,
                "Messages",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "New Brisk message notifications"
                setSound(null, null)
                enableVibration(true)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || hasNotificationPermission()) {
            result.success(true)
            return
        }
        if (pendingNotifPermissionResult != null) {
            result.success(false)
            return
        }
        pendingNotifPermissionResult = result
        requestedNotifPermissionAutomatically = true
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQ_POST_NOTIFICATIONS,
        )
    }

    private fun showNotification(call: MethodCall) {
        ensureNotificationChannels()
        if (!hasNotificationPermission()) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !requestedNotifPermissionAutomatically) {
                requestedNotifPermissionAutomatically = true
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQ_POST_NOTIFICATIONS,
                )
            }
            return
        }

        val id = call.argument<String>("id")?.takeIf { it.isNotBlank() } ?: UUID.randomUUID().toString()
        val dedupeKey = call.argument<String>("dedupeKey")?.takeIf { it.isNotBlank() }
        val isCall = call.argument<Boolean>("isCall") ?: false
        if (!isCall) {
            val effectiveKey = dedupeKey ?: id
            if (!BriskNotifDedupe.markIfNew(this, effectiveKey)) {
                return
            }
        }
        val title = call.argument<String>("title")?.takeIf { it.isNotBlank() } ?: "Brisk"
        val subtitle = call.argument<String>("subtitle") ?: ""
        val body = call.argument<String>("body") ?: ""
        val avatarBytes = call.argument<ByteArray>("avatarBytes")
        val isLocked = call.argument<Boolean>("isLocked") ?: false
        val hideOnLockScreen = call.argument<Boolean>("hideOnLockScreen") ?: false
        val isGroup = call.argument<Boolean>("isGroup") ?: false
        val senderName = call.argument<String>("senderName")
        val roomId = call.argument<String>("roomId")
        val accountUserId = call.argument<String>("accountUserId")

        val tapIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            putExtra(EXTRA_FROM_NOTIFICATION, true)
            if (!roomId.isNullOrEmpty()) putExtra(EXTRA_ROOM_ID, roomId)
            if (!accountUserId.isNullOrEmpty()) putExtra(EXTRA_ACCOUNT_USER_ID, accountUserId)
        }

        val rawId = id.hashCode()
        val notificationId = if (rawId == BriskCallService.NOTIFICATION_ID) rawId + 1 else rawId

        val pendingIntent = PendingIntent.getActivity(
            this,
            notificationId,
            tapIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val largeIcon = buildLargeIcon(avatarBytes, isLocked)
        val channelId = if (isCall) BriskCallService.CHANNEL_ID else MESSAGE_CHANNEL_ID
        val contentText = if (!isLocked && isGroup && !senderName.isNullOrBlank() && body.isNotBlank()) {
            "$senderName: $body"
        } else {
            body
        }

        val publicFallback = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Brisk")
            .setContentText(if (isCall) "Incoming call" else "New message")
            .setCategory(if (isCall) NotificationCompat.CATEGORY_CALL else NotificationCompat.CATEGORY_MESSAGE)
            .build()

        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setLargeIcon(largeIcon)
            .setContentTitle(title)
            .setContentText(contentText)
            .setStyle(NotificationCompat.BigTextStyle().bigText(contentText))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(!isCall)
            .setContentIntent(pendingIntent)
            .setVisibility(
                if (isLocked || hideOnLockScreen) NotificationCompat.VISIBILITY_PRIVATE
                else if (isCall) NotificationCompat.VISIBILITY_PUBLIC
                else NotificationCompat.VISIBILITY_PRIVATE,
            )
            .setPublicVersion(publicFallback)

        if (subtitle.isNotBlank()) {
            builder.setSubText(subtitle)
        }

        if (isCall) {
            activeCallNotificationIds.add(notificationId)
            builder.setCategory(NotificationCompat.CATEGORY_CALL)
                .setFullScreenIntent(pendingIntent, true)
                .setOngoing(true)
                .setTimeoutAfter(60_000L)
                .addAction(0, "Answer", pendingIntent)
        } else {
            builder.setCategory(NotificationCompat.CATEGORY_MESSAGE)
        }

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(notificationId, builder.build())
    }

    private fun cancelNotification(rawId: String?) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!rawId.isNullOrBlank()) {
            val hashed = rawId.hashCode()
            val notificationId = if (hashed == BriskCallService.NOTIFICATION_ID) hashed + 1 else hashed
            manager.cancel(notificationId)
            activeCallNotificationIds.remove(notificationId)
            return
        }

        val tracked = activeCallNotificationIds.toList()
        activeCallNotificationIds.clear()
        for (nid in tracked) {
            manager.cancel(nid)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                for (active in manager.activeNotifications) {
                    if (active.id == BriskCallService.NOTIFICATION_ID) continue
                    val isCallCategory = active.notification.category == Notification.CATEGORY_CALL
                    val isCallChannel = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        active.notification.channelId == BriskCallService.CHANNEL_ID
                    if (isCallCategory || isCallChannel) {
                        manager.cancel(active.tag, active.id)
                    }
                }
            } catch (_: Exception) {
                // Ignore if system denies active notification query.
            }
        }
    }

    // region Call Power Management (Wakelock & Proximity)

    private fun setKeepScreenAwake(enabled: Boolean) {
        runOnUiThread {
            if (enabled) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }

    private fun setProximityScreenOff(enabled: Boolean): Boolean {
        if (!enabled) {
            releaseProximityWakeLock()
            return true
        }
        val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        if (!powerManager.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) {
            return false
        }
        return try {
            val wakeLock = proximityWakeLock ?: powerManager.newWakeLock(
                PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK,
                "$packageName:BriskProximity",
            ).apply {
                setReferenceCounted(false)
                proximityWakeLock = this
            }
            if (!wakeLock.isHeld) {
                // Guarded with a generous safety timeout so the lock cannot leak permanently.
                wakeLock.acquire(2L * 60L * 60L * 1000L)
            }
            true
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun releaseProximityWakeLock() {
        val wakeLock = proximityWakeLock ?: return
        try {
            if (wakeLock.isHeld) {
                wakeLock.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
            }
        } catch (_: Exception) {
            // Ignore release errors during teardown.
        }
    }

    // endregion

    private fun buildLargeIcon(avatarBytes: ByteArray?, isLocked: Boolean): Bitmap? {
        if (!isLocked && avatarBytes != null && avatarBytes.isNotEmpty()) {
            val decoded = BitmapFactory.decodeByteArray(avatarBytes, 0, avatarBytes.size)
            if (decoded != null) {
                return cropToCircle(decoded, 192)
            }
        }
        return BitmapFactory.decodeResource(resources, R.mipmap.ic_launcher)
    }

    private fun cropToCircle(source: Bitmap, targetSizePx: Int): Bitmap {
        val output = Bitmap.createBitmap(targetSizePx, targetSizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val shader = BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)

        val srcSize = min(source.width, source.height).toFloat()
        val scale = targetSizePx / srcSize
        val dx = (targetSizePx - source.width * scale) * 0.5f
        val dy = (targetSizePx - source.height * scale) * 0.5f
        val matrix = Matrix().apply {
            setScale(scale, scale)
            postTranslate(dx, dy)
        }
        shader.setLocalMatrix(matrix)

        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.shader = shader
        }
        val radius = targetSizePx * 0.5f
        canvas.drawCircle(radius, radius, radius, paint)
        return output
    }

    private fun captureNotificationIntent(intent: Intent?, deliverImmediately: Boolean) {
        if (intent == null || !intent.getBooleanExtra(EXTRA_FROM_NOTIFICATION, false)) return
        val payload = mapOf<String, Any?>(
            "roomId" to intent.getStringExtra(EXTRA_ROOM_ID),
            "accountUserId" to intent.getStringExtra(EXTRA_ACCOUNT_USER_ID),
        )
        // Consume flag so configuration changes do not replay the same notification tap.
        intent.removeExtra(EXTRA_FROM_NOTIFICATION)
        if (deliverImmediately && nativeChannel != null) {
            nativeChannel?.invokeMethod("openNotification", payload)
        } else {
            pendingNotificationPayload = payload
        }
    }

    private fun flushPendingNotification() {
        val payload = pendingNotificationPayload ?: return
        pendingNotificationPayload = null
        nativeChannel?.invokeMethod("openNotification", payload)
    }

    // endregion

    // region Biometrics

    private fun allowedAuthenticators(): Int =
        BiometricManager.Authenticators.BIOMETRIC_STRONG or
            BiometricManager.Authenticators.BIOMETRIC_WEAK or
            BiometricManager.Authenticators.DEVICE_CREDENTIAL

    private fun canUseBiometric(): Boolean {
        val manager = BiometricManager.from(this)
        return manager.canAuthenticate(allowedAuthenticators()) == BiometricManager.BIOMETRIC_SUCCESS
    }

    private fun authenticateBiometric(reason: String, result: MethodChannel.Result) {
        if (!lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED) || !isActivityResumed) {
            result.success(false)
            return
        }
        if (!canUseBiometric()) {
            result.success(false)
            return
        }

        var replied = false
        val replyOnce: (Boolean) -> Unit = { ok ->
            if (!replied) {
                replied = true
                result.success(ok)
            }
        }

        val executor = ContextCompat.getMainExecutor(this)
        val prompt = BiometricPrompt(
            this,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                    replyOnce(true)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    replyOnce(false)
                }

                override fun onAuthenticationFailed() {
                    // Keep prompt active so the user can retry.
                }
            },
        )

        val promptInfo = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Unlock Brisk")
            .setSubtitle(reason)
            .setAllowedAuthenticators(allowedAuthenticators())
            .build()

        try {
            prompt.authenticate(promptInfo)
        } catch (_: Exception) {
            replyOnce(false)
        }
    }

    // endregion

    // region Downloads

    private fun saveBytesToDownloads(
        bytes: ByteArray?,
        rawFilename: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        if (bytes == null) {
            result.error("INVALID_ARGS", "bytes must not be null", null)
            return
        }
        val safeName = rawFilename.substringAfterLast('/').substringAfterLast('\\')
            .trim()
            .ifEmpty { "brisk_download" }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                    put(MediaStore.Downloads.MIME_TYPE, mimeType)
                    put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
                val resolver = contentResolver
                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: run {
                        result.error("SAVE_FAILED", "Unable to create MediaStore download entry", null)
                        return
                    }
                try {
                    resolver.openOutputStream(uri)?.use { stream ->
                        stream.write(bytes)
                        stream.flush()
                    } ?: run {
                        resolver.delete(uri, null, null)
                        result.error("SAVE_FAILED", "Unable to open output stream for download", null)
                        return
                    }
                    val complete = ContentValues().apply {
                        put(MediaStore.Downloads.IS_PENDING, 0)
                    }
                    resolver.update(uri, complete, null, null)
                    result.success(uri.toString())
                } catch (e: Exception) {
                    resolver.delete(uri, null, null)
                    result.error("SAVE_FAILED", e.message, null)
                }
            } else {
                val dir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir
                if (!dir.exists()) dir.mkdirs()
                var target = File(dir, safeName)
                if (target.exists()) {
                    val base = safeName.substringBeforeLast('.', safeName)
                    val ext = safeName.substringAfterLast('.', "")
                    var index = 1
                    while (target.exists()) {
                        val candidate = if (ext.isNotEmpty()) "${base}_$index.$ext" else "${base}_$index"
                        target = File(dir, candidate)
                        index++
                    }
                }
                FileOutputStream(target).use { stream ->
                    stream.write(bytes)
                    stream.flush()
                }
                result.success(target.absolutePath)
            }
        } catch (e: Exception) {
            result.error("SAVE_FAILED", e.message, null)
        }
    }

    // endregion

    // region App Updates

    private fun installUpdateApk(rawPath: String?, result: MethodChannel.Result) {
        if (rawPath.isNullOrBlank()) {
            result.error("INVALID_ARGS", "APK path must not be null or empty", null)
            return
        }
        val apkFile = File(rawPath)
        if (!apkFile.exists() || !apkFile.isFile) {
            result.error("FILE_NOT_FOUND", "Update APK does not exist", null)
            return
        }
        if (!apkFile.name.endsWith(".apk", ignoreCase = true)) {
            result.error("INVALID_ARGS", "Update file must be an APK", null)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            try {
                val settingsIntent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(settingsIntent)
                result.success(false)
            } catch (e: Exception) {
                result.error("PERMISSION_REQUIRED", e.message ?: "Permission to install unknown apps is required", null)
            }
            return
        }

        try {
            val authority = "$packageName.fileprovider"
            val apkUri = FileProvider.getUriForFile(this, authority, apkFile)
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(apkUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(installIntent)
            result.success(true)
        } catch (e: IllegalArgumentException) {
            result.error("INSTALL_FAILED", e.message ?: "Unable to share update APK", null)
        } catch (e: ActivityNotFoundException) {
            result.error("INSTALL_FAILED", "No package installer available on this device", null)
        } catch (e: SecurityException) {
            result.error("INSTALL_FAILED", e.message ?: "Security error launching package installer", null)
        } catch (e: Exception) {
            result.error("INSTALL_FAILED", e.message ?: "Failed to launch package installer", null)
        }
    }

    // endregion

    // region Background Sync & Shake Detection

    private fun configureBackgroundSync(call: MethodCall, result: MethodChannel.Result) {
        try {
            val enabled = call.argument<Boolean>("enabled") ?: false
            val notificationsEnabled = call.argument<Boolean>("notificationsEnabled") ?: true
            val hideOnLockScreen = call.argument<Boolean>("hideOnLockScreen") ?: false
            val isAppLocked = call.argument<Boolean>("isAppLocked") ?: false
            val rawAccounts = call.argument<List<Map<String, Any?>>>("accounts") ?: emptyList()

            if (!enabled || rawAccounts.isEmpty()) {
                BriskBgCredentialsStore.clear(this)
                BriskSyncService.stop(this)
                result.success(true)
                return
            }

            val accounts = rawAccounts.mapNotNull { item ->
                val userId = (item["userId"] as? String)?.trim() ?: ""
                val homeserverUrl = (item["homeserverUrl"] as? String)?.trim() ?: ""
                val accessToken = (item["accessToken"] as? String)?.trim() ?: ""
                if (userId.isEmpty() || homeserverUrl.isEmpty() || accessToken.isEmpty()) {
                    null
                } else {
                    val displayName = (item["displayName"] as? String) ?: ""
                    val mutedRaw = item["mutedRoomIds"] as? List<*>
                    val mutedSet = mutedRaw?.mapNotNull { it as? String }?.toSet() ?: emptySet()
                    val muteAll = (item["muteAll"] as? Boolean) ?: false
                    BriskBgCredentialsStore.AccountConfig(
                        userId = userId,
                        homeserverUrl = homeserverUrl,
                        accessToken = accessToken,
                        displayName = displayName,
                        mutedRoomIds = mutedSet,
                        muteAll = muteAll,
                    )
                }
            }

            if (accounts.isEmpty()) {
                BriskBgCredentialsStore.clear(this)
                BriskSyncService.stop(this)
                result.success(true)
                return
            }

            BriskBgCredentialsStore.saveConfig(
                this,
                BriskBgCredentialsStore.SyncConfig(
                    enabled = true,
                    notificationsEnabled = notificationsEnabled,
                    hideOnLockScreen = hideOnLockScreen,
                    isAppLocked = isAppLocked,
                    accounts = accounts,
                ),
            )
            BriskSyncService.refresh(this)
            result.success(true)
        } catch (e: Exception) {
            result.error("BG_SYNC_CONFIG_FAILED", e.message, null)
        }
    }

    private fun updateShakeRegistration() {
        if (!shakeToOpenEnabled || !isActivityResumed) {
            unregisterShakeListener()
            return
        }
        val sm = sensorManager ?: (getSystemService(Context.SENSOR_SERVICE) as? SensorManager)?.also {
            sensorManager = it
        } ?: return
        val accel = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        sm.unregisterListener(shakeListener)
        sm.registerListener(shakeListener, accel, SensorManager.SENSOR_DELAY_UI)
    }

    private fun unregisterShakeListener() {
        sensorManager?.unregisterListener(shakeListener)
    }

    // endregion

    companion object {
        private const val NATIVE_CHANNEL = "io.github.mirhajian.brisk/native"
        private const val MINI_PANEL_CHANNEL = "io.github.mirhajian.brisk/mini_panel"
        internal const val MESSAGE_CHANNEL_ID = "brisk_messages"

        internal const val EXTRA_FROM_NOTIFICATION = "io.github.mirhajian.brisk.extra.FROM_NOTIFICATION"
        internal const val EXTRA_ROOM_ID = "io.github.mirhajian.brisk.extra.ROOM_ID"
        internal const val EXTRA_ACCOUNT_USER_ID = "io.github.mirhajian.brisk.extra.ACCOUNT_USER_ID"

        private const val REQ_POST_NOTIFICATIONS = 4202
        private const val REQ_MEDIA_PROJECTION = 4203
    }
}
