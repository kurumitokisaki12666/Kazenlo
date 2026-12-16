plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.kazenlo.kazenlo"
    compileSdk = 35
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.kazenlo.kazenlo"
        minSdk = 24
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    packaging {
        jniLibs {
            // Required on Android 10+ so libavenroute.so is extracted with execute permission
            useLegacyPackaging = true
        }
    }

    // No fallback to the debug keystore. Local unsigned builds can be
    // inspected, but distribution requires an independently pinned certificate.
    val releaseStore = System.getenv("KAZENLO_KEYSTORE")
    if (!releaseStore.isNullOrBlank()) {
        signingConfigs.create("production") {
            storeFile = file(releaseStore)
            storePassword = requireNotNull(System.getenv("KAZENLO_STORE_PASSWORD"))
            keyAlias = requireNotNull(System.getenv("KAZENLO_KEY_ALIAS"))
            keyPassword = requireNotNull(System.getenv("KAZENLO_KEY_PASSWORD"))
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("production")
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
    implementation("androidx.webkit:webkit:1.12.1")
}
