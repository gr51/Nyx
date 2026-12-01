// 校验可信宿主下发的后台脚本清单，并生成与消息投影独立、按 mount 与 nonce 识别实例的同源后台文档。
package app.nyx.nyx.compatibility

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal class CompatibilityBackgroundScripts(input: Map<*, *>, scriptsEnabled: Boolean) {
    private class Script(val id: String, val bytes: ByteArray, val initialData: String)

    internal class Document(
        val id: String, val revision: Long, val url: String, val nonce: String,
        val bytes: ByteArray, val initialData: String, val mount: Long,
    ) {
        val bootstrapUrl = "$url/boot.mjs"
        val moduleUrl = "$url/source.mjs"
        val permit = AtomicBoolean(true)
        var documentServed = false
        var bootstrapServed = false
        var moduleServed = false
        private var terminal = false

        fun finishStartup(state: String): Boolean {
            if (terminal || !permit.get()) return false
            val reachedPhase = when (state) {
                "ready" -> moduleServed
                "failed" -> bootstrapServed
                "timeout" -> true // 文档请求也可能没有到达资源拦截器。
                else -> false
            }
            if (!reachedPhase) return false
            terminal = true
            // 失败立刻撤销读取，但保留身份直到卸载，确保宿主也清除旧的终态。
            if (state != "ready") permit.set(false)
            return true
        }

        fun identity() = mapOf("documentKind" to KIND, "id" to id, "revision" to revision, "documentUrl" to url, "mount" to mount)
        fun descriptor() = JSONObject(identity()).put("nonce", nonce)
        fun html() = "<!doctype html><meta charset='utf-8'><script type='module' src='$bootstrapUrl'></script>"
        fun csp() = "default-src 'none'; script-src $bootstrapUrl $moduleUrl; connect-src 'none'; " +
            "base-uri 'none'; form-action 'none'; frame-ancestors 'self'; navigate-to 'none'; " +
            "sandbox allow-scripts allow-same-origin; webrtc 'block'"
        fun bootstrap(origin: String) = """
            const parent = window.parent, send = parent.postMessage.bind(parent);
            const report = state => send({marker:'nyx-background-v1', nonce:${compatibilityQuote(nonce)}, mount:$mount, state}, ${compatibilityQuote(origin)});
            const freeze = value => {
              if (value !== null && typeof value === 'object') {
                Object.values(value).forEach(freeze); Object.freeze(value);
              }
              return value;
            };
            let state = 'ready';
            try {
              for (const key of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCIceGatherer',
                  'WebTransport', 'WebSocket', 'open', 'PaymentRequest', 'PresentationRequest']) {
                Object.defineProperty(window, key, {value:undefined, configurable:false, writable:false});
              }
              Object.defineProperty(window, '__nyxBackgroundInitialData', {
                value:freeze(JSON.parse(${compatibilityQuote(initialData)})), configurable:false, writable:false
              });
              await import(${compatibilityQuote(moduleUrl)});
            } catch (_) {
              state = 'failed';
            }
            report(state);
        """.trimIndent()
    }

    val requested = input.containsKey(PROTOCOL) || input.containsKey(REVISION)
    private val revision: Long
    private var scripts: List<Script>
    private var mountSerial = 0L
    // 由 CompatibilityResources 的同一门闩保护，避免拦截线程看到半发布的文档实例。
    private val documents = linkedMapOf<String, Document>()

    init {
        if (requested) {
            rejectUnless(scriptsEnabled && compatibilityInteger(input[PROTOCOL], 1) == VERSION.toLong())
            revision = compatibilityInteger(input[REVISION], 1).also { rejectUnless(it == 1L) }
            val entries = input["backgroundScripts"] as? List<*> ?: throw CompatibilityRejection("invalid_input")
            rejectUnless(entries.size <= MAX_SCRIPTS, "input_too_large")
            var sourceBytes = 0L
            var dataBytes = 0L
            val ids = mutableSetOf<String>()
            scripts = entries.map { raw ->
                val entry = raw as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
                rejectUnless(entry.keys == setOf("id", "content", "initialData"))
                val id = entry["id"] as? String ?: throw CompatibilityRejection("invalid_input")
                rejectUnless(CompatibilityResources.identifier.matches(id) && ids.add(id))
                val content = entry["content"] as? String ?: throw CompatibilityRejection("invalid_input")
                rejectUnless(content.length <= MAX_SCRIPT_BYTES, "input_too_large")
                val bytes = content.toByteArray(Charsets.UTF_8)
                sourceBytes += bytes.size
                rejectUnless(bytes.size <= MAX_SCRIPT_BYTES && sourceBytes <= MAX_TOTAL_SCRIPT_BYTES, "input_too_large")
                val data = entry["initialData"] as? Map<*, *> ?: throw CompatibilityRejection("invalid_input")
                val encoded = initialData(data)
                dataBytes += encoded.toByteArray(Charsets.UTF_8).size
                rejectUnless(dataBytes <= CompatibilityScriptProtocol.MAX_BYTES, "input_too_large")
                Script(id, bytes, encoded)
            }
        } else {
            revision = 0L
            scripts = emptyList()
        }
    }

    fun activate(origin: String): JSONArray {
        check(documents.isEmpty())
        val mount = ++mountSerial
        return JSONArray().apply {
            for (script in scripts) {
                val document = Document(script.id, revision, "$origin/background/${UUID.randomUUID()}",
                    UUID.randomUUID().toString(), script.bytes, script.initialData, mount)
                documents[document.id] = document
                put(document.descriptor())
            }
        }
    }

    fun descriptors() = JSONArray().apply {
        documents.values.forEach { put(it.descriptor()) }
    }

    fun resolve(url: String): Document? = documents.values.firstOrNull {
        it.permit.get() && (url == it.url || url == it.bootstrapUrl || url == it.moduleUrl)
    }

    fun status(id: String, revision: Long, url: String, nonce: String, mount: Long, state: String): Document? {
        val document = documents[id] ?: return null
        if (document.revision != revision || document.url != url || document.nonce != nonce || document.mount != mount) return null
        return document.takeIf { it.finishStartup(state) }
    }

    fun revoke() = documents.values.toList().also {
        documents.clear()
        it.forEach { document -> document.permit.set(false) }
    }

    fun close() {
        revoke()
        scripts = emptyList()
    }

    companion object {
        const val KIND = "background"
        const val PROTOCOL = "backgroundScriptProtocol"
        const val REVISION = "backgroundScriptsRevision"
        const val VERSION = 1
        private const val MAX_SCRIPTS = 32
        private const val MAX_SCRIPT_BYTES = 16 * 1024 * 1024
        private const val MAX_TOTAL_SCRIPT_BYTES = 32 * 1024 * 1024
        private val blockedKeys = setOf("__proto__", "prototype", "constructor")

        private fun initialData(data: Map<*, *>): String {
            var nodes = 0
            var textBytes = 0L
            fun text(value: String) {
                rejectUnless(value.length <= CompatibilityScriptProtocol.MAX_BYTES - textBytes, "input_too_large")
                textBytes += value.toByteArray(Charsets.UTF_8).size
                rejectUnless(textBytes <= CompatibilityScriptProtocol.MAX_BYTES, "input_too_large")
            }
            fun inspect(value: Any?, depth: Int) {
                rejectUnless(depth <= 24 && ++nodes <= 65536, "input_too_large")
                when (value) {
                    null, is Boolean -> Unit
                    is String -> text(value)
                    is Number -> rejectUnless(value.toDouble().isFinite())
                    is List<*> -> value.forEach { inspect(it, depth + 1) }
                    is Map<*, *> -> for ((key, child) in value) {
                        rejectUnless(key is String && key.length <= 4096 && key !in blockedKeys)
                        text(key as String)
                        inspect(child, depth + 1)
                    }
                    else -> throw CompatibilityRejection("invalid_input")
                }
            }
            inspect(data, 0)
            return CompatibilityScriptProtocol.encode(CompatibilityScriptProtocol.json(data))
        }
    }
}

// 宿主只接受当前 WindowProxy 的握手；不向后台帧提供消息卡片的 prompt 或业务桥。
internal val compatibilityBackgroundHost = """
  const backgroundSlots = new Map(), backgroundStartupTimeoutMs = 10000;
  const dropBackground = slot => {
    backgroundSlots.delete(slot.id);
    clearTimeout(slot.deadline);
    slot.frame.remove();
  };
  const clearBackground = () => {
    for (const slot of backgroundSlots.values()) dropBackground(slot);
  };
  const notifyBackground = (slot, reportedState) => {
    if (backgroundSlots.get(slot.id) !== slot || slot.ready) return;
    // 定时器和消息来自不同任务队列，迟到的回执不能抢在定时器前改变结果。
    const state = performance.now() >= slot.expiresAt ? 'timeout' : reportedState;
    const payload = {documentKind:'background', id:slot.id, revision:slot.revision,
      documentUrl:slot.url, nonce:slot.nonce, mount:slot.mount, state};
    if (window.prompt(initial.backgroundStatusPrompt + JSON.stringify(payload), '') !== 'accepted') {
      dropBackground(slot); return;
    }
    if (state === 'ready') { slot.ready = true; clearTimeout(slot.deadline); }
    else dropBackground(slot);
  };
  const backgroundMessage = event => {
    const data = event.data;
    if (event.origin !== surfaceOrigin || !data || data.marker !== 'nyx-background-v1' ||
        !Number.isSafeInteger(data.mount) ||
        (data.state !== 'ready' && data.state !== 'failed')) return;
    for (const slot of backgroundSlots.values()) {
      if (slot.frame.contentWindow === event.source && slot.nonce === data.nonce && slot.mount === data.mount) {
        notifyBackground(slot, data.state); break;
      }
    }
  };
  const setBackgroundFrames = args => {
    if (!initial.backgroundStatusPrompt || !Array.isArray(args.frames) || args.frames.length > 32) return false;
    clearBackground();
    for (const entry of args.frames) {
      const frame = document.createElement('iframe');
      frame.hidden = true;
      // 与卡帧一致：后台脚本可访问兼容父页，仍不能导航顶层、弹窗或提交表单。
      frame.setAttribute('sandbox', 'allow-scripts allow-same-origin');
      frame.setAttribute('referrerpolicy', 'no-referrer');
      frame.setAttribute('tabindex', '-1');
      frame.setAttribute('aria-hidden', 'true');
      const slot = {id:entry.id, revision:entry.revision, mount:entry.mount, url:entry.documentUrl,
        nonce:entry.nonce, frame, ready:false, expiresAt:performance.now() + backgroundStartupTimeoutMs};
      backgroundSlots.set(slot.id, slot);
      slot.deadline = setTimeout(() => notifyBackground(slot, 'timeout'), backgroundStartupTimeoutMs);
      frame.src = slot.url;
      shellRoot.appendChild(frame);
    }
    return true;
  };
  window.addEventListener('message', backgroundMessage);
""".trimIndent()
