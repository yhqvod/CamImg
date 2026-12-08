plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.camimg.camimg"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.camimg.camimg"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // MINA SSHD 依赖 java.nio.file，需 Android 8.0 (API 26) 及以上。
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // MINA SSHD / Bouncy Castle 的可选缺失类（JMX、slf4j 绑定、ML-KEM 参数）
            // 需在 R8 规则中忽略，否则 release 打包在 minifyReleaseWithR8 失败。
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    // MINA SSHD / Bouncy Castle 的多个 jar 内含相同的 META-INF 文件，合并时冲突，需排除。
    packaging {
        resources {
            excludes += "META-INF/DEPENDENCIES"
            excludes += "META-INF/LICENSE"
            excludes += "META-INF/LICENSE.txt"
            excludes += "META-INF/NOTICE"
            excludes += "META-INF/NOTICE.txt"
            excludes += "META-INF/INDEX.LIST"
        }
    }

    // 模型文件（.task / .tflite）不再二次压缩：它们本身已是压缩容器，
    // 再压一遍只浪费时间，还会让 MediaPipe 每次都要先解压到临时目录。
    androidResources {
        noCompress += listOf("task", "tflite")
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
    // 人像感知：MediaPipe Tasks（人脸 478 点 + 表情系数、身体 33 点、人像 6 类分割）。
    // Apache-2.0，模型与 AAR 都可商用；模型本体放在 src/main/assets/models/。
    // 为什么不是自研算法：人像修饰 78% 的难点在「知道东西在哪」，手写的
    // 轮廓启发式只能换来一两个参数，接一次关键点能换两百个。
    implementation("com.google.mediapipe:tasks-vision:0.10.14")
    // SFTP 服务器（Apache MINA SSHD）：接收相机推图
    implementation("org.apache.sshd:sshd-sftp:2.20.1")
    implementation("org.apache.sshd:sshd-core:2.20.1")
    // Bouncy Castle：Android 系统 JCE 在 API 33 以下缺 Ed25519/X25519，必须补
    implementation("org.bouncycastle:bcprov-jdk18on:1.78.1")
}
