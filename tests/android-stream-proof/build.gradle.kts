plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.1.0"
}

android {
    namespace = "app.crossamp.streamproof"
    compileSdk = 35
    defaultConfig {
        applicationId = "app.crossamp.streamproof"
        minSdk = 29
        targetSdk = 35
        testInstrumentationRunner = "app.crossamp.streamproof.ProofRunner"
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_11; targetCompatibility = JavaVersion.VERSION_11 }
    kotlinOptions { jvmTarget = "11" }
    useLibrary("android.test.runner")
    useLibrary("android.test.base")
    sourceSets {
        getByName("main") {
            res.srcDir(providers.gradleProperty("fixtureResources").orElse("generated-res"))
            providers.gradleProperty("proofJniLibs").orNull?.let { jniLibs.srcDir(it) }
        }
    }
}
kotlin.sourceSets.getByName("main").kotlin.apply {
    setSrcDirs(listOf("../../android/app/src/main/kotlin", "src/main/kotlin"))
    include("app/crossamp/player/AndroidRemoteDecoder.kt", "app/crossamp/player/PcmNormalizer.kt",
        "app/crossamp/player/NativeAudio.kt", "app/crossamp/streamproof/NativeProof.kt")
}
dependencies {
    implementation("androidx.annotation:annotation:1.9.1")
    implementation("androidx.media3:media3-exoplayer:1.8.0")
    implementation("androidx.media3:media3-exoplayer-hls:1.8.0")
    implementation("androidx.media3:media3-datasource:1.8.0")
}
