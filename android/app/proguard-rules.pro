# ===== 轻遇 release 混淆规则（参考 Omini） =====
-ignorewarnings
-dontwarn javax.annotation.**
-dontwarn org.jetbrains.annotations.**
-dontwarn kotlinx.**
-dontwarn androidx.media3.**

# Flutter 引擎 / 嵌入层（引擎通过 JNI 按类名查找，禁止混淆）
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }

# 百度移动统计 SDK（内部有反射/回调）
-keep class com.baidu.mobstat.** { *; }
-dontwarn com.baidu.mobstat.**

# StringFog：生成的加解密入口 + 运行时库
-keep class com.github.megatronking.stringfog.** { *; }
-keep class xdc.sohoad.StringFog { *; }

# 本应用的原生插件与入口（Flutter 通过 MethodChannel / 类名注册）
-keep class xdc.sohoad.xx.qingyu.MainActivity { *; }
-keep class xdc.sohoad.xx.qingyu.douyin.** { *; }
-keep class xdc.sohoad.xx.qingyu.player.** { *; }
-keep class xdc.sohoad.xx.qingyu.stat.** { *; }

# WebView 的 @JavascriptInterface 方法
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Kotlin 协程/元数据
-keep class kotlin.Metadata { *; }
-dontwarn kotlin.**
