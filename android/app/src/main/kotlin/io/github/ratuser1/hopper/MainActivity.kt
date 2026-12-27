package io.github.ratuser1.hopper

import android.content.ComponentName
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.VpnService
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val icons = Executors.newFixedThreadPool(2)
    private var permission: MethodChannel.Result? = null
    private var vpnChannel: MethodChannel? = null

    private fun launcher(dark: Boolean) =
        ComponentName(packageName, packageName + if (dark) ".LauncherDark" else ".LauncherLight")

    private fun setLauncherIcon(dark: Boolean) {
        val pm = packageManager
        val enable = launcher(dark)
        val disable = launcher(!dark)
        val on = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        val off = PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val flags = PackageManager.DONT_KILL_APP
        if (Build.VERSION.SDK_INT >= 33) {
            pm.setComponentEnabledSettings(listOf(
                PackageManager.ComponentEnabledSetting(enable, on, flags),
                PackageManager.ComponentEnabledSetting(disable, off, flags),
            ))
        } else {
            // Make the new launcher available before retiring the old one.
            val previous = pm.getComponentEnabledSetting(enable)
            pm.setComponentEnabledSetting(enable, on, flags)
            try {
                pm.setComponentEnabledSetting(disable, off, flags)
            } catch (e: Exception) {
                pm.setComponentEnabledSetting(enable, previous, flags)
                throw e
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hopper/icon")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "isDark" -> result.success(
                            packageManager.getComponentEnabledSetting(launcher(true)) ==
                                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                        )
                        "setDark" -> {
                            setLauncherIcon(call.arguments as Boolean)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("icon", "Не удалось изменить значок Hopper", null)
                }
            }
        val vpn = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hopper/vpn")
        vpnChannel = vpn
        HopperVpnService.events = vpn
        vpn.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(HopperVpnService.status)
                "preferences" -> try {
                    HopperVpnService.updatePreferences(
                        this,
                        requireNotNull(call.argument<Boolean>("reconnect")),
                        requireNotNull(call.argument<Boolean>("speed")),
                    )
                    result.success(null)
                } catch (_: Exception) {
                    result.error("vpn", "Не удалось обновить параметры VPN", null)
                }
                "start" -> try {
                    val dialog = VpnService.prepare(this)
                    if (permission != null) {
                        result.error("busy", "Подтвердите запрос VPN", null)
                    } else if (dialog == null) {
                        startTunnel(result)
                    } else {
                        permission = result
                        startActivityForResult(dialog, 701)
                    }
                } catch (e: Exception) {
                    permission = null
                    result.error("vpn", e.message, null)
                }
                "stop" -> {
                    permission?.error("cancelled", "Подключение отменено", null)
                    permission = null
                    HopperVpnService.disconnect(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hopper/storage")
            .setMethodCallHandler { call, result ->
                if (call.method != "seal" && call.method != "open") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                io.execute {
                    try {
                        val input = call.arguments as String
                        val output = if (call.method == "seal") ProfileStorage.seal(input)
                            else ProfileStorage.open(input)
                        runOnUiThread { result.success(output) }
                    } catch (_: Exception) {
                        runOnUiThread { result.error("keystore", "Ошибка хранилища Android", null) }
                    }
                }
            }

        // Список установленных приложений для экрана «Приложения».
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hopper/apps")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "list" -> io.execute {
                        try {
                            val apps = listApps()
                            runOnUiThread { result.success(apps) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("apps", e.message, null) }
                        }
                    }
                    "icon" -> {
                        val name = call.arguments as String
                        icons.execute {
                            val bytes = try {
                                appIcon(name)
                            } catch (_: Exception) {
                                // The app may have been removed since listApps().
                                null
                            }
                            runOnUiThread { if (!isDestroyed) result.success(bytes) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Draw the Drawable itself so adaptive, vector and bitmap icons all work.
    private fun appIcon(name: String): ByteArray {
        val drawable = packageManager.getApplicationIcon(name)
        val size = (36 * resources.displayMetrics.density).roundToInt().coerceIn(36, 144)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        return try {
            drawable.setBounds(0, 0, size, size)
            drawable.draw(Canvas(bitmap))
            ByteArrayOutputStream().use { out ->
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                out.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private fun listApps(): List<Map<String, Any>> {
        val pm = packageManager
        return pm.getInstalledApplications(0)
            .asSequence()
            .filter { it.packageName != packageName }
            // Без доступа в интернет приложению прокси не нужен.
            .filter {
                pm.checkPermission(android.Manifest.permission.INTERNET, it.packageName) ==
                    PackageManager.PERMISSION_GRANTED
            }
            .map {
                val system = (it.flags and ApplicationInfo.FLAG_SYSTEM) != 0 &&
                    (it.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) == 0
                mapOf(
                    "name" to pm.getApplicationLabel(it).toString(),
                    "package" to it.packageName,
                    "iconVersion" to it.sourceDir.hashCode(),
                    // Системные, но с иконкой в лаунчере (Chrome, YouTube…) —
                    // показываем как обычные.
                    "system" to (system && pm.getLaunchIntentForPackage(it.packageName) == null),
                )
            }
            .toList()
    }

    private fun startTunnel(result: MethodChannel.Result) {
        HopperVpnService.connect(this, result)
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED &&
            !getPreferences(MODE_PRIVATE).getBoolean("notificationAsked", false)) {
            getPreferences(MODE_PRIVATE).edit().putBoolean("notificationAsked", true).apply()
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 702)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 701) return
        val result = permission ?: return
        permission = null
        if (resultCode == RESULT_OK) startTunnel(result)
        else result.error("permission", "Нужно разрешить подключение VPN", null)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (HopperVpnService.events === vpnChannel) HopperVpnService.events = null
        vpnChannel?.setMethodCallHandler(null)
        vpnChannel = null
        permission = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        icons.shutdownNow()
        io.shutdown()
        super.onDestroy()
    }
}
