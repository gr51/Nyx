// 校验脚本桥的有限 JSON、方法白名单和可撤销的帧请求身份，不记录用户内容。
package app.nyx.nyx.compatibility

import org.json.JSONArray
import org.json.JSONObject

internal object CompatibilityScriptProtocol {
    const val MAX_BYTES = 256 * 1024
    const val MAX_PENDING = 16
    const val TIMEOUT_MS = 30000L
    const val BRIDGE_REQUEST = "script.request"
    const val BRIDGE_CANCEL = "script.cancel"
    const val REVOKED_EVENT = "scriptRequestRevoked"
    val revocationReasons = setOf("cancelled", "timeout", "stale", "unavailable", "closed")
    fun revocationReason(code: String): String = code.takeIf { it in revocationReasons } ?: "unavailable"
    // 固定词表只是传输上限；业务授权仍由 Dart 每个表面的可信构造参数控制。
    val methods: Set<String> = CompatibilityMethodCatalog.methods
    fun enabledMethods(trusted: Set<String>): Set<String> = methods.intersect(trusted)
    private val errors = setOf("invalid", "invalid_input", "unavailable", "busy", "stale", "limit",
        "input_too_large", "timeout", "cancelled", "host_failure", "failed", "denied",
        "forbidden", "response_too_large", "conflict", "revoked", "save_failed", "storage_needs_reset", "not_found")

    fun errorCode(code: String?): String = code?.takeIf { it in errors } ?: "host_failure"

    fun bridgeScript(value: Any?): String {
        val script = value as? String ?: throw CompatibilityRejection("invalid_input")
        rejectUnless(script.length <= 2 * 1024 * 1024 && script.toByteArray(Charsets.UTF_8).size <= 2 * 1024 * 1024, "input_too_large")
        return script
    }

    // Android 的 JSONStringer 会额外转义普通斜线。按 JSON 转义单元匹配，避免误改字面反斜线。
    private val jsonEscape = Regex("""\\.""")
    fun encode(value: Any): String {
        val encoded = if (value is String) JSONObject.quote(value) else value.toString()
        return jsonEscape.replace(encoded) { if (it.value == "\\/") "/" else it.value }
    }

    // 两侧先约束节点/深度再编码，拒绝循环、非有限数及非字符串 map 键。
    fun json(value: Any?): Any {
        var nodes = 0
        fun convert(item: Any?, depth: Int): Any {
            rejectUnless(depth <= 24 && ++nodes <= 8192, "input_too_large")
            return when (item) {
                null, JSONObject.NULL -> JSONObject.NULL
                is String -> item.also { rejectUnless(it.length <= MAX_BYTES, "input_too_large") }
                is Boolean -> item
                is Number -> item.also { rejectUnless(it.toDouble().isFinite()) }
                is Map<*, *> -> JSONObject().apply {
                    for ((key, child) in item) {
                        rejectUnless(key is String && key.length <= 4096)
                        put(key as String, convert(child, depth + 1))
                    }
                }
                is List<*> -> JSONArray().apply { item.forEach { put(convert(it, depth + 1)) } }
                is JSONObject -> JSONObject().apply {
                    item.keys().forEach { key ->
                        rejectUnless(key.length <= 4096)
                        put(key, convert(item.get(key), depth + 1))
                    }
                }
                is JSONArray -> JSONArray().apply {
                    for (index in 0 until item.length()) put(convert(item.get(index), depth + 1))
                }
                else -> throw CompatibilityRejection("invalid_input")
            }
        }
        return convert(value, 0).also {
            val encoded = encode(it)
            rejectUnless(encoded.toByteArray(Charsets.UTF_8).size <= MAX_BYTES, "input_too_large")
        }
    }

    fun platform(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> value.keys().asSequence().associateWith { platform(value.get(it)) }
        is JSONArray -> (0 until value.length()).map { platform(value.get(it)) }
        else -> value
    }
}
