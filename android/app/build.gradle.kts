// 配置 Android 应用模块的 Flutter 插件、标识、SDK、编译目标与构建类型。
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // Flutter 插件在 Android 与 Kotlin 插件之后应用。
    id("dev.flutter.flutter-gradle-plugin")
}

dependencies {
    // WebHost 目标 API 需要 AndroidX WebKit ProfileStore / WebMessageListener 能力。
    implementation("androidx.webkit:webkit:1.15.0")
    testImplementation("junit:junit:4.13.2")
}

android {
    namespace = "app.nyx.nyx"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.nyx.nyx"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// 编译并直接运行已有 object.main 检查，不经过 JUnit、Flutter 编译或 APK 打包。
val kotlinJvmCheckCompiler by configurations.creating {
    isCanBeConsumed = false
    isCanBeResolved = true
}
val kotlinJvmCheckRuntime by configurations.creating {
    isCanBeConsumed = false
    isCanBeResolved = true
}
val kotlinJvmCheckAars by configurations.creating {
    isCanBeConsumed = false
    isCanBeResolved = true
    isTransitive = false
}

dependencies {
    kotlinJvmCheckCompiler("org.jetbrains.kotlin:kotlin-compiler-embeddable:2.4.20")
    kotlinJvmCheckRuntime("org.jetbrains.kotlin:kotlin-stdlib:2.4.20")
    // WebKit 1.15.0 的 API 元数据声明的传递注解依赖。
    kotlinJvmCheckRuntime("org.jspecify:jspecify:1.0.0")
    kotlinJvmCheckRuntime("org.robolectric:android-all:15-robolectric-12650502")
    kotlinJvmCheckAars("androidx.webkit:webkit:1.15.0@aar")
    // WebKit 的 WebResourceResponse 转换依赖 AndroidX Core 的 Pair。
    kotlinJvmCheckAars("androidx.core:core:1.1.0@aar")
}

val kotlinJvmCheckOutput = layout.buildDirectory.dir("kotlinJvmChecks")
val kotlinJvmCheckAarDirectory = kotlinJvmCheckOutput.map { it.dir("aar-libs") }
val extractKotlinJvmCheckAars by tasks.registering(Sync::class) {
    for (artifact in listOf("webkit", "core")) {
        from({ zipTree(kotlinJvmCheckAars.files.single { it.name.startsWith("$artifact-") }) }) {
            include("classes.jar")
            rename { "$artifact.jar" }
        }
    }
    into(kotlinJvmCheckAarDirectory)
}
val kotlinJvmCheckClasspath = files(
    kotlinJvmCheckRuntime,
    fileTree(kotlinJvmCheckAarDirectory) { include("*.jar") },
).builtBy(extractKotlinJvmCheckAars)
val kotlinJvmCheckMains = listOf(
    "app.nyx.nyx.plugins.PluginAssetPolicyTest",
    "app.nyx.nyx.compatibility.CompatibilityScriptRequestLeasesTest",
    "app.nyx.nyx.compatibility.CompatibilityLeaseAdversarialTest",
    "app.nyx.nyx.compatibility.CompatibilityWebViewLifecycleTest",
    "app.nyx.nyx.compatibility.CompatibilityScriptAssetsResourceTest",
)
// 14 个自有生产依赖源码 + 五个独立 JVM 检查入口。
val kotlinJvmCheckSources = files(
    listOf(
        "plugins/PluginAssetPolicy.kt",
        "compatibility/CompatibilityBackgroundScripts.kt",
        "compatibility/CompatibilityBootstrap.kt",
        "compatibility/CompatibilityCardActions.kt",
        "compatibility/CompatibilityDocuments.kt",
        "compatibility/CompatibilityResources.kt",
        "compatibility/CompatibilityScriptHost.kt",
        "compatibility/CompatibilityScriptDocument.kt",
        "compatibility/CompatibilityMethodCatalog.kt",
        "compatibility/CompatibilityScriptProtocol.kt",
        "compatibility/CompatibilityScriptRequestLeases.kt",
        "compatibility/CompatibilityWebViewLifecycle.kt",
        "webview/NyxWebAssetRouter.kt",
        "webview/NyxWebResourceCache.kt",
    ).map { "src/main/kotlin/app/nyx/nyx/$it" },
    kotlinJvmCheckMains.map { "src/test/kotlin/${it.replace('.', '/')}.kt" },
)
val kotlinJvmCheckClasses = kotlinJvmCheckOutput.map { it.dir("classes") }
val compileKotlinJvmChecks by tasks.registering(JavaExec::class) {
    group = "verification"
    description = "Compile the existing Kotlin JVM checks and their production dependencies."
    dependsOn(extractKotlinJvmCheckAars)
    classpath = kotlinJvmCheckCompiler
    mainClass.set("org.jetbrains.kotlin.cli.jvm.K2JVMCompiler")
    inputs.files(kotlinJvmCheckSources)
    inputs.files(kotlinJvmCheckClasspath)
    outputs.dir(kotlinJvmCheckClasses)
    doFirst {
        val destination = kotlinJvmCheckClasses.get().asFile
        destination.deleteRecursively()
        destination.mkdirs()
        setArgs(listOf(
            "-no-stdlib", "-no-reflect", "-jvm-target", "17",
            "-classpath", kotlinJvmCheckClasspath.asPath,
            "-d", destination.absolutePath,
        ) + kotlinJvmCheckSources.files.sortedBy { it.path }.map { it.absolutePath })
    }
}
val kotlinJvmCheckExecutions = kotlinJvmCheckMains.map { mainClassName ->
    tasks.register<JavaExec>("run${mainClassName.substringAfterLast('.')}") {
        group = "verification"
        description = "Run existing JVM main $mainClassName."
        dependsOn(compileKotlinJvmChecks)
        classpath = files(kotlinJvmCheckClasses, kotlinJvmCheckClasspath)
        mainClass.set(mainClassName)
        doFirst { logger.lifecycle("RUN $mainClassName") }
        doLast { logger.lifecycle("PASS $mainClassName") }
    }
}
tasks.register("runKotlinJvmChecks") {
    group = "verification"
    description = "Compile and run the existing compatibility Kotlin JVM main checks."
    dependsOn(kotlinJvmCheckExecutions)
}
