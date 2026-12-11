plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.0.21"
}

android {
    namespace = "com.mlx48.xtv"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.mlx48.xtv"
        minSdk = 23
        targetSdk = 34
        versionCode = 10
        versionName = "0.0.10"
    }

    flavorDimensions += "target"
    productFlavors {
        create("phone") {
            dimension = "target"
            manifestPlaceholders["launchCategory"] = "android.intent.category.LAUNCHER"
        }
        create("tv") {
            dimension = "target"
            // 电视桌面入口；手机包不带这个类目，避免被电视桌面临时当成 TV 应用
            manifestPlaceholders["launchCategory"] = "android.intent.category.LEANBACK_LAUNCHER"
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("androidx.recyclerview:recyclerview:1.3.2")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.4")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.google.code.gson:gson:2.10.1")
    implementation("org.jsoup:jsoup:1.17.2")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.4.1")
    implementation("androidx.media3:media3-ui:1.4.1")
    implementation("com.google.zxing:core:3.5.3")
}