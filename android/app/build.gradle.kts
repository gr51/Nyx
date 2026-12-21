// 配置 Android 应用模块的 Flutter 插件、标识、SDK、编译目标与发布构建类型。
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // Flutter 插件在 Android 与 Kotlin 插件之后应用。
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.isFile
if (hasReleaseKeystore) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

dependencies {
    // WebHost 目标 API 需要 AndroidX WebKit ProfileStore / WebMessageListener 能力。
    implementation("androidx.webkit:webkit:1.15.0")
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
        applicationId = "app.nyx.nyx"
        // 沙箱与本地插件运行时强依赖 Android API 26+（WebViewClient / WebKit ProfileStore）。
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (!project.hasProperty("split-per-abi")) {
            ndk {
                abiFilters += listOf("arm64-v8a", "x86_64")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("../../native/quickjs_ng/CMakeLists.txt")
        }
    }

    packaging {
        jniLibs {
            // 压缩原生 .so 以显著减小 APK 体积。
            useLegacyPackaging = true
            // 离线语音引擎仅保留主流 64 位真机架构（arm64-v8a），避免其他 ABI 冗余体积。
            excludes += listOf(
                "lib/armeabi-v7a/libsherpa-onnx*.so",
                "lib/armeabi-v7a/libonnxruntime*.so",
                "lib/x86/libsherpa-onnx*.so",
                "lib/x86/libonnxruntime*.so",
                "lib/x86_64/libsherpa-onnx*.so",
                "lib/x86_64/libonnxruntime*.so",
            )
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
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
