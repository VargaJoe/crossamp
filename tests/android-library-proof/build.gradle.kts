plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.1.0"
}

android {
    namespace = "app.crossamp.libraryproof"
    compileSdk = 35
    defaultConfig {
        applicationId = "app.crossamp.libraryproof"
        minSdk = 29
        targetSdk = 35
        testInstrumentationRunner = "app.crossamp.libraryproof.ProofRunner"
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_11; targetCompatibility = JavaVersion.VERSION_11 }
    kotlinOptions { jvmTarget = "11" }
    useLibrary("android.test.runner")
    useLibrary("android.test.base")
    sourceSets.getByName("androidTest").assets.srcDir(providers.gradleProperty("fixtureAssets").orElse("generated-assets"))
}

// Compile the actual backend, never a copied or simplified implementation.
kotlin.sourceSets.getByName("main").kotlin.apply {
    setSrcDirs(listOf("../../android/app/src/main/kotlin", "src/main/kotlin"))
    include("app/crossamp/player/AndroidLibraryAccess.kt", "app/crossamp/libraryproof/**", "io/flutter/plugin/common/**")
}
