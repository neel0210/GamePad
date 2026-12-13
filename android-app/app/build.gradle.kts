import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.kapt)
    alias(libs.plugins.hilt.android)
}

val keystorePropsFile = rootProject.file("keystore.properties")
val keystoreProps = Properties().apply {
    if (keystorePropsFile.exists()) {
        keystorePropsFile.inputStream().use { load(it) }
    }
}

android {
    namespace = "com.pokepad.remote"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.pokepad.remote"
        minSdk = 26
        targetSdk = 36
        versionCode = System.getenv("POKEPAD_VERSION_CODE")
            ?.trim()
            ?.toIntOrNull()
            ?.coerceAtLeast(1)
            ?: 1
        versionName = System.getenv("POKEPAD_VERSION_NAME")
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: "0.10"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"

        val buildSha = System.getenv("POKEPAD_BUILD_SHA")
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?.take(7)
            ?: "dev"
        resValue("string", "pokepad_build_sha", buildSha)
    }

    signingConfigs {
        create("release") {
            val storePath = keystoreProps.getProperty("storeFile") ?: System.getenv("KEYSTORE_PATH")
            if (!storePath.isNullOrBlank()) {
                val resolved = file(storePath).takeIf { it.exists() } ?: rootProject.file(storePath)
                storeFile = resolved
                storePassword = keystoreProps.getProperty("storePassword") ?: System.getenv("KEYSTORE_PASSWORD")
                keyAlias = keystoreProps.getProperty("keyAlias") ?: System.getenv("KEY_ALIAS")
                keyPassword = keystoreProps.getProperty("keyPassword") ?: System.getenv("KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        val relSigning = signingConfigs.getByName("release")
        debug {
            if (relSigning.storeFile != null && !System.getenv("CI").isNullOrBlank()) {
                signingConfig = relSigning
            }
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            if (relSigning.storeFile != null) {
                signingConfig = relSigning
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
    }
    packaging {
        resources {
            excludes += "META-INF/versions/9/OSGI-INF/MANIFEST.MF"
        }
    }
}

kapt {
    correctErrorTypes = true
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.ui)
    implementation(libs.androidx.ui.graphics)
    implementation(libs.androidx.ui.tooling.preview)
    implementation(libs.androidx.material3)
    implementation(libs.androidx.material.icons.extended)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.hilt.android)
    kapt(libs.hilt.compiler)
    implementation(libs.androidx.hilt.navigation.compose)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.bouncycastle.prov)
    implementation(libs.androidx.security.crypto)
    implementation(libs.zxing.core)
    implementation(libs.androidx.camera.core)
    implementation(libs.androidx.camera.camera2)
    implementation(libs.androidx.camera.lifecycle)
    implementation(libs.androidx.camera.view)

    testImplementation(libs.junit)
    debugImplementation(libs.androidx.ui.tooling)
}
