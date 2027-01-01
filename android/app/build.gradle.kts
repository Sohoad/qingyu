import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 与 HyperOSToolkit 同款签名：key/key0，口令写在 android/local.properties 的 hrt.* 里。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("local.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "xdc.sohoad.xx.qingyu"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "xdc.sohoad.xx.qingyu"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        // 版本号与 HyperOSToolkit 同款：versionCode 用 Unix 秒，versionName 语义化版本。
        versionCode = (System.currentTimeMillis() / 1000).toInt()
        versionName = "1.0.0"
    }

    signingConfigs {
        create("release") {
            storeFile = rootProject.file(keystoreProperties.getProperty("hrt.storeFile") ?: "key/key0")
            storePassword = keystoreProperties.getProperty("hrt.storePassword")
            keyAlias = keystoreProperties.getProperty("hrt.keyAlias") ?: "key0"
            keyPassword = keystoreProperties.getProperty("hrt.keyPassword")
        }
    }

    buildTypes {
        release {
            // 本地有 key/key0 就用同款 release 签名；CI 没放密钥时退回 debug 签名，保证能出包。
            val ksFile = rootProject.file(keystoreProperties.getProperty("hrt.storeFile") ?: "key/key0")
            signingConfig = if (ksFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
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

dependencies {
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    // 百度移动统计 SDK（本地 jar：Baidu_Mtj_android_4.0.11.1）
    implementation(files("libs/Baidu_Mtj_android_4.0.11.1.jar"))
}

