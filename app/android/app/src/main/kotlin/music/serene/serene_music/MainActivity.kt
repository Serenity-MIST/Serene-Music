package music.serene.serene_music

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.provider.Settings
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var alarmLaunch = false
    private var pendingNotificationResult: MethodChannel.Result? = null
    private var alarmChannel: MethodChannel? = null
    private var deviceChannel: MethodChannel? = null
    private var pendingAudioResult: MethodChannel.Result? = null
    private var initialLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleAlarmIntent(intent)
        initialLink = sereneLink(intent)
    }

    private fun sereneLink(intent: Intent?): String? {
        val data = intent?.data ?: return null
        return if (data.scheme == "serene") data.toString() else null
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleAlarmIntent(intent)
        // App already running: tell Dart now (it only checks at start-up otherwise).
        if (alarmLaunch) alarmChannel?.invokeMethod("alarmFired", null)
        // Sign-in link opened while the app is running.
        sereneLink(intent)?.let { deviceChannel?.invokeMethod("onLink", it) }
    }

    private fun handleAlarmIntent(intent: Intent?) {
        if (intent?.getBooleanExtra(AlarmReceiver.EXTRA_ALARM, false) == true) {
            alarmLaunch = true
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            }
        }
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
                SereneAlarm.schedule(this, atMs, call.argument<String>("label") ?: "Serene alarm")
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
                val was = alarmLaunch
                alarmLaunch = false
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
            "initialLink" -> {
                val link = initialLink
                initialLink = null
                result.success(link)
            }
            else -> result.notImplemented()
        }
    }

    private fun requestAudioPermission(result: MethodChannel.Result) {
        val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            result.success("granted")
            return
        }
        pendingAudioResult?.success("denied")
        pendingAudioResult = result
        requestPermissions(arrayOf(permission), 7304)
    }
}
