// 校验只读插件包，在独占虚拟源上分发宿主页、入口模块和白名单静态资源。
package app.nyx.nyx.plugins

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal class PluginResources(config: Map<*, *>) {
    val origin = "https://${UUID.randomUUID()}.invalid"
    val page = "$origin/panel"
    val scope = JSONObject().apply {
        for (key in listOf("instanceId", "sessionId")) {
            put(key, (config[key] as String).also { require(it.isNotBlank() && it.length <= 256) })
        }
        val epoch = config["sessionEpoch"]
        require((epoch is Int || epoch is Long) && (epoch as Number).toLong() in 0..9007199254740991L)
        put("sessionEpoch", epoch)
        put("run", (config["run"] as Number).toInt())
    }
    val capabilities = (config["capabilities"] as List<*>).toSet().also {
        require("ui.render" in it && supported.containsAll(it))
    }
    private val files = (config["files"] as Map<*, *>).let { input ->
        require(input.size in 1..256)
        var bytes = 0L
        input.entries.associate { (name, data) ->
            require(name is String && name.length <= 256 && path.matches(name))
            require(data is ByteArray && data.size <= 4 * 1024 * 1024)
            bytes += data.size
            require(bytes <= 16 * 1024 * 1024)
            name to data
        }
    }
    private val entry = (config["entry"] as String).also {
        require(it in files && mime[it.substringAfterLast('.')] == "text/javascript")
    }
    private val styleLinks = ((config["css"] ?: emptyList<String>()) as List<*>).let { styles ->
        require(styles.size <= files.size && styles.distinct().size == styles.size)
        styles.joinToString("") { name ->
            // files 中每个键已通过仅含安全 ASCII 路径字符的白名单。
            require(name is String && name in files && name.endsWith(".css"))
            "<link rel='stylesheet' href='/pkg/$name'>"
        }
    }
    private val boot = pluginBootstrap(
        JSONObject(scope.toString()).apply {
            put("entry", "/pkg/$entry")
            put("chat", "chat.read" in capabilities)
            put("storage", "storage.local" in capabilities)
            put("generation", "chat.generate" in capabilities)
            // 主线只传批准的只读投影；无 chat.read 时不把投影嵌入任何资源。
            if ("chat.read" in capabilities) {
                put("context", JSONObject((config["contextJson"] as String).also { require(it.length <= 262144) }))
            }
            if ("storage.local" in capabilities) {
                val state = config["initialState"] as Map<*, *>
                require(state.size <= 256 && state.all { (k, v) ->
                    k is String && kvKey.matches(k) && v is String && v.length <= 8192
                })
                put("initialState", JSONObject(state).also { require(it.toString().length <= 65536) })
            }
        },
    ).toByteArray()
    private val firstDocument = AtomicBoolean(true)
    private val policy = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; " +
        "font-src 'self'; connect-src 'none'; frame-src 'none'; worker-src 'none'; object-src 'none'; " +
        "base-uri 'none'; form-action 'none'; frame-ancestors 'none'; sandbox allow-scripts allow-same-origin; webrtc 'block'"

    fun matches(message: JSONObject): Boolean = listOf("sessionId", "instanceId").all {
        message.opt(it) == scope.get(it)
    } && message.opt("run") == scope.get("run") && message.opt("sessionEpoch").let {
        (it is Int || it is Long) && (it as Number).toLong() == scope.getLong("sessionEpoch")
    }

    fun serve(request: WebResourceRequest): WebResourceResponse {
        val url = request.url.toString()
        if (request.method != "GET" || !url.startsWith("$origin/")) return denied()
        if (request.isForMainFrame) {
            if (url != page || !firstDocument.compareAndSet(true, false)) return denied()
            val html = "<!doctype html><html><head><meta name=viewport content='width=device-width,initial-scale=1'>" +
                styleLinks + "</head><body><main id=panel></main><script src='/boot.js'></script></body></html>"
            return response("text/html", html.toByteArray())
        }
        if (url == "$origin/boot.js") return response("text/javascript", boot)
        if (!url.startsWith("$origin/pkg/")) return denied()
        val key = url.removePrefix("$origin/pkg/")
        val data = files[key] ?: return denied()
        return response(mime[key.substringAfterLast('.')] ?: return denied(), data)
    }

    private fun response(type: String, data: ByteArray, code: Int = 200) = WebResourceResponse(
        type, if (type.startsWith("text/")) "utf-8" else null, code, if (code == 200) "OK" else "Forbidden",
        mapOf("Content-Security-Policy" to policy, "Cache-Control" to "no-store", "Referrer-Policy" to "no-referrer",
            "X-Content-Type-Options" to "nosniff", "X-DNS-Prefetch-Control" to "off",
            "Permissions-Policy" to "camera=(), microphone=(), geolocation=(), usb=(), payment=(), display-capture=()"),
        data.inputStream(),
    )
    private fun denied() = response("text/plain", byteArrayOf(), 403)

    companion object {
        val kvKey = Regex("[A-Za-z0-9_.-]{1,128}")
        private val path = Regex("[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*")
        private val supported = setOf<Any?>("ui.render", "storage.local", "chat.read", "chat.generate")
        private val mime = mapOf("js" to "text/javascript", "mjs" to "text/javascript", "css" to "text/css",
            "png" to "image/png", "jpg" to "image/jpeg", "jpeg" to "image/jpeg", "webp" to "image/webp",
            "gif" to "image/gif", "woff" to "font/woff", "woff2" to "font/woff2")
    }
}
