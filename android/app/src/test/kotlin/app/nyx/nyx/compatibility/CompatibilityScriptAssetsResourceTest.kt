// 通过真实资源拦截入口验证脚本响应、静态隔离、恶意地址和撤销；需要 Android WebKit 类。
package app.nyx.nyx.compatibility

import android.net.Uri
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import java.io.IOException

internal object CompatibilityScriptAssetsResourceTest {
    private const val SOURCE = "globalThis.nyxOfflineFixture = 7;\n"
    private const val DIGEST = "92547ff2e8faa79e6ed0032137585ee1f7cfb92f559e725399327a109b5cab4a"
    private const val ALIAS = "https://cdn.example/pkg@1.0.0/fixture.js"
    private const val NAME = "nyx/fixture-v1.js"
    private const val URL = "${CompatibilityResources.SCRIPT_ORIGIN}/assets/$NAME"
    private const val SCRIPT = "text/javascript"
    private val frames = listOf(
        mapOf("id" to "fake-frame", "document" to "<html><body><script src='$ALIAS'></script></body></html>"),
    )

    @JvmStatic
    fun main(args: Array<String>) = runAll()

    fun runAll() {
        servesOnlyRegisteredScriptRequests()
        staticModeDoesNotReceiveScripts()
        malformedManifestsAreRejected()
        revocationsAbortOutstandingBodies()
        backgroundPolicyFollowsSessionAuthorization()
        backgroundLibrariesAreScopedAndRevoked()
        documentBridgeIsAlwaysClassic()
    }

    private fun entry() = mapOf(
        "name" to NAME,
        "mime" to SCRIPT,
        "version" to "1.0.0",
        "licenseId" to "LicenseRef-Nyx-Fixture",
        "sha256" to DIGEST,
        "bytes" to SOURCE.toByteArray(),
        "aliases" to listOf(ALIAS),
    )

    private fun input(
        scriptsEnabled: Boolean = true,
        entries: List<Map<String, Any>>? = if (scriptsEnabled) listOf(entry()) else null,
    ): Map<String, Any> = buildMap {
        put("sessionId", "fake-session")
        put("epoch", 0)
        put("generation", 1)
        put("frames", frames)
        put("files", mapOf("character/fake.png" to byteArrayOf(1, 2)))
        put("aliases", emptyMap<String, String>())
        if (scriptsEnabled) {
            put("scriptsEnabled", true)
            put("bridgeScript", "/* self-authored test bridge */")
        }
        if (entries != null) put("scriptAssets", entries)
    }

    private fun resources(
        input: Map<String, Any>,
        transport: String = "web-message",
    ): CompatibilityResources = CompatibilityResources(
        input = input,
        surfaceMount = 1,
        isScopeCurrent = { sessionId, epoch, generation ->
            sessionId == input["sessionId"] &&
                epoch == (input["epoch"] as Number).toLong() &&
                generation == (input["generation"] as Number).toLong()
        },
    ).also { it.setNativeTransport(transport, 1) }

    private fun CompatibilityResources.request(
        address: String,
        mainFrame: Boolean = false,
        verb: String = "GET",
        destination: String? = null,
        redirected: Boolean = false,
    ): WebResourceResponse = serve(object : WebResourceRequest {
        override fun getUrl(): Uri = Uri.parse(address)
        override fun isForMainFrame() = mainFrame
        override fun isRedirect() = redirected
        override fun hasGesture() = false
        override fun getMethod() = verb
        override fun getRequestHeaders() = mutableMapOf<String, String>().apply {
            if (destination != null) put("sec-fetch-dest", destination)
        }
    })

    private fun CompatibilityResources.openFrame(): WebResourceResponse =
        request(checkNotNull(frameUrl("fake-frame"))).also { check(it.statusCode == 200) }

    private fun WebResourceResponse.policy() = responseHeaders.getValue("Content-Security-Policy")

    private fun servesOnlyRegisteredScriptRequests() {
        val original = entry()
        val resources = resources(input(entries = listOf(original)))
        (original["bytes"] as ByteArray).fill(0)
        check(resources.request(ALIAS).statusCode == 403)
        val host = resources.request(resources.page, mainFrame = true)
        check(host.statusCode == 200 && ALIAS !in host.policy())
        val document = resources.openFrame()
        val policy = document.policy()
        check("script-src 'unsafe-inline' $URL $ALIAS;" in policy)
        check("script-src-elem 'unsafe-inline' $URL $ALIAS;" in policy)
        check("connect-src 'none'" in policy && "frame-src 'none'" in policy)
        // 脚本帧仅增加 alert/confirm/prompt 所需的 modals，仍不授予导航、弹窗、表单或下载。
        val sandbox = policy.split(';').single { it.trim().startsWith("sandbox ") }
            .trim().split(' ').drop(1).toSet()
        check("navigate-to 'none'" in policy)
        check(sandbox == setOf("allow-scripts", "allow-same-origin", "allow-modals"))
        check("allow-top-navigation" !in policy && "allow-popups" !in policy && "allow-forms" !in policy)
        check("camera=()" in document.responseHeaders.getValue("Permissions-Policy"))
        for (address in listOf(URL, ALIAS)) {
            val response = resources.request(address, destination = "script")
            check(response.statusCode == 200 && response.mimeType == SCRIPT)
            check(response.responseHeaders["Cache-Control"] == "no-store")
            check(response.responseHeaders["X-Content-Type-Options"] == "nosniff")
            check(response.data.bufferedReader().use { it.readText() } == SOURCE)
            check(resources.request(address, mainFrame = true).statusCode == 403)
            check(resources.request(address, verb = "POST").statusCode == 403)
            check(resources.request(address, redirected = true).statusCode == 403)
            check(resources.request(address, destination = "image").statusCode == 403)
            check(resources.request(address, destination = "empty").statusCode == 403)
            check(!resources.allowFrameNavigation(address))
        }
        for (address in listOf(
            "$URL/", "$URL?x=1", "$URL#x", "$ALIAS.map", "$ALIAS/",
            "https://cdn.example/pkg@1.0.0/other.js",
            "https://cdn.example/pkg@1.0.0/%66ixture.js",
            "https://cdn.example/pkg@1.0.0/../pkg@1.0.0/fixture.js",
            "https://cdn.example.evil.example/pkg@1.0.0/fixture.js",
            "file:///fixture.js", "https://cdn.example/%2e%2e/fixture.js",
            "${resources.origin}/assets/$NAME",
        )) check(resources.request(address).statusCode == 403) { "Unexpected response for $address" }
        check(resources.request("${CompatibilityResources.ASSET_ORIGIN}/assets/character/fake.png").mimeType == "image/png")
        resources.close()
    }

    private fun staticModeDoesNotReceiveScripts() {
        val resources = resources(input(scriptsEnabled = false))
        val policy = resources.openFrame().policy()
        check("script-src 'none'; script-src-elem 'none';" in policy && ALIAS !in policy)
        check(resources.request(ALIAS).statusCode == 403)
        check(resources.request(URL).statusCode == 403)
        rejects(input(scriptsEnabled = false, entries = listOf(entry())))
        rejects(input(scriptsEnabled = false, entries = emptyList()))
        rejects(input() + ("files" to mapOf("character/fake.js" to SOURCE.toByteArray())))
        val unregistered = resources(input(entries = null))
        unregistered.openFrame()
        check(unregistered.request(ALIAS).statusCode == 403)
        check(unregistered.request(URL).statusCode == 403)
    }

    private fun malformedManifestsAreRejected() {
        val valid = entry()
        for (change in listOf(
            "name" to "../fixture.js",
            "name" to "pkg/../fixture.js",
            "mime" to "application/javascript",
            "version" to "",
            "licenseId" to "invalid whitespace",
            "sha256" to DIGEST.uppercase(),
            "sha256" to "0".repeat(64),
            "bytes" to "$SOURCE ".toByteArray(),
            "bytes" to emptyList<Int>(),
            "vendor" to "unexpected field",
        )) rejects(input(entries = listOf(valid + change)))
        for (alias in listOf(
            "https://*.example/f.js", "https://cdn.example/a/",
            "https://cdn.example/a/../f.js", "https://cdn.example/%2e%2e/f.js",
            "https://cdn.example/f.js?x=1", "https://cdn.example/f.js#x", "https://CDN.example/f.js",
            "https://cdn.example:443/f.js", "https://user@cdn.example/f.js", "file:///f.js", URL,
        )) rejects(input(entries = listOf(valid + ("aliases" to listOf(alias)))))
        rejects(input(entries = listOf(valid, valid)))
        rejects(input(entries = listOf(valid, valid + ("name" to "another.js"))))
        rejects(input() + ("aliases" to mapOf(ALIAS to "character/fake.png")))
        rejects(input() + ("aliases" to mapOf(URL to "character/fake.png")))
        rejects(input() + ("aliases" to mapOf(
            "https://NYX-COMPAT-SCRIPTS.INVALID/assets/$NAME" to "character/fake.png",
        )))
        rejects(input(entries = listOf(valid + ("bytes" to ByteArray(524289)))), "input_too_large")
        rejects(input(entries = List(17) { valid }), "input_too_large")
        rejects(
            input(entries = listOf(valid + ("aliases" to List(33) { "https://cdn.example/$it.js" }))),
            "input_too_large",
        )
    }

    private fun revocationsAbortOutstandingBodies() {
        val resources = resources(input())
        resources.openFrame()
        val stream = resources.request(ALIAS).data
        check(stream.read() == SOURCE.first().code)
        resources.revokeFrame("fake-frame")
        check(runCatching { stream.read() }.exceptionOrNull() is IOException)
        check(resources.request(ALIAS).statusCode == 403)

        resources.rebuildFrame("fake-frame")
        check(resources.request(ALIAS).statusCode == 403)
        resources.openFrame()
        val beforeProjection = resources.request(URL).data
        resources.replace(frames, 2)
        check(runCatching { beforeProjection.read() }.exceptionOrNull() is IOException)
        val beforeClose = resources.request(URL).data
        check(beforeClose.read() == SOURCE.first().code)
        resources.close()
        check(runCatching { beforeClose.read(ByteArray(8)) }.exceptionOrNull() is IOException)
        check(resources.request(URL).statusCode == 403)
        check(resources.request(ALIAS).statusCode == 403)
    }

    private fun backgroundPolicyFollowsSessionAuthorization() {
        val manifest = mapOf(
            CompatibilityBackgroundScripts.PROTOCOL to 1,
            CompatibilityBackgroundScripts.REVISION to 1,
            "backgroundScripts" to listOf(mapOf(
                "id" to "fake-background",
                "content" to "export const loaded = true;",
                "initialData" to emptyMap<String, Any>(),
            )),
        )
        for (authorized in listOf(false, true)) {
            val resource = resources(input() + manifest + ("externalResourcesEnabled" to authorized))
            val descriptor = resource.activateBackground().getJSONObject(0)
            val url = descriptor.getString("documentUrl")
            for (response in listOf(
                resource.request(url, destination = "iframe"),
                resource.request("$url/boot.mjs", destination = "script"),
                resource.request("$url/source.mjs", destination = "script"),
            )) {
                check(response.statusCode == 200)
                val policy = response.policy()
                val scripts = policy.split(';').single { it.trim().startsWith("script-src ") }.trim()
                val connect = policy.split(';').single { it.trim().startsWith("connect-src ") }.trim()
                check(scripts.split(' ').contains("https:") == authorized)
                check(connect == if (authorized) "connect-src https:" else "connect-src 'none'")
                check("worker-src 'none'" in policy && "navigate-to 'none'" in policy)
                response.data.close()
            }
            resource.close()
        }
    }

    private fun backgroundLibrariesAreScopedAndRevoked() {
        val background = CompatibilityBackgroundScripts(mapOf(
            CompatibilityBackgroundScripts.PROTOCOL to 1,
            CompatibilityBackgroundScripts.REVISION to 1,
            "backgroundScripts" to listOf(mapOf(
                "id" to "fake-background", "content" to "globalThis.fixture = true;",
                "initialData" to emptyMap<String, Any>(),
            )),
        ), scriptsEnabled = true)
        val origin = "https://background-fixture.invalid"
        val libraries = mapOf("z" to SOURCE.toByteArray())
        val url = background.activate(origin, libraries).getJSONObject(0).getString("documentUrl")
        val document = checkNotNull(background.resolve(url))
        val libraryUrl = "$url/libraries/z.mjs"
        check(background.resolve(libraryUrl) === document)
        check(document.library(libraryUrl)?.contentEquals(SOURCE.toByteArray()) == true)
        check(background.resolve("$url/libraries/unregistered.mjs") == null)
        check(libraryUrl in document.csp(false))
        check("script-src 'unsafe-inline'" !in document.csp(false))
        val bootstrap = document.bootstrap(origin)
        check(bootstrap.indexOf("await Promise.all") < bootstrap.lastIndexOf("await import("))
        check("bridgeScript" !in bootstrap && "window.prompt" !in bootstrap)
        background.revoke()
        check(!document.permit.get() && background.resolve(libraryUrl) == null)
        val nextUrl = background.activate(origin, libraries).getJSONObject(0).getString("documentUrl")
        check(nextUrl != url && background.resolve(libraryUrl) == null)
        check(background.resolve("$nextUrl/libraries/z.mjs") != null)
        background.close()
        check(background.resolve("$nextUrl/libraries/z.mjs") == null)
    }

    private fun documentBridgeIsAlwaysClassic() {
        val bridge = """
            (() => {
              const fixture = `
            importRawCharacter is only a template string
              `;
              window.fixture = fixture;
            })();
        """.trimIndent()
        val html = "<html><head><script>window.author = window.fixture;</script></head><body></body></html>"
        val resource = resources(input() + ("bridgeScript" to bridge) +
            ("frames" to listOf(mapOf("id" to "fake-frame", "document" to html))))
        val output = resource.openFrame().data.bufferedReader().use { it.readText() }
        val author = output.indexOf("<script>window.author")
        check(author > 0)
        val prefix = output.substring(0, author)
        check("importRawCharacter is only a template string" in prefix)
        check("s.type='module'" !in prefix)
        check("type='module'" !in prefix)
        resource.close()
    }

    private fun rejects(input: Map<String, Any>, code: String = "invalid_input") {
        val failure = runCatching { resources(input) }.exceptionOrNull()
        check(failure is CompatibilityRejection && failure.code == code)
    }
}
