package music.serene.serene_music

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import androidx.core.content.FileProvider
import java.io.File
import android.provider.Settings
import android.speech.RecognizerIntent
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

class SereneActivity : AudioServiceActivity() {
    /** Opened over the lock screen by the alarm; taken back once the person leaves. */
    private var overLockScreen = false
    private var hadFocus = false
    private var pendingNotificationResult: MethodChannel.Result? = null
    private var alarmChannel: MethodChannel? = null
    private var deviceChannel: MethodChannel? = null
    private var pendingAudioResult: MethodChannel.Result? = null
    private var initialLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Opened again from the recent apps: a widget tap or shortcut must not run twice either
        // (its plugin reads the intent inside super.onCreate).
        if (savedInstanceState != null || (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            intent.removeExtra(WidgetKit.TAP)
        }
        super.onCreate(savedInstanceState)
        // Opened again from the recent apps, or rebuilt by Android: the old alarm or sign-in
        // link comes along once more and must not run a second time.
        val again = savedInstanceState != null || (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        if (again) return
        handleAlarmIntent(intent)
        initialLink = sereneLink(intent)
        // The music can keep Dart running while the screen is gone; it asked at its own start,
        // so tell it to ask again.
        if (alarmWaiting) alarmChannel?.invokeMethod("alarmFired", null)
        if (initialLink != null) deviceChannel?.invokeMethod("linkWaiting", null)
    }

    private fun sereneLink(intent: Intent?): String? {
        val data = intent?.data ?: return null
        return if (data.scheme == "serene") data.toString() else null
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleAlarmIntent(intent)
        // App already running: tell Dart now (it only checks at start-up otherwise).
        if (alarmWaiting) alarmChannel?.invokeMethod("alarmFired", null)
        // Sign-in link opened while the app is running.
        sereneLink(intent)?.let { deviceChannel?.invokeMethod("onLink", it) }
    }

    private fun handleAlarmIntent(intent: Intent?) {
        if (intent?.getBooleanExtra(AlarmReceiver.EXTRA_ALARM, false) == true) {
            // The notification and the direct open both carry the same alarm.
            val rangAt = intent.getLongExtra(AlarmReceiver.EXTRA_AT, 0L)
            if (rangAt != 0L && rangAt == handledAlarm) return
            handledAlarm = rangAt
            alarmWaiting = true
            overLockScreen = true
            hadFocus = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hadFocus = true
    }

    override fun onStart() {
        super.onStart()
        UpdateInstaller.visible = true
    }

    override fun onStop() {
        super.onStop()
        UpdateInstaller.visible = false
        // Only the alarm may show Serene over the lock screen. A stop before it was ever seen
        // belongs to the screen waking up.
        if (overLockScreen && hadFocus) {
            overLockScreen = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(false)
                setTurnScreenOn(false)
            }
        }
    }

    override fun onTrimMemory(level: Int) {
        // "The screen is hidden" is no shortage, but Flutter takes it for one and throws all
        // covers away. Serene frees them itself after two minutes away.
        @Suppress("DEPRECATION")
        if (level == ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) return
        super.onTrimMemory(level)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        alarmChannel = MethodChannel(messenger, "music.serene/alarm").also {
            it.setMethodCallHandler(::onAlarmCall)
        }
        deviceChannel = MethodChannel(messenger, "music.serene/device").also {
            it.setMethodCallHandler(::onDeviceCall)
        }
        NativeBridge.attach(this, flutterEngine)
        NativeBridge.screen = WeakReference(this)
        registerNetworkDropHook()
    }

    // --- voice typing: the phone's own voice window, so no microphone permission here ---
    private var pendingListen: MethodChannel.Result? = null

    /** Answers with what was said, or null when nothing was heard or it can't be opened. */
    fun listenOnce(result: MethodChannel.Result) {
        pendingListen?.success(null)
        pendingListen = result
        val i = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(i, 7305)
        } catch (_: Exception) {
            pendingListen = null
            result.success(null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 7305) {
            val said = if (resultCode == Activity.RESULT_OK) {
                data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
            } else {
                null
            }
            pendingListen?.success(said)
            pendingListen = null
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    // --- debug-only test hook: pretend the network drops for N seconds -----
    // adb shell am broadcast -a music.serene.debug.NETWORK_DROP --ei seconds 20 -p music.serene.app.debug
    // Only registered when the app is a debuggable build, so a release build
    // has no receiver and nothing can trigger it.
    private var networkDropReceiver: BroadcastReceiver? = null

    private fun registerNetworkDropHook() {
        if (networkDropReceiver != null) return
        val debuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (!debuggable) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                val i = intent ?: return
                if (i.action != NETWORK_DROP_ACTION) return
                val seconds = i.getIntExtra("seconds", 20).coerceIn(1, 300)
                deviceChannel?.invokeMethod("networkDrop", seconds)
            }
        }
        val filter = IntentFilter(NETWORK_DROP_ACTION)
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            registerReceiver(receiver, filter)
        }
        networkDropReceiver = receiver
    }

    override fun onDestroy() {
        networkDropReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {
            }
        }
        networkDropReceiver = null
        pendingListen?.success(null)
        pendingListen = null
        // A question still open can't be answered any more: Dart must not wait for ever.
        pendingAudioResult?.success("denied")
        pendingAudioResult = null
        pendingNotificationResult?.success(false)
        pendingNotificationResult = null
        if (NativeBridge.screen?.get() === this) NativeBridge.screen = null
        super.onDestroy()
    }

    companion object {
        private const val NETWORK_DROP_ACTION = "music.serene.debug.NETWORK_DROP"

        /** The alarm opened Serene and its music hasn't been started yet. */
        @Volatile
        var alarmWaiting = false

        /** When the alarm handled last rang. */
        private var handledAlarm = 0L
    }

    private fun onAlarmCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "schedule" -> {
                val atMs = (call.argument<Number>("atMs"))?.toLong()
                if (atMs == null) {
                    result.error("bad_args", "atMs is required", null)
                    return
                }
                if (!SereneAlarm.canScheduleExact(this)) {
                    result.error("no_exact_permission", "Exact alarms are not allowed", null)
                    return
                }
                SereneAlarm.schedule(this, atMs, call.argument<String>("label") ?: "Serene alarm",
                    call.argument<Int>("minutes"), call.argument<List<Int>>("days") ?: emptyList())
                result.success(null)
            }
            "cancel" -> {
                SereneAlarm.cancel(this)
                result.success(null)
            }
            "next" -> {
                val n = SereneAlarm.next(this)
                result.success(if (n == null) null else mapOf("atMs" to n.first, "label" to n.second))
            }
            "consumeAlarmLaunch" -> {
                val was = alarmWaiting
                alarmWaiting = false
                result.success(was)
            }
            "openExactAlarmSettings" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val i = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:$packageName"))
                    try {
                        startActivity(i)
                    } catch (_: Exception) {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    }
                }
                result.success(null)
            }
            "canUseFullScreenIntent" -> {
                // Android 14+: the user must allow full-screen notifications,
                // or the alarm can't open the app over the lock screen.
                val ok = if (Build.VERSION.SDK_INT >= 34) {
                    (getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager)
                        .canUseFullScreenIntent()
                } else {
                    true
                }
                result.success(ok)
            }
            "openFullScreenIntentSettings" -> {
                if (Build.VERSION.SDK_INT >= 34) {
                    try {
                        startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:$packageName")))
                    } catch (_: Exception) {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    }
                }
                result.success(null)
            }
            "requestNotificationPermission" -> requestNotificationPermission(result)
            else -> result.notImplemented()
        }
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        pendingNotificationResult?.success(false)
        pendingNotificationResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7303)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7304) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            val outcome = when {
                granted -> "granted"
                permissions.isNotEmpty() && !shouldShowRequestPermissionRationale(permissions[0]) -> "permanentlyDenied"
                else -> "denied"
            }
            pendingAudioResult?.success(outcome)
            pendingAudioResult = null
        }
        if (requestCode == 7303) {
            pendingNotificationResult?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
            pendingNotificationResult = null
        }
    }

    private fun onDeviceCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isCharging" -> {
                val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
                result.success(
                    status == BatteryManager.BATTERY_STATUS_CHARGING ||
                        status == BatteryManager.BATTERY_STATUS_FULL
                )
            }
            "isMetered" -> {
                val cm = getSystemService(CONNECTIVITY_SERVICE) as? android.net.ConnectivityManager
                result.success(cm?.isActiveNetworkMetered ?: false)
            }
            "freeBytes" -> {
                try {
                    result.success(StatFs(filesDir.absolutePath).availableBytes)
                } catch (e: Exception) {
                    result.success(null)
                }
            }
            "openAppSettings" -> {
                val i = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(i)
                result.success(null)
            }
            "requestAudioPermission" -> requestAudioPermission(result)
            // Only looks; never asks the person.
            "hasAudioPermission" -> result.success(checkSelfPermission(audioPermission()) == PackageManager.PERMISSION_GRANTED)
            "canInstallPackages" -> result.success(
                Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
            )
            "openInstallPermissionSettings" -> {
                val i = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    startActivity(i)
                } catch (_: Exception) {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
                result.success(null)
            }
            "deviceAbi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull())
            "deviceModel" -> result.success(
                "${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})"
            )
            "phoneState" -> NativeBridge.background(result) { PhoneState.text(applicationContext) }
            "exitReasons" -> NativeBridge.background(result) { exitReasons() }
            "installApk" -> installApk(call.argument<String>("path"), result)
            "initialLink" -> {
                val link = initialLink
                initialLink = null
                result.success(link)
            }
            else -> result.notImplemented()
        }
    }

    // Why Android closed the app the last few times (Android 11+), newest first, for the log.
    private fun exitReasons(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        return try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            am.getHistoricalProcessExitReasons(packageName, 0, 0).map {
                mapOf(
                    "time" to it.timestamp,
                    "reason" to exitReasonName(it.reason),
                    "description" to (it.description ?: ""),
                    "importance" to it.importance,
                    "memoryKb" to it.pss,
                    "process" to it.processName,
                    "trace" to CrashTrace.save(applicationContext, it),
                )
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun exitReasonName(r: Int): String = when (r) {
        ApplicationExitInfo.REASON_ANR -> "not responding (ANR)"
        ApplicationExitInfo.REASON_CRASH -> "crash (Java/Kotlin)"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash (native code)"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "a needed process died"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "used too much battery or CPU"
        ApplicationExitInfo.REASON_EXIT_SELF -> "closed itself"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "failed to start"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "phone low on memory"
        ApplicationExitInfo.REASON_OTHER -> "other (Android)"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "a permission changed"
        ApplicationExitInfo.REASON_SIGNALED -> "stopped by Android (signal)"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "you closed or force stopped it"
        ApplicationExitInfo.REASON_USER_STOPPED -> "you stopped it"
        else -> "unknown ($r)"
    }

    // Opens the system installer for an APK that Dart downloaded into cache/updates/
    // (the only folder update_paths.xml shares). Returns false if the file is missing,
    // outside that folder, or no installer could be started.
    private fun installApk(path: String?, result: MethodChannel.Result) {
        try {
            if (path.isNullOrEmpty()) {
                result.error("bad_args", "path is required", null)
                return
            }
            val allowed = File(cacheDir, "updates").canonicalFile
            val file = File(path).canonicalFile
            if (!file.isFile || !file.canonicalPath.startsWith(allowed.canonicalPath + File.separator)) {
                result.success(false)
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
            val i = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(i)
            result.success(true)
        } catch (e: Exception) {
            result.error("install_failed", e.message, null)
        }
    }

    private fun audioPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private fun requestAudioPermission(result: MethodChannel.Result) {
        val permission = audioPermission()
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            result.success("granted")
            return
        }
        pendingAudioResult?.success("denied")
        pendingAudioResult = result
        requestPermissions(arrayOf(permission), 7304)
    }
}
