import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val dartDefines = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(',')
    .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
val onlinePilot = dartDefines.any { it.startsWith("QSM_API_URL=") && it.substringAfter('=').isNotBlank() }
val testInstallation = dartDefines.contains("QSM_TEST_INSTALL=true")

android {
    namespace = "com.qsm.qsm"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.qsm.qsm"
        manifestPlaceholders["qsmAppLabel"] = "QSM"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        getByName("debug") {
            if (onlinePilot) {
                applicationIdSuffix = ".pilot"
                manifestPlaceholders["qsmAppLabel"] = "QSM Pilote"
            } else if (testInstallation) {
                applicationIdSuffix = ".test"
                manifestPlaceholders["qsmAppLabel"] = "QSM Essai"
            }
        }
        release {
            if (testInstallation) {
                applicationIdSuffix = ".validation"
                manifestPlaceholders["qsmAppLabel"] = "QSM Validation"
            }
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
