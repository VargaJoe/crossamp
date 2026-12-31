plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Signing secrets are supplied by the private host signing script, never Git.
val releaseStore = providers.environmentVariable("CROSSAMP_RELEASE_KEYSTORE").orNull
val releaseAlias = providers.environmentVariable("CROSSAMP_RELEASE_KEY_ALIAS").orNull
val releaseStorePassword = providers.environmentVariable("CROSSAMP_RELEASE_STORE_PASSWORD").orNull
val releaseKeyPassword = providers.environmentVariable("CROSSAMP_RELEASE_KEY_PASSWORD").orNull
val releaseSecretsPresent = listOf(releaseStore, releaseAlias, releaseStorePassword, releaseKeyPassword)
    .all { !it.isNullOrBlank() }

android {
    namespace = "app.crossamp.player"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "app.crossamp.player"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk { abiFilters += listOf("arm64-v8a") }
        externalNativeBuild {
            cmake {
                arguments += listOf("-DANDROID_STL=c++_shared", "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON")
            }
        }
    }

    signingConfigs {
        create("production") {
            if (releaseSecretsPresent) {
                storeFile = file(releaseStore!!)
                keyAlias = releaseAlias
                storePassword = releaseStorePassword
                keyPassword = releaseKeyPassword
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("production")
        }
    }
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }
}

// Fail before packaging. Unit tests/debug builds do not require production keys.
gradle.taskGraph.whenReady {
    if (allTasks.any { it.project == project &&
            (it.name == "assembleRelease" || it.name == "bundleRelease" ||
             it.name == "packageRelease" || it.name == "validateSigningRelease") }) {
        check(releaseSecretsPresent && file(releaseStore!!).isFile) {
            "Production signing is required. Run tools/build-android-release.ps1; debug signing is never a release fallback."
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    implementation("androidx.media3:media3-exoplayer:1.8.0")
    implementation("androidx.media3:media3-exoplayer-hls:1.8.0")
    implementation("androidx.media3:media3-datasource:1.8.0")
    testImplementation("junit:junit:4.13.2")
}
