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
        private val libraries: Map<String, ByteArray> = emptyMap(),
    ) {
        val bootstrapUrl = "$url/boot.mjs"
        val moduleUrl = "$url/source.mjs"
        val transportUrl = "$url/transport.mjs"
        val bridgeUrl = "$url/runtime.mjs"
        // 通道帧名与脚本外部 id 分开，不能与消息帧碰撞。
        val runtimeId = "background-" + url.substringAfterLast('/')
        fun matchesRequest(id: String, address: String, version: Long) =
            permit.get() && runtimeId == id && url == address && revision == version && bootstrapServed
        fun transport(scope: Map<String, Any>) =
            compatibilityScriptPrelude(null, url, libraryUrls, scope, backgroundScriptId = id)
        // 使用本后台文档的票据地址，库响应随该实例撤销，不借用消息帧的读取许可。
        private val libraryUrls = libraries.keys.associateWith { "$url/libraries/$it.mjs" }
        fun library(url: String): ByteArray? = libraryUrls.entries.firstOrNull { it.value == url }
            ?.key?.let(libraries::get)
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
        fun descriptor() = JSONObject(identity()).put("nonce", nonce).put("runtimeId", runtimeId)
        fun html() = "<!doctype html><meta charset='utf-8'><script type='module' src='$bootstrapUrl'></script>"
        fun csp(externalResourcesEnabled: Boolean): String {
            // 模块依赖和 fetch 共用本次会话的外链授权；实际请求仍由资源路由逐次校验。
            val localScripts = (listOf(bootstrapUrl, moduleUrl, transportUrl, bridgeUrl) + libraryUrls.values).joinToString(" ")
            val scripts = if (externalResourcesEnabled) "$localScripts https:" else localScripts
            val connect = if (externalResourcesEnabled) "https:" else "'none'"
            return "default-src 'none'; script-src $scripts; connect-src $connect; worker-src 'none'; " +
                "base-uri 'none'; form-action 'none'; frame-ancestors 'self'; navigate-to 'none'; " +
                "sandbox allow-scripts allow-same-origin allow-modals; webrtc 'block'"
        }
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
              // 只加载可信调用方提供的运行时；语义由插件脚本定义，平台只安装通用传输。
              const libraries = JSON.parse(${compatibilityQuote(JSONObject(libraryUrls).toString())});
              const loaded = Object.create(null);
              await Promise.all(Object.entries(libraries).map(async ([name, url]) => {
                loaded[name] = await import(url);
              }));
              Object.defineProperty(window, '__nyxPreloadedOfflineModules', {value:Object.freeze(loaded), configurable:true});
              await import(${compatibilityQuote(transportUrl)});
              await import(${compatibilityQuote(bridgeUrl)});
              await import(${compatibilityQuote(moduleUrl)});
            } catch (error) {
              // 保留启动失败的原因；原生宿主仅在调试构建输出截断正文，不输出作者脚本。
              console.error('Nyx background startup failed: ' + String(error));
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

    fun activate(origin: String, libraries: Map<String, ByteArray> = emptyMap()): JSONArray {
        check(documents.isEmpty())
        val mount = ++mountSerial
        return JSONArray().apply {
            for (script in scripts) {
                val document = Document(script.id, revision, "$origin/background/${UUID.randomUUID()}",
                    UUID.randomUUID().toString(), script.bytes, script.initialData, mount, libraries)
                documents[document.id] = document
                put(document.descriptor())
            }
        }
    }

    fun descriptors() = JSONArray().apply {
        documents.values.forEach { put(it.descriptor()) }
    }

    fun resolve(url: String): Document? = documents.values.firstOrNull {
        it.permit.get() && (url == it.url || url == it.bootstrapUrl || url == it.moduleUrl || url == it.transportUrl || url == it.bridgeUrl || it.library(url) != null)
    }

    fun requestDocument(id: String, url: String, revision: Long): Document? =
        documents.values.firstOrNull { it.matchesRequest(id, url, revision) }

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

// 宿主只接受当前后台 WindowProxy；通用请求同样由原生按独立文档租约校验。
internal val compatibilityBackgroundHost = """
  const backgroundSlots = new Map();
  // 获准的外链模块需要完成依赖图加载与资源预算排队，不能沿用纯本地启动期限。
  const backgroundStartupTimeoutMs = initial.externalResourcesEnabled ? 120000 : 10000;
  const dropBackground = slot => {
    scriptReject(slot, 'closed'); scriptPost(slot, {kind:'revoke'});
    backgroundSlots.delete(slot.runtimeId);
    clearTimeout(slot.deadline);
    slot.frame.remove();
  };
  const clearBackground = () => {
    for (const slot of backgroundSlots.values()) dropBackground(slot);
  };
  const notifyBackground = (slot, reportedState) => {
    if (backgroundSlots.get(slot.runtimeId) !== slot || slot.ready) return;
    // 定时器和消息来自不同任务队列，迟到的回执不能抢在定时器前改变结果。
    const state = performance.now() >= slot.expiresAt ? 'timeout' : reportedState;
    const payload = {documentKind:'background', id:slot.scriptId, revision:slot.revision,
      documentUrl:slot.url, nonce:slot.nonce, mount:slot.mount, state};
    if (window.prompt(initial.backgroundStatusPrompt + JSON.stringify(payload), '') !== 'accepted') {
      dropBackground(slot); return;
    }
    if (state === 'ready') {
      slot.ready = true; slot.transportReady = true; clearTimeout(slot.deadline);
      // 后台页无需先发 RPC 才能接收状态；启动确认后立即跟随当前权威快照。
      if (scriptState) scriptPost(slot, {kind:'state', state:scriptState});
    } else dropBackground(slot);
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
      frame.setAttribute('sandbox', 'allow-scripts allow-same-origin allow-modals');
      frame.setAttribute('referrerpolicy', 'no-referrer');
      frame.setAttribute('tabindex', '-1');
      frame.setAttribute('aria-hidden', 'true');
      const slot = {id:entry.runtimeId, scriptId:entry.id, runtimeId:entry.runtimeId, background:true,
        revision:entry.revision, mount:entry.mount, url:entry.documentUrl,
        nonce:entry.nonce, frame, ready:false, transportReady:false, expiresAt:performance.now() + backgroundStartupTimeoutMs};
      backgroundSlots.set(slot.runtimeId, slot);
      slot.deadline = setTimeout(() => notifyBackground(slot, 'timeout'), backgroundStartupTimeoutMs);
      frame.src = slot.url;
      shellRoot.appendChild(frame);
    }
    return true;
  };
  window.addEventListener('message', backgroundMessage);
""".trimIndent()
