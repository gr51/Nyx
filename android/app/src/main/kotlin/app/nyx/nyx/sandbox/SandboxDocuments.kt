// 校验卡片文档及只读变量表，并为脚本桥定位真正的 HTML 文档头。
package app.nyx.nyx.sandbox

import org.json.JSONArray
import org.json.JSONObject

internal data class SandboxDocument(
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

internal fun compatibilityDocuments(raw: Any?): List<SandboxDocument> {
    val frames = raw as? List<*> ?: throw SandboxRejection("invalid_input")
    val ids = mutableSetOf<String>()
    return frames.map { entry ->
        val frame = entry as? Map<*, *> ?: throw SandboxRejection("invalid_input")
        rejectUnless(frame.keys.all { it in setOf("id", "document", "selection", "variables", "messageIndex") })
        val id = frame["id"] as? String ?: throw SandboxRejection("invalid_input")
        val html = frame["document"] as? String ?: throw SandboxRejection("invalid_input")
        val selection = compatibilityInteger(frame["selection"] ?: 0, 0)
        val variables = frame["variables"] as? String ?: "{}"
        rejectUnless(SandboxResources.identifier.matches(id) && ids.add(id))
        val trimmed = html.trim()
        rejectUnless(completeStart.containsMatchIn(trimmed) && compatibilityDocumentEnd.containsMatchIn(trimmed) &&
            bodyOrHead.containsMatchIn(trimmed))
        val tables = try { JSONObject(variables) } catch (_: Exception) {
            throw SandboxRejection("invalid_input")
        }
        fun check(value: Any?, depth: Int) {
            rejectUnless(depth <= 256, "input_too_large")
            when (value) {
                is JSONObject -> value.keys().forEach { check(value.get(it), depth + 1) }
                is JSONArray -> for (index in 0 until value.length()) check(value.get(index), depth + 1)
                is Number -> rejectUnless(value.toDouble().isFinite())
                is String, is Boolean, JSONObject.NULL -> Unit
                else -> throw SandboxRejection("invalid_input")
            }
        }
        rejectUnless(tables.keys().asSequence().all {
            it in setOf("global", "character", "chat", "message") && tables.opt(it) is JSONObject
        })
        check(tables, 0)
        val messageIndex = frame["messageIndex"]?.let { compatibilityInteger(it, 0) }
        SandboxDocument(id, html, selection, variables, messageIndex)
    }
}

internal fun compatibilityInteger(value: Any?, minimum: Long): Long {
    rejectUnless(value is Int || value is Long)
    return (value as Number).toLong().also { rejectUnless(it in minimum..9007199254740991L) }
}

// 文档开头允许空白与 HTML 注释；浏览器与酒馆助手同样接受注释位于 doctype 之前。
private const val documentPrelude = """(?:[ \t\n\r\u000C]+|<!--[\s\S]*?-->)*+"""
// 标签属性里的 > 不结束起始标签，桥不能插进作者的引号属性中。
private val completeStart = Regex("""^$documentPrelude(?:<!doctype\s+html\b[^>]*>\s*)?<html(?=[\t\n\r\u000C />])(?:[^<>"']++|"[^"]*"|'[^']*')*+>""", RegexOption.IGNORE_CASE)
internal val compatibilityDocumentEnd = Regex("</html\\s*>$", RegexOption.IGNORE_CASE)
private val bodyOrHead = Regex("<(?:head|body)(?:\\s[^<>]*)?>", RegexOption.IGNORE_CASE)
private val explicitHead = Regex("<head(?=[\\t\\n\\r\\u000C />])(?:[^<>\"']++|\"[^\"]*\"|'[^']*')*+>", RegexOption.IGNORE_CASE)

internal fun compatibilityHeadInsertionIndex(html: String): Int {
    val rootEnd = completeStart.find(html)?.range?.last?.plus(1) ?: return 0
    var cursor = rootEnd
    while (cursor < html.length) {
        if (html[cursor] in " \t\n\r\u000C") {
            cursor++
        } else if (html.startsWith("<!--", cursor)) {
            val end = html.indexOf("-->", cursor + 4)
            if (end < 0) break
            cursor = end + 3
        } else break
    }
    return explicitHead.matchAt(html, cursor)?.range?.last?.plus(1) ?: rootEnd
}
