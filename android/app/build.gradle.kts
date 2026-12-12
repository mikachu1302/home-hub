plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "io.github.mikachu1302.homehub"
    compileSdk = 37

    defaultConfig {
        applicationId = "io.github.mikachu1302.homehub"
        minSdk = 31
        targetSdk = 37
        versionCode = 3
        versionName = "0.2.0"
    }

    buildTypes {
        debug {
            // Its own app ID: the debug build installs next to a release build.
            applicationIdSuffix = ".debug"
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }

    buildFeatures {
        compose = true
    }

    testOptions {
        unitTests.all {
            // Shared fixtures (spec/fixtures), also run by the iOS core (ios/Tests). FixtureTest also reads the IR Bridge
            // firmware (its button names), so a change there reruns the tests too.
            it.systemProperty("fixtures", rootProject.file("../spec/fixtures").absolutePath)
            it.inputs.dir(rootProject.file("../spec/fixtures"))
            it.inputs.file(rootProject.file("../esphome/atom-lite-ir.yaml"))
        }
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.material3)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.zxing.core)

    testImplementation(libs.junit)
    testImplementation(libs.org.json)
}
