// 校验可信宿主下发的后台脚本清单，并生成与消息投影独立、按 mount 与 nonce 识别实例的同源后台文档。
package app.nyx.nyx.sandbox

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal class SandboxBackgroundScripts(input: Map<*, *>, scriptsEnabled: Boolean) {
    private class Script(val id: String, val bytes: ByteArray, val initialData: String, val module: Boolean)

    internal class Document(
        val id: String, val revision: Long, val url: String, val nonce: String,
        val bytes: ByteArray, val initialData: String, val mount: Long,
        private val initialDataSource: SandboxInitialDataSource,
        private val libraries: Map<String, ByteArray> = emptyMap(),
        private val module: Boolean = false,
    ) {
        val bootstrapUrl = "$url/boot.mjs"
        val moduleUrl = "$url/source.mjs"
        val transportUrl = "$url/transport.mjs"
        val bridgeUrl = "$url/runtime.mjs"
        val dataUrl = "$url/data.mjs"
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
        fun dataModule() = initialDataSource.open()
        val permit = AtomicBoolean(true)
        var documentServed = false
        var bootstrapServed = false
        var dataServed = false
        var moduleServed = false
        private var terminal = false

        fun finishStartup(state: String): Boolean {
            if (terminal || !permit.get()) return false
            val reachedPhase = when (state) {
                "ready" -> moduleServed && bootstrapServed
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
            val localScripts = (listOf(bootstrapUrl, moduleUrl, transportUrl, bridgeUrl, dataUrl) + libraryUrls.values).joinToString(" ")
            val scripts = if (externalResourcesEnabled) "$localScripts 'unsafe-inline' 'unsafe-eval' https: blob:" else "$localScripts 'unsafe-inline'"
            val connect = if (externalResourcesEnabled) "https: wss: data: blob:" else "'none'"
            val media = if (externalResourcesEnabled) "https: data: blob:" else "data: blob:"
            val fonts = if (externalResourcesEnabled) "https: data: blob:" else "data:"
            val styles = if (externalResourcesEnabled) "'unsafe-inline' https: data: blob:" else "'unsafe-inline'"
            // 后台脚本自行构建状态栏等节点，内联样式与本地图片是运行时的常规输出。
            return "default-src 'none'; script-src $scripts; connect-src $connect; worker-src 'self' blob:; " +
                "style-src $styles; img-src $media; font-src $fonts; media-src $media; " +
                "base-uri 'none'; form-action 'none'; frame-ancestors 'self'; " +
                "sandbox allow-scripts allow-same-origin allow-modals allow-forms allow-popups"
        }
        fun bootstrap(origin: String) = """
            const parent = window.parent, send = parent.postMessage.bind(parent);
            const report = state => send({marker:'nyx-background-v1', nonce:${sandboxQuote(nonce)}, mount:$mount, state}, ${sandboxQuote(origin)});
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
                value:freeze(JSON.parse(${sandboxQuote(initialData)})), configurable:false, writable:false
              });
              // 优先复用同源父页已解析的 initialData 与离线库，减少多帧重复解析；未就绪或失败时回退本帧独立拉取。
              let reusedData = false;
              try {
                if (parent && parent.__nyxHostInitialDataReady) {
                  const ok = await Promise.race([
                    parent.__nyxHostInitialDataReady,
                    new Promise(r => setTimeout(() => r(false), 4000)),
                  ]);
                  if (ok && parent.__nyxSandboxInitialData !== undefined) {
                    Object.defineProperty(window, '__nyxSandboxInitialData', {
                      value: parent.__nyxSandboxInitialData, writable: false, configurable: false,
                    });
                    reusedData = true;
                  }
                }
              } catch (_) {}
              if (!reusedData) {
                // 初始化文件先于所有运行时模块完成加载；不把完整数据拼入 bootstrap。
                await import(${sandboxQuote(dataUrl)});
              }
              // 只加载可信调用方提供的运行时；语义由插件脚本定义，平台只安装通用传输。
              const libraries = JSON.parse(${sandboxQuote(JSONObject(libraryUrls).toString())});
              let shared = null;
              try {
                if (parent && parent.__nyxHostOfflineModulesReady) {
                  shared = await Promise.race([
                    parent.__nyxHostOfflineModulesReady,
                    new Promise(r => setTimeout(() => r(null), 4000)),
                  ]);
                }
              } catch (_) {}
              // jQuery 绑定当前帧的 window/document，在本帧独立加载；其余无状态库复用父页已解析模块。
              const loaded = Object.create(null);
              const missing = [];
              for (const [name, url] of Object.entries(libraries)) {
                if (name !== '$' && name !== 'jQuery' && shared && shared[name] !== undefined) {
                  loaded[name] = shared[name];
                } else {
                  missing.push([name, url]);
                }
              }
              if (missing.length > 0) {
                await Promise.all(missing.map(async ([name, url]) => {
                  loaded[name] = await import(url);
                }));
              }
              Object.freeze(loaded);
              Object.defineProperty(window, '__nyxPreloadedOfflineModules', {value:loaded, configurable:true});
              await import(${sandboxQuote(transportUrl)});
              await import(${sandboxQuote(bridgeUrl)});
              // 脚本类别由插件声明：ES 模块按模块加载，其余用经典脚本保留非严格模式语义。
              await new Promise((resolve, reject) => {
                const script = document.createElement('script');
                if ($module) script.type = 'module';
                script.src = ${sandboxQuote(moduleUrl)};
                script.onload = () => resolve();
                script.onerror = () => reject(new Error('background script load failed'));
                document.head.appendChild(script);
              });
            } catch (error) {
              // 保留启动失败的原因；原生宿主仅在调试构建输出截断正文，不输出作者脚本。
              console.error('Nyx background startup failed: ' + String(error));
              state = 'failed';
            }
            report(state);
        """.trimIndent()
    }

    val requested = input.containsKey(PROTOCOL) || input.containsKey(REVISION)
    val hasScripts get() = scripts.isNotEmpty()
    private val revision: Long
    private var scripts: List<Script>
    private var mountSerial = 0L
    // 由 SandboxResources 的同一门闩保护，避免拦截线程看到半发布的文档实例。
    private val documents = linkedMapOf<String, Document>()

    init {
        if (requested) {
            rejectUnless(scriptsEnabled && compatibilityInteger(input[PROTOCOL], 1) == VERSION.toLong())
            revision = compatibilityInteger(input[REVISION], 1).also { rejectUnless(it == 1L) }
            val entries = input["backgroundScripts"] as? List<*> ?: throw SandboxRejection("invalid_input")
            val ids = mutableSetOf<String>()
            scripts = entries.map { raw ->
                val entry = raw as? Map<*, *> ?: throw SandboxRejection("invalid_input")
                rejectUnless(entry.keys.all { it in setOf("id", "content", "initialData", "module") })
                val id = entry["id"] as? String ?: throw SandboxRejection("invalid_input")
                rejectUnless(SandboxResources.identifier.matches(id) && ids.add(id))
                val content = entry["content"] as? String ?: throw SandboxRejection("invalid_input")
                val bytes = content.toByteArray(Charsets.UTF_8)
                val data = entry["initialData"] as? Map<*, *> ?: throw SandboxRejection("invalid_input")
                val encoded = initialData(data)
                Script(id, bytes, encoded, entry["module"] == true)
            }
        } else {
            revision = 0L
            scripts = emptyList()
        }
    }

    fun activate(
        origin: String,
        libraries: Map<String, ByteArray> = emptyMap(),
        initialDataSource: SandboxInitialDataSource,
    ): JSONArray {
        check(documents.isEmpty())
        val mount = ++mountSerial
        return JSONArray().apply {
            for (script in scripts) {
                val document = Document(script.id, revision, "$origin/background/${UUID.randomUUID()}",
                    UUID.randomUUID().toString(), script.bytes, script.initialData, mount, initialDataSource, libraries, script.module)
                documents[document.id] = document
                put(document.descriptor())
            }
        }
    }

    fun descriptors() = JSONArray().apply {
        documents.values.forEach { put(it.descriptor()) }
    }

    fun resolve(url: String): Document? = documents.values.firstOrNull {
        it.permit.get() && (url == it.url || url == it.bootstrapUrl || url == it.moduleUrl ||
            url == it.transportUrl || url == it.bridgeUrl || url == it.dataUrl || it.library(url) != null)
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
        private val blockedKeys = setOf("__proto__", "prototype", "constructor")

        private fun initialData(data: Map<*, *>): String {
            fun inspect(value: Any?, depth: Int) {
                rejectUnless(depth <= 256, "input_too_large")
                when (value) {
                    null, is Boolean, is String -> Unit
                    is Number -> rejectUnless(value.toDouble().isFinite())
                    is List<*> -> value.forEach { inspect(it, depth + 1) }
                    is Map<*, *> -> for ((key, child) in value) {
                        rejectUnless(key is String && key !in blockedKeys)
                        inspect(child, depth + 1)
                    }
                    else -> throw SandboxRejection("invalid_input")
                }
            }
            inspect(data, 0)
            return SandboxScriptProtocol.encode(SandboxScriptProtocol.json(data))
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
    if (typeof checkPendingInitialSync === 'function') checkPendingInitialSync();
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
    if (!initial.backgroundStatusPrompt || !Array.isArray(args.frames)) return false;
    clearBackground();
    for (const entry of args.frames) {
      const frame = document.createElement('iframe');
      frame.hidden = true;
      // 与卡帧一致：后台脚本可访问兼容父页，表单与弹窗按酒馆运行时的常规能力放行。
      frame.setAttribute('sandbox', 'allow-scripts allow-same-origin allow-modals allow-forms');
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
    if (typeof onBackgroundFramesSet === 'function') onBackgroundFramesSet(args.frames.length);
    return true;
  };
  window.addEventListener('message', backgroundMessage);
""".trimIndent()
