plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.1.0"
}

android {
    namespace = "app.crossamp.systemproof"
    compileSdk = 35
    defaultConfig {
        applicationId = "app.crossamp.systemproof"
        minSdk = 29
        targetSdk = 35
        testInstrumentationRunner = "android.test.InstrumentationTestRunner"
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_11; targetCompatibility = JavaVersion.VERSION_11 }
    kotlinOptions { jvmTarget = "11" }
    useLibrary("android.test.runner")
    useLibrary("android.test.base")
}
kotlin.sourceSets.getByName("main").kotlin.apply {
    setSrcDirs(listOf("../../android/app/src/main/kotlin", "src/main/kotlin", "../android-library-proof/src/main/kotlin"))
    include("app/crossamp/player/CrossAmpMediaService.kt", "app/crossamp/player/AndroidSystemControls.kt",
        "app/crossamp/player/AudioFocusRecovery.kt",
        "app/crossamp/player/SleepDeadline.kt", "app/crossamp/player/SystemPlayback.kt",
        "app/crossamp/player/ProofHost.kt", "io/flutter/plugin/common/MethodChannel.kt")
}
kotlin.sourceSets.getByName("test").kotlin.apply {
    setSrcDirs(listOf("../../android/app/src/test/kotlin"))
    include("app/crossamp/player/SleepDeadlineTest.kt", "app/crossamp/player/SystemPlaybackTest.kt",
        "app/crossamp/player/PlaybackStartGateTest.kt")
    include("app/crossamp/player/AudioFocusRecoveryTest.kt")
}
dependencies { testImplementation("junit:junit:4.13.2") }
