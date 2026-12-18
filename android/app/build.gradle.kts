plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.livewave.kurdlogs.live_wave"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // ... existing configuration
        applicationId = "com.livewave.kurdlogs.live_wave"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Phones and TV boxes are ARM. x86_64 is only the emulator and
        // duplicates libmpv, jlibtorrent, and the Flutter engine.
        ndk {
            abiFilters += listOf("armeabi-v7a", "arm64-v8a")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    packaging {
        jniLibs {
            // Compress native libraries inside the APK. They are extracted once
            // at install, which is what makes the sideload file smaller.
            useLegacyPackaging = true
            pickFirsts += listOf("lib/**/libc++_shared.so")
            excludes += listOf("lib/x86/**", "lib/x86_64/**")
        }
    }
}

dependencies {
    // nio desugaring is required by NewPipe Extractor when minSdk is below 33.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.0.4")
    // NewPipe Extractor v0.26.5 (GPL-3.0-or-later). Library only; not the NewPipe app.
    implementation("com.github.teamnewpipe:NewPipeExtractor:v0.26.5") {
        // Firebase already packages these protobuf classes. Keeping both fails the release dex check.
        exclude(group = "com.google.protobuf", module = "protobuf-javalite")
    }

    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("com.google.android.material:material:1.12.0")

    val media3Version = "1.3.1"
    implementation("androidx.media3:media3-exoplayer:$media3Version")
    implementation("androidx.media3:media3-exoplayer-hls:$media3Version")
    implementation("androidx.media3:media3-extractor:$media3Version")
    implementation("androidx.media3:media3-datasource-okhttp:$media3Version")
    implementation("androidx.media3:media3-session:$media3Version")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    // Software decode fallback for H.265/MPEG-2 when hardware decoders fail (audio-only symptom).
    implementation("org.jellyfin.media3:media3-ffmpeg-decoder:1.3.1+2")
    // Needed for OnBackPressedDispatcher used by the live TV player back handler
    implementation("androidx.activity:activity-ktx:1.9.3")
    implementation("com.frostwire:jlibtorrent-android:2.1.2.0")
}

flutter {
    source = "../.."
}

// TV leanback launcher banner only — not used for in-app branding or phone launcher icon.
tasks.register<Copy>("copyTvBanner") {
    from("../../assets/banner.png")
    into("src/main/res/drawable-nodpi")
    rename { "banner.png" }
}

tasks.named("preBuild") {
    dependsOn("copyTvBanner")
}
