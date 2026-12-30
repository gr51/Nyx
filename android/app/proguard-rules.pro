# 保留 Flutter 引擎、Pigeon 通道、WebView 沙箱与安全存储所需的反射与 JNI 符号。
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }

# Pigeon 生成的平台通道模型与 Codec
-keep class app.nyx.nyx.webview.** { *; }
-keep class app.nyx.nyx.documents.** { *; }
-keep class app.nyx.nyx.sandbox.** { *; }
-keep class app.nyx.nyx.plugins.** { *; }

# AndroidX WebKit / WebView
-keep class androidx.webkit.** { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# flutter_secure_storage / Tink 加密组件
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**

# Flutter 延迟组件可选 Play Core 依赖（未启用 deferred components 时忽略）
-dontwarn com.google.android.play.core.**

# sqlite3 / native 库
-keep class org.sqlite.** { *; }
-dontwarn org.sqlite.**
