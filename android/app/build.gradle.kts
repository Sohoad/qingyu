import com.github.megatronking.stringfog.plugin.StringFogExtension
import com.github.megatronking.stringfog.plugin.StringFogMode
import java.io.FileInputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.Properties

buildscript {
    repositories {
        // StringFog 5.3.0 已随仓库自带（android/stringfog-repo），不依赖外部网络也能构建。
        maven { url = uri("../stringfog-repo") }
        mavenLocal()
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.github.megatronking.stringfog:gradle-plugin:5.3.0")
        classpath("com.github.megatronking.stringfog:xor:5.3.0")
    }
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 与 Omini 同款：发布版启用 StringFog 字符串加密（bytes 模式，xor 实现）。
apply(plugin = "stringfog")
configure<StringFogExtension> {
    packageName = "xdc.sohoad"
    implementation = "com.github.megatronking.stringfog.xor.MultiStringFogImpl"
    enable = true
    fogPackages = arrayOf("xdc.sohoad")
    mode = StringFogMode.bytes
}

// 与 Omini 同款签名：口令放 android/keystore.properties（已 gitignore），缺文件时不启用发布签名。
val ksFile = rootProject.file("keystore.properties")
val ksProps = Properties()
if (ksFile.exists()) {
    FileInputStream(ksFile).use { ksProps.load(it) }
}
fun prop(name: String): String = (ksProps.getProperty(name) ?: "").trim()
val hasReleaseKey = ksFile.exists() &&
    prop("storeFile").isNotEmpty() &&
    prop("storePassword").isNotEmpty() &&
    prop("keyAlias").isNotEmpty()

android {
    namespace = "xdc.sohoad.xx.qingyu"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    val autoVersionCode = System.currentTimeMillis().toString().take(5).toInt()
    val autoVersionName = SimpleDateFormat("yy.MM.dd-HHmm", Locale.getDefault()).format(Date())

    defaultConfig {
        applicationId = "xdc.sohoad.xx.qingyu"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // 与 Omini 同款自动版本号：versionCode 取时间戳前 5 位；versionName 精确到分钟 yy.MM.dd-HHmm。
        versionCode = autoVersionCode
        versionName = autoVersionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = rootProject.file(prop("storeFile"))
                storePassword = prop("storePassword")
                keyAlias = prop("keyAlias")
                keyPassword = prop("keyPassword").ifEmpty { prop("storePassword") }
            }
        }
    }

    buildTypes {
        release {
            // Omini 同款：发布版开启混淆 + 资源压缩 + StringFog 字符串加密。
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // 有 keystore.properties → release 签名；否则 -PuseDebugSign → debug 签名；都没有则不出签名包（产物仅检查用）。
            when {
                hasReleaseKey -> signingConfig = signingConfigs.getByName("release")
                project.hasProperty("useDebugSign") ->
                    signingConfig = signingConfigs.getByName("debug")
            }
        }
    }

    androidComponents {
        onVariants(selector().all()) { variant ->
            variant.outputs.forEach { output ->
                // 产物名参考 Omini：qingyu-v<版本名>_<构建类型>_<版本号>.apk
                output.outputFileName.set("qingyu-v${autoVersionName}_${variant.buildType}_${autoVersionCode}.apk")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        // 关闭 indy 字符串拼接（StringFog 只改 const-string，indy 拼接会绕过加密）；同 Omini。
        freeCompilerArgs.add("-Xstring-concat=inline")
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-ui:1.4.1")
    // 百度移动统计 SDK（本地 jar：Baidu_Mtj_android_4.0.11.1）
    implementation(files("libs/Baidu_Mtj_android_4.0.11.1.jar"))
    // StringFog xor 加解密实现（运行时解密 StringFog 加密后的字符串）
    implementation("com.github.megatronking.stringfog:xor:5.3.0")
}
