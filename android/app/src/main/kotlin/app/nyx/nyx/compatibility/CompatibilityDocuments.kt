// 校验卡片文档和真实只读变量表，并限制资源与文档的总大小。
// 校验动态文档批次及只读变量 JSON，给每次正文或回复切换生成独立的帧版本。
package app.nyx.nyx.compatibility

import org.json.JSONArray
import org.json.JSONObject

internal data class CompatibilityDocument(
    val id: String,
    val html: String,
    val selection: Long,
    val variables: String,
    val messageIndex: Long? = null,
) {
    fun descriptor(url: String) = JSONObject().put("id", id).put("url", url)
        .put("selection", selection).put("messageIndex", messageIndex ?: JSONObject.NULL)
        .put("variables", JSONObject(variables))
}

internal fun compatibilityDocuments(raw: Any?): List<CompatibilityDocument> {
    val frames = raw as? List<*> ?: throw CompatibilityRejection("invalid_input")
    rejectUnless(frames.size <= 16, "input_too_large")
    var bytes = 0L
    val ids = mutableSetOf<String>()
    return frames.map { entry ->
        val frame = entry as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
        rejectUnless(frame.keys.all { it in setOf("id", "document", "selection", "variables", "messageIndex") })
        val id = frame["id"] as? String ?: throw CompatibilityRejection("invalid_input")
        val html = frame["document"] as? String ?: throw CompatibilityRejection("invalid_input")
        val selection = compatibilityInteger(frame["selection"] ?: 0, 0)
        val variables = frame["variables"] as? String ?: "{}"
        rejectUnless(CompatibilityResources.identifier.matches(id) && ids.add(id) && selection <= 1023)
        rejectUnless(html.length <= MAX_DOCUMENT_BATCH_BYTES && variables.length <= MAX_VARIABLE_BYTES, "input_too_large")
        val htmlSize = html.toByteArray(Charsets.UTF_8).size
        val variableSize = variables.toByteArray(Charsets.UTF_8).size
        bytes += htmlSize + variableSize
        rejectUnless(bytes <= MAX_DOCUMENT_BATCH_BYTES && variableSize <= MAX_VARIABLE_BYTES, "input_too_large")
        val trimmed = html.trim()
        rejectUnless(completeStart.containsMatchIn(trimmed) && completeEnd.containsMatchIn(trimmed) &&
            bodyOrHead.containsMatchIn(trimmed))
        val tables = try { JSONObject(variables) } catch (_: Exception) {
            throw CompatibilityRejection("invalid_input")
        }
        var nodes = 0
        fun check(value: Any?, depth: Int) {
            rejectUnless(depth <= 16 && ++nodes <= 8192, "input_too_large")
            when (value) {
                is JSONObject -> value.keys().forEach { check(value.get(it), depth + 1) }
                is JSONArray -> for (index in 0 until value.length()) check(value.get(index), depth + 1)
                is Number -> rejectUnless(value.toDouble().isFinite())
                is String, is Boolean, JSONObject.NULL -> Unit
                else -> throw CompatibilityRejection("invalid_input")
            }
        }
        rejectUnless(tables.keys().asSequence().all {
            it in setOf("global", "character", "chat", "message") && tables.opt(it) is JSONObject
        })
        check(tables, 0)
        val messageIndex = frame["messageIndex"]?.let { compatibilityInteger(it, 0) }
        CompatibilityDocument(id, html, selection, variables, messageIndex)
    }
}

internal fun compatibilityInteger(value: Any?, minimum: Long): Long {
    rejectUnless(value is Int || value is Long)
    return (value as Number).toLong().also { rejectUnless(it in minimum..9007199254740991L) }
}

private const val MAX_DOCUMENT_BATCH_BYTES = 8 * 1024 * 1024
private const val MAX_VARIABLE_BYTES = 64 * 1024
private val completeStart = Regex("^(?:<!doctype\\s+html\\b[^>]*>\\s*)?<html(?:\\s[^<>]*)?>", RegexOption.IGNORE_CASE)
private val completeEnd = Regex("</html\\s*>$", RegexOption.IGNORE_CASE)
private val bodyOrHead = Regex("<(?:head|body)(?:\\s[^<>]*)?>", RegexOption.IGNORE_CASE)
