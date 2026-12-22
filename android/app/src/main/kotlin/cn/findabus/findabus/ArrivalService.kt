package cn.findabus.findabus

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Color
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.graphics.drawable.IconCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** A single user-initiated wait. No background location or boot receiver. */
class ArrivalService : Service() {
    companion object {
        const val TRACK = "arrival_tracking"
        const val LIVE_ID = 316
        private const val STOP = "cn.findabus.STOP_ARRIVAL"
        private const val MAX_WAIT = 45L * 60 * 1000
        var active: String? = null
            private set
        var legacyFormat: Boolean? = null
            private set
        var observer: MethodChannel? = null
        var requested: Boolean? = null
            private set
        var eligible: Boolean? = null
            private set
    }
    private val manager by lazy { getSystemService(NotificationManager::class.java) }
    private val power by lazy { getSystemService(PowerManager::class.java) }
    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var bridge: MethodChannel? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var line = ""
    private var progress: Int? = null
    private var station = ""
    private var riding = false
    private var generation = 0
    private var offline = 0
    private var deadline: Runnable? = null
    private val blue = Color.rgb(32, 88, 220)
    private val open by lazy {
        PendingIntent.getActivity(this, 1,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
    private val stop by lazy {
        PendingIntent.getService(this, 2, Intent(this, ArrivalService::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(TRACK, "实时等车", NotificationManager.IMPORTANCE_LOW))
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || intent.action == STOP || !intent.hasExtra("payload")) {
            stopSelf()
            return START_NOT_STICKY
        }
        releaseWorker()
        val ticket = generation
        val payload = intent.getStringExtra("payload")!!
        riding = org.json.JSONObject(payload).has("rideVehicle")
        val maxDuration = if (riding) 3L * 60 * 60 * 1000 else MAX_WAIT
        val startedAt = intent.getLongExtra("startedAt", System.currentTimeMillis())
        val remaining = maxDuration - (System.currentTimeMillis() - startedAt).coerceAtLeast(0L)
        if (remaining <= 0L) {
            stopSelf()
            return START_NOT_STICKY
        }
        station = intent.getStringExtra("station").orEmpty()
        line = intent.getStringExtra("label").orEmpty()
        val destination = intent.getStringExtra("destination")
        progress = null
        offline = 0
        val first = notification(if (riding) "乘车中" else "查车中", "开往 $destination")
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(LIVE_ID, first, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else startForeground(LIVE_ID, first)
        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "findabus:arrival").apply {
            setReferenceCounted(false)
            acquire(remaining + 60_000L)
        }
        active = intent.getStringExtra("id")
        observer?.invokeMethod("changed", active)
        handler.postDelayed({
            finish("提醒结束", if (riding) "本次乘车提醒已满 3 小时" else "本次等车已满 45 分钟")
        }, remaining)
        try {
            // This engine runs only the existing Dart bus client. In particular,
            // it does not register plugins, create a map or start a Flutter UI.
            val worker = FlutterEngine(applicationContext, null, false)
            engine = worker
            bridge = MethodChannel(worker.dartExecutor.binaryMessenger, "cn.findabus/arrival-worker").apply {
                setMethodCallHandler { call, result ->
                    if (ticket != generation) {
                        result.success(null)
                    } else when (call.method) {
                        "ready" -> result.success(payload)
                        "update" -> result.success(update(call.arguments as Map<*, *>))
                        else -> result.notImplemented()
                    }
                }
            }
            val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            worker.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(bundle, "arrivalWorker"))
        } catch (_: RuntimeException) {
            finish("启动失败", "请重新开启等车提醒")
        }
        return START_REDELIVER_INTENT
    }

    private fun update(data: Map<*, *>): Boolean {
        deadline?.let { handler.removeCallbacks(it) }
        if (!manager.areNotificationsEnabled()) {
            stopSelf()
            return false
        }
        fun metric(key: String) = (data[key] as? Number)?.toInt()?.takeIf { it >= 0 }
        val state = data["state"] as? String
        val seconds = metric("seconds")
        val meters = metric("meters")
        val stops = metric("stops")
        val message = data["text"] as? String
        if (state != "offline") progress = metric("progress")?.coerceAtMost(100)
        when (state) {
            "arrived" -> return if (riding) finish("请下车", "已到站，请带好随身物品") else finish("已到站", "请注意上车")
            "passed" -> return finish("已过站", if (riding) "已驶过下车站，请留意站名" else "车辆已驶离本站")
            "unavailable" -> return finish("站点变更", message.orEmpty())
            "lost" -> return finish("信号中断", if (riding) "无法跟踪所乘车辆，请留意站名" else message.orEmpty())
        }
        offline = if (state == "offline") offline + 1 else 0
        val maxOffline = if (riding) 15 else 10
        if (offline >= maxOffline) return finish("网络异常", "连续无法获取车辆位置")
        // Put the actionable part first even on launchers that only show the title.
        val headline = when (state) {
            "near" -> if (riding) "准备下车" else "即将到站"
            "confirming" -> "确认到站中"
            "offline" -> "重连中"
            "missing" -> "更新中"
            else -> when {
                seconds != null && seconds > 0 -> "约${(seconds + 30) / 60}分钟"
                stops != null && stops > 0 -> "还有${stops}站"
                meters != null -> "${meters}米"
                else -> if (riding) "乘车中" else "等车中"
            }
        }
        val eta = seconds?.takeIf { it > 0 }?.let { System.currentTimeMillis() + it * 1000L }
        val clock = eta?.let { SimpleDateFormat("HH:mm", Locale.CHINA).format(Date(it)) }
        val status = listOfNotNull(
            stops?.takeIf { it > 0 }?.let { "${it}站" },
            meters?.let { "${it}米" },
            clock?.let { "预计 $it 到站" }
        ).joinToString("  ").ifEmpty { message ?: "请留意来车" }
        // Retire the system countdown before zero. An estimate cannot prove arrival.
        val countdown = eta?.takeIf { it > System.currentTimeMillis() + 5000L }
        manager.notify(LIVE_ID, notification(headline, status, countdown))
        if (countdown != null) {
            deadline = Runnable {
                manager.notify(LIVE_ID, if (riding) notification("准备下车", "正在确认到站，请留意站名")
                    else notification("即将到站", "正在确认到站，请留意来车"))
            }.also { handler.postDelayed(it, (countdown - System.currentTimeMillis() - 5000L).coerceAtLeast(0L)) }
        }
        return true
    }

    private fun notification(headline: String, text: String, eta: Long? = null, done: Boolean = false): Notification {
        val progress = this.progress
        val subject = if (riding && !done) "$station 下车" else station
        // Express the intent on every update. The OS independently applies
        // the user's settings and platform eligibility rules to this request.
        val builder = NotificationCompat.Builder(this, TRACK)
            .setContentTitle("$headline  $line")
            .setContentText("$subject  $text")
            .setSmallIcon(R.drawable.ic_live_bus).setColor(blue)
            .setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setRequestPromotedOngoing(Build.VERSION.SDK_INT >= 36)
            .setContentIntent(open).setDeleteIntent(stop)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, if (done) "关闭" else "停止提醒", stop)
        if (eta != null) {
            builder.setWhen(eta).setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true)
        } else {
            builder.setShowWhen(false).setShortCriticalText(headline)
        }
        if (progress != null) {
            if (Build.VERSION.SDK_INT >= 36) {
                builder.setStyle(NotificationCompat.ProgressStyle()
                    .addProgressSegment(NotificationCompat.ProgressStyle.Segment(100).setColor(blue))
                    .setProgress(progress)
                    .setProgressTrackerIcon(IconCompat.createWithResource(this, R.drawable.ic_live_bus)))
            } else builder.setProgress(100, progress, false)
        }
        // Android 16's original Notification.hasPromotableCharacteristics()
        // requires a colorized ongoing notification. QPR2's newer rule rejects
        // colorization. Prefer the new spec, and only use the alternate format
        // on API 36 if the OS expressly accepts it and rejects the default.
        val standard = builder.build()
        if (Build.VERSION.SDK_INT < 36) return standard
        val chosen = if (Build.VERSION.SDK_INT == 36 &&
            !NotificationCompat.hasPromotableCharacteristics(standard)) {
            builder.setColorized(true).build()
                .takeIf { NotificationCompat.hasPromotableCharacteristics(it) } ?: standard
        } else standard
        legacyFormat = chosen !== standard
        requested = NotificationCompat.isRequestPromotedOngoing(chosen)
        eligible = NotificationCompat.hasPromotableCharacteristics(chosen)
        return chosen
    }

    // The final state belongs to the same Live Update. Cancel all old deadlines
    // first, including MAX_WAIT, so none can overwrite it or a replacement wait.
    private fun finish(headline: String, message: String): Boolean {
        generation++
        handler.removeCallbacksAndMessages(null)
        manager.notify(LIVE_ID, notification(headline, message, done = true))
        // Complete the current method call before destroying its Flutter engine.
        handler.post {
            releaseWorker()
            handler.postDelayed({ stopSelf() }, 60_000L)
        }
        return false
    }

    private fun releaseWorker() {
        generation++
        handler.removeCallbacksAndMessages(null)
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        bridge?.setMethodCallHandler(null)
        bridge = null
        engine?.destroy()
        engine = null
    }

    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf(startId) }

    override fun onDestroy() {
        releaseWorker()
        active = null
        requested = null
        eligible = null
        legacyFormat = null
        observer?.invokeMethod("changed", null)
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}
