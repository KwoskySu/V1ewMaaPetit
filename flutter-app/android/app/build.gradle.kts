plugins {
    id("com.android.application")

    id("dev.flutter.flutter-gradle-plugin")
}

// Use a local development signature unless the builder supplies all four
// release values. No keys or signing passwords are part of the repository.
val releaseStore = System.getenv("VMP_ANDROID_KEYSTORE")
val releaseVars = listOf("VMP_ANDROID_KEY_ALIAS", "VMP_ANDROID_STORE_PASSWORD", "VMP_ANDROID_KEY_PASSWORD")
require((releaseStore == null && releaseVars.all { System.getenv(it) == null }) ||
        (!releaseStore.isNullOrBlank() && releaseVars.all { !System.getenv(it).isNullOrBlank() })) {
    "Provide all four VMP_ANDROID_ signing variables, or omit all of them for a local build."
}

android {
    namespace = "org.petitplanet.fishing"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {

        applicationId = "org.v1ewmaapetit.community"

        minSdk = 26
        targetSdk = 36

        versionCode = 17
        testInstrumentationRunner = "org.petitplanet.fishing.PlatformTest"
        versionName = "2.2.6"
    }

    // Deflate the three ABI payloads to reduce the standalone direct-download APK.
    packaging {
        jniLibs { useLegacyPackaging = true }
    }
    testBuildType = "release"

    signingConfigs {
        if (releaseStore != null) {
            create("communityRelease") {
                storeFile = file(releaseStore)
                storePassword = System.getenv("VMP_ANDROID_STORE_PASSWORD")
                keyAlias = System.getenv("VMP_ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("VMP_ANDROID_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {

            signingConfig = signingConfigs.getByName(if (releaseStore == null) "debug" else "communityRelease")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.core:core:1.13.1")
}

flutter {
    source = "../.."
}
