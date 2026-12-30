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
val releaseSigningVariables = listOf(
    "QSM_KEYSTORE_PATH", "QSM_KEYSTORE_PASSWORD", "QSM_KEY_ALIAS", "QSM_KEY_PASSWORD"
).map { providers.environmentVariable(it).orNull }
val hasReleaseSigning = releaseSigningVariables.all { !it.isNullOrBlank() }

android {
    namespace = "com.qsm.qsm"
    compileSdk = flutter.compileSdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.qsm.qsm"
        manifestPlaceholders["qsmAppLabel"] = "Logiciel de gestion de stock"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("qsmRelease") {
                storeFile = file(releaseSigningVariables[0]!!)
                storePassword = releaseSigningVariables[1]
                keyAlias = releaseSigningVariables[2]
                keyPassword = releaseSigningVariables[3]
            }
        }
    }

    buildTypes {
        getByName("debug") {
            if (onlinePilot) {
                applicationIdSuffix = ".pilot"
                manifestPlaceholders["qsmAppLabel"] = "Logiciel de gestion de stock Pilote"
            } else if (testInstallation) {
                applicationIdSuffix = ".test"
                manifestPlaceholders["qsmAppLabel"] = "Logiciel de gestion de stock Essai"
            }
        }
        release {
            if (testInstallation) {
                applicationIdSuffix = ".validation"
                manifestPlaceholders["qsmAppLabel"] = "Logiciel de gestion de stock Validation"
            }
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("qsmRelease")
            }
        }
    }
}

gradle.taskGraph.whenReady {
    if (!hasReleaseSigning && allTasks.any {
            it.project == project && it.name.contains("Release", ignoreCase = true)
        }) {
        throw GradleException("Configurer QSM_KEYSTORE_PATH, QSM_KEYSTORE_PASSWORD, QSM_KEY_ALIAS et QSM_KEY_PASSWORD pour une livraison release.")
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
