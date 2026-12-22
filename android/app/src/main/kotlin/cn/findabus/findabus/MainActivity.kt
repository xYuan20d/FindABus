package cn.findabus.findabus

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: Pair<Map<String, String>, MethodChannel.Result>? = null
    private var channel: MethodChannel? = null
    private var updates: UpdateInstaller? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        updates = UpdateInstaller(this, engine.dartExecutor.binaryMessenger)
        val bridge = MethodChannel(engine.dartExecutor.binaryMessenger, "cn.findabus/arrival")
        channel = bridge
        ArrivalService.observer = bridge
        bridge.setMethodCallHandler { call, result ->
            when (call.method) {
                "current" -> result.success(ArrivalService.active)
                "diagnostics" -> result.success(notificationStatus())
                "start" -> {
                    val args = listOf("id", "station", "label", "destination", "payload")
                        .associateWith { call.argument<String>(it).orEmpty() }
                    if (pending != null || args["id"].isNullOrEmpty() || args["payload"].isNullOrEmpty()) {
                        result.error("busy", null, null)
                    } else if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        pending = args to result
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 402)
                    } else begin(args, result)
                }
                "stop" -> {
                    stopService(Intent(this, ArrivalService::class.java))
                    result.success(null)
                }
                "battery" -> {
                    val power = getSystemService(PowerManager::class.java)
                    val pkg = android.net.Uri.parse("package:$packageName")
                    val request = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, pkg)
                    val list = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    val app = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg)
                    if (!power.isIgnoringBatteryOptimizations(packageName)) {
                        if (!tryOpen(request) && !tryOpen(list)) tryOpen(app)
                    } else {
                        if (!tryOpen(app)) tryOpen(list)
                    }
                    result.success(null)
                }
                "settings", "appSettings" -> {
                    val normal = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    val intent = if (call.method == "settings" && Build.VERSION.SDK_INT >= 36 && canNotify()) {
                        Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    } else normal
                    if (!tryOpen(intent) && !tryOpen(normal)) {
                        tryOpen(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            android.net.Uri.parse("package:$packageName")))
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun tryOpen(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (_: RuntimeException) { false }

    private fun notificationStatus(): Map<String, Any?> {
        val manager = getSystemService(NotificationManager::class.java)
        val power = getSystemService(PowerManager::class.java)
        val supported = Build.VERSION.SDK_INT >= 36
        val posted = manager.activeNotifications.firstOrNull {
            it.id == ArrivalService.LIVE_ID && it.packageName == packageName
        }?.notification
        val importance = if (Build.VERSION.SDK_INT >= 26) {
            manager.getNotificationChannel(ArrivalService.TRACK)?.importance
        } else null
        return mapOf(
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "sdk" to Build.VERSION.SDK_INT,
            "notifications" to manager.areNotificationsEnabled(),
            "channel" to importance,
            "active" to (posted != null),
            "requested" to ArrivalService.requested,
            "eligible" to ArrivalService.eligible,
            "legacyFormat" to ArrivalService.legacyFormat,
            "allowed" to if (supported) NotificationManagerCompat.from(this).canPostPromotedNotifications() else null,
            "promoted" to if (supported && posted != null) {
                (posted.flags and Notification.FLAG_PROMOTED_ONGOING) != 0
            } else null,
            "unrestricted" to power.isIgnoringBatteryOptimizations(packageName)
        )
    }

    private fun canNotify(): Boolean {
        val manager = getSystemService(NotificationManager::class.java)
        return manager.areNotificationsEnabled() && (Build.VERSION.SDK_INT < 26 ||
            manager.getNotificationChannel(ArrivalService.TRACK)?.importance != NotificationManager.IMPORTANCE_NONE)
    }

    private fun begin(args: Map<String, String>, result: MethodChannel.Result) {
        if (!canNotify()) {
            result.error("disabled", null, null)
            return
        }
        try {
            val service = Intent(this, ArrivalService::class.java)
            args.forEach { (key, value) -> service.putExtra(key, value) }
            service.putExtra("startedAt", System.currentTimeMillis())
            ContextCompat.startForegroundService(this, service)
            // The service has only been scheduled. Do not claim promotion
            // until we can read FLAG_PROMOTED_ONGOING on the posted record.
            result.success("started")
        } catch (_: RuntimeException) {
            result.error("start_failed", null, null)
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == 402) {
            val (args, response) = pending ?: return
            pending = null
            if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) begin(args, response)
            else response.error("disabled", null, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == UpdateInstaller.SOURCES) updates?.resumeInstall()
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        updates?.dispose()
        updates = null
        if (ArrivalService.observer === channel) ArrivalService.observer = null
        channel?.setMethodCallHandler(null)
        channel = null
        pending = null
        super.cleanUpFlutterEngine(engine)
    }
}
