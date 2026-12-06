package io.github.ratuser1.hopper

import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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
                    else -> result.notImplemented()
                }
            }
    }

    private fun listApps(): List<Map<String, Any>> {
        val pm = packageManager
        return pm.getInstalledApplications(PackageManager.GET_META_DATA)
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
                    // Системные, но с иконкой в лаунчере (Chrome, YouTube…) —
                    // показываем как обычные.
                    "system" to (system && pm.getLaunchIntentForPackage(it.packageName) == null),
                )
            }
            .toList()
    }

    override fun onDestroy() {
        io.shutdown()
        super.onDestroy()
    }
}
