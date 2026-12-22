package io.github.ratuser1.hopper

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import hev.htproxy.TProxyService as Hev
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.InetAddress
import java.util.concurrent.Executors
import org.json.JSONArray
import org.json.JSONObject

class HopperVpnService : VpnService() {
    companion object {
        private const val CHANNEL = "hopper_connection"
        private const val ID = 101
        private const val START = "io.github.ratuser1.hopper.START"
        private const val STOP = "io.github.ratuser1.hopper.STOP"
        private const val PREFERENCES = "io.github.ratuser1.hopper.PREFERENCES"
        private var command = 0
        // VpnService is also bound by the system. stopService alone cannot
        // destroy it while Android still has a reference to our TUN.
        private var active: HopperVpnService? = null
        private var pending: MethodChannel.Result? = null
        var events: MethodChannel? = null
        var status = "off"
            private set

        private fun publish(value: String, error: String? = null) {
            status = value
            events?.invokeMethod("status", mapOf("status" to value, "error" to error))
            HopperTile.refresh()
            if (value != "connecting") {
                val result = pending
                pending = null
                if (value == "on") result?.success(null)
                else result?.error("vpn", error ?: "Подключение отменено", null)
            }
        }

        fun connect(context: Context, result: MethodChannel.Result? = null) {
            if (status == "connecting" && result == null) return
            pending?.error("cancelled", "Подключение отменено", null)
            pending = result
            publish("connecting")
            val intent = Intent(context, HopperVpnService::class.java)
                .setAction(START).putExtra("command", ++command)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
                else context.startService(intent)
            } catch (_: Exception) {
                publish("off", "Android запретил запуск VPN. Откройте Hopper и повторите.")
            }
        }

        fun updatePreferences(context: Context, reconnect: Boolean, speed: Boolean) {
            if (active?.profile == null || status == "off") return
            // Update the running service's restart mode without replacing its TUN.
            context.startService(Intent(context, HopperVpnService::class.java)
                .setAction(PREFERENCES).putExtra("command", command)
                .putExtra("reconnect", reconnect).putExtra("speed", speed))
        }

        fun disconnect(context: Context) {
            ++command
            active?.shutdown() ?: context.stopService(Intent(context, HopperVpnService::class.java))
            publish("off")
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val manager by lazy { getSystemService(NotificationManager::class.java) }
    private val config by lazy { File(cacheDir, "hopper-tunnel.yml") }
    private var tunnel: ParcelFileDescriptor? = null
    private var bridge: FlutterEngine? = null
    private var generation = 0
    private var profile: VpnProfile? = null
    private var label = "Hopper"
    private var lastTime = 0L
    private var lastUp = 0L
    private var lastDown = 0L
    private var engineConfig: String? = null
    private var recoveryAttempts = 0
    private var runningSince = 0L

    override fun onCreate() {
        super.onCreate()
        active = this
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                CHANNEL, "Подключение", NotificationManager.IMPORTANCE_LOW
            ).apply { setShowBadge(false) })
        }
        config.delete()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == PREFERENCES) {
            val current = profile
            if (current == null || status == "off") {
                if (status == "off") stopSelfResult(startId)
                return START_NOT_STICKY
            }
            if (intent.getIntExtra("command", -1) == command) {
                current.reconnect = intent.getBooleanExtra("reconnect", current.reconnect)
                val speed = intent.getBooleanExtra("speed", current.speed)
                if (current.speed != speed) {
                    current.speed = speed
                    if (status == "on") {
                        if (speed) {
                            val stats = Hev.TProxyGetStats()
                            lastTime = SystemClock.elapsedRealtime()
                            lastUp = stats[1]
                            lastDown = stats[3]
                        } else {
                            manager.notify(ID, notification(label))
                        }
                    }
                }
            }
            return if (current.reconnect) START_STICKY else START_NOT_STICKY
        }
        if (intent?.action == STOP) {
            disconnect(this)
            return START_NOT_STICKY
        }
        if (intent?.action == START && intent.getIntExtra("command", 0) != command) {
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        // A repeated always-on intent must not replace a healthy interface.
        if (intent?.action != START && tunnel != null) {
            return if (profile?.reconnect == true) START_STICKY else START_NOT_STICKY
        }
        if (prepare(this) != null) {
            fail("Сначала разрешите VPN в Hopper")
            return START_NOT_STICKY
        }
        try {
            startForeground(ID, notification("Подключаемся…"))
            startProfile()
        } catch (_: Exception) {
            fail("Не удалось запустить службу VPN")
        }
        return if (profile?.reconnect == true) START_STICKY else START_NOT_STICKY
    }

    private fun startProfile() {
        releaseTunnel()
        publish("connecting")
        val token = generation
        handler.postDelayed({
            if (generation == token && tunnel == null && status == "connecting") fail("Истекло время запуска VPN")
        }, 20000)
        try {
            val settings = VpnProfile.read(this)
            profile = settings
            val chain = settings.chain()
            val proxy = chain.last()
            label = proxy.optString("name").ifBlank { proxy.getString("host") }
            if (chain.size > 1 || proxy.optString("type") == "http") {
                startBridge(chain, token)
                return
            }
            worker.execute {
                val socks = runCatching {
                    val addresses = InetAddress.getAllByName(proxy.getString("host"))
                    val ip = addresses.firstOrNull { it.address.size == 4 } ?: addresses.first()
                    JSONObject().put("address", ip.hostAddress).put("port", proxy.getInt("port"))
                        .put("udp", "udp").apply {
                            if (proxy.optString("username").isNotEmpty() ||
                                proxy.optString("password").isNotEmpty()) {
                                put("username", proxy.optString("username"))
                                put("password", proxy.optString("password"))
                            }
                        }
                }.getOrNull()
                handler.post {
                    if (generation == token) {
                        if (socks == null) fail("Не удалось определить адрес прокси")
                        else establish(socks, token)
                    }
                }
            }
        } catch (e: IllegalArgumentException) {
            fail(e.message ?: "Проверьте настройки прокси")
        } catch (_: Exception) {
            fail("Не удалось прочитать настройки VPN")
        }
    }

    // The UI's Activity may be destroyed while the foreground service is alive.
    // Only HTTP and multi-hop connections need a service-owned Dart isolate.
    private fun startBridge(chain: List<JSONObject>, token: Int) {
        val engine = FlutterEngine(applicationContext)
        bridge = engine
        MethodChannel(engine.dartExecutor.binaryMessenger, "hopper/bridge")
            .setMethodCallHandler { call, result ->
                if (token != generation) {
                    result.error("closed", null, null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "chain" -> result.success(JSONArray(chain).toString())
                    "ready" -> {
                        result.success(null)
                        val socks = JSONObject(call.arguments as String)
                        handler.post { if (token == generation) establish(socks, token) }
                    }
                    "failed" -> {
                        result.success(null)
                        handler.post { if (token == generation) fail("Не удалось запустить локальный мост") }
                    }
                    else -> result.notImplemented()
                }
            }
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        engine.dartExecutor.executeDartEntrypoint(DartEntrypoint(bundle, "vpnMain"))
    }

    private fun establish(socks: JSONObject, token: Int) {
        try {
            val settings = requireNotNull(profile)
            val builder = Builder().setSession("Hopper · $label").setMtu(1500)
                .addAddress("198.18.0.1", 32).addRoute("0.0.0.0", 0)
                .addAddress("fd89:686f:7070::1", 128).addRoute("::", 0)
                .addDnsServer("198.18.0.2")
            // Hopper is always outside its own VPN. Android routes new proxy
            // sockets over the current default network. Switching from another
            // VPN generates a burst of default-network callbacks, including
            // our own TUN. Never rebuild the VPN in response to those events.
            if (Build.VERSION.SDK_INT >= 29) {
                builder.setMetered(false).setUnderlyingNetworks(null)
            }
            val only = settings.mode == "only"
            if (!only) builder.addDisallowedApplication(packageName)
            var included = 0
            if (only || settings.mode == "except") {
                for (name in settings.packages) {
                    if (name == packageName) continue
                    try {
                        if (only) builder.addAllowedApplication(name)
                        else builder.addDisallowedApplication(name)
                        ++included
                    } catch (_: PackageManager.NameNotFoundException) {
                        // An app may have been uninstalled since selection.
                    }
                }
            }
            if (only && included == 0) return fail("Выберите хотя бы одно установленное приложение")
            // JSON is a subset of YAML. Never interpolate credentials into YAML.
            val json = JSONObject().put("tunnel", JSONObject().put("mtu", 1500))
                .put("socks5", socks)
                .put("mapdns", JSONObject().put("address", "198.18.0.2").put("port", 53)
                    .put("network", "198.19.0.0").put("netmask", "255.255.0.0")
                    .put("cache-size", 10000))
                .put("misc", JSONObject().put("log-level", "error").put("max-session-count", 512))
            tunnel = builder.establish() ?: return fail("Android отозвал разрешение на VPN")
            recoveryAttempts = 0
            engineConfig = json.toString()
            startEngine(token)
        } catch (_: LinkageError) {
            fail("Не удалось загрузить hev для этого устройства")
        } catch (_: Exception) {
            fail("Не удалось создать VPN. Проверьте разрешение и другие VPN.")
        }
    }

    // The TUN descriptor belongs to VpnService. Even if the native worker
    // stops, keep that descriptor open during recovery to preserve the routes.
    private fun startEngine(token: Int) {
        if (token != generation) return
        val fd = tunnel ?: return
        try {
            config.writeText(requireNotNull(engineConfig))
            if (!Hev.TProxyStartService(config.absolutePath, fd.fd)) return fail("Ошибка запуска hev")
        } catch (_: LinkageError) {
            return fail("Не удалось загрузить hev для этого устройства")
        } catch (_: Exception) {
            return fail("Не удалось запустить туннель")
        }
        handler.postDelayed({
            if (generation != token) return@postDelayed
            config.delete()
            if (!Hev.TProxyIsRunning()) return@postDelayed fail("Туннель остановился при запуске")
            runningSince = SystemClock.elapsedRealtime()
            lastTime = runningSince
            lastUp = 0
            lastDown = 0
            publish("on")
            manager.notify(ID, notification(label))
            handler.postDelayed(tick, 1000)
        }, 250)
    }

    private fun recoverEngine() {
        if (SystemClock.elapsedRealtime() - runningSince >= 60000) recoveryAttempts = 0
        if (profile?.reconnect != true || recoveryAttempts >= 3 || prepare(this) != null) {
            return fail("Туннель остановлен. Проверьте подключение и запустите его снова.")
        }
        val token = generation
        val delay = 1000L shl recoveryAttempts
        ++recoveryAttempts
        publish("connecting")
        manager.notify(ID, notification("Восстанавливаем подключение…"))
        handler.postDelayed({ startEngine(token) }, delay)
    }

    private val tick: Runnable = object : Runnable {
        override fun run() {
            if (tunnel == null) return
            if (!Hev.TProxyIsRunning()) {
                recoverEngine()
                return
            }
            if (profile?.speed == true) {
                val stats = Hev.TProxyGetStats()
                val now = SystemClock.elapsedRealtime()
                val elapsed = (now - lastTime).coerceAtLeast(1)
                fun rate(bytes: Long) = bytes.coerceAtLeast(0) * 1000 / (1024 * elapsed)
                val up = rate(stats[1] - lastUp)
                val down = rate(stats[3] - lastDown)
                manager.notify(ID, notification("↓ $down КБ/с   ↑ $up КБ/с  ·  $label"))
                lastTime = now
                lastUp = stats[1]
                lastDown = stats[3]
            }
            handler.postDelayed(this, 1000)
        }
    }

    @Suppress("DEPRECATION")
    private fun notification(text: String): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), flags)
        val close = PendingIntent.getService(this, 1,
            Intent(this, HopperVpnService::class.java).setAction(STOP), flags)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL)
            else Notification.Builder(this)
        return builder.setSmallIcon(R.drawable.ic_vpn).setContentTitle("Hopper")
            .setContentText(text).setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE).setShowWhen(false)
            .addAction(Notification.Action.Builder(null, "Отключить", close).build()).build()
    }

    private fun releaseTunnel() {
        ++generation
        handler.removeCallbacks(tick)
        if (tunnel != null) runCatching { Hev.TProxyStopService() }
        runCatching { tunnel?.close() }
        tunnel = null
        profile = null
        engineConfig = null
        bridge?.destroy()
        bridge = null
        config.delete()
    }

    private fun fail(message: String) {
        shutdown()
        publish("off", message)
    }

    private fun shutdown() {
        releaseTunnel()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onRevoke() {
        handler.post { if (active === this) disconnect(this) }
    }

    override fun onDestroy() {
        if (active === this) active = null
        handler.removeCallbacksAndMessages(null)
        worker.shutdownNow()
        releaseTunnel()
        stopForeground(STOP_FOREGROUND_REMOVE)
        if (status == "on") publish("off")
        super.onDestroy()
    }
}
