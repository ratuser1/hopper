package io.github.ratuser1.hopper

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** Read the same committed snapshot as the UI, even when launched by the system. */
internal class VpnProfile private constructor(private val state: JSONObject) {
    val mode = state.optString("appsMode", "all")
    var reconnect = state.optBoolean("reconnect", true)
    var speed = state.optBoolean("speed", true)
    val boot = state.optBoolean("autostart", false)
    val packages: Set<String> = buildSet {
        val array = state.optJSONArray("pickedApps") ?: return@buildSet
        for (i in 0 until array.length()) add(array.getString(i))
    }

    fun chain(): List<JSONObject> {
        val servers = state.optJSONArray("proxies") ?: JSONArray()
        val byId = (0 until servers.length()).map(servers::getJSONObject)
            .associateBy { it.getString("id") }
        val result = mutableListOf<JSONObject>()
        var server = byId[state.optString("selected")] ?: byId.values.firstOrNull()
        require(server != null) { "Сначала добавьте прокси" }
        while (server != null) {
            require(!result.contains(server) && result.size < 6) { "Ошибка в цепочке прокси" }
            result.add(0, server)
            if (!server.has("via")) break
            server = requireNotNull(byId[server.getString("via")]) { "Промежуточный прокси удалён" }
        }
        return result
    }

    companion object {
        fun read(context: Context): VpnProfile {
            // shared_preferences legacy API uses the 'flutter.' key prefix.
            val json = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString("flutter.hopper.state.v1", null)
            return VpnProfile(JSONObject(ProfileStorage.open(json ?: "{}")))
        }
    }
}
