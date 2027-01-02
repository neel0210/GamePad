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
    namespace = "com.gamepad.remote"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.gamepad.remote"
        minSdk = 26
        targetSdk = 36
        versionName = System.getenv("GAMEPAD_VERSION_NAME")
            ?.trim()
            ?.removePrefix("v")
            ?.takeIf { it.isNotEmpty() }
            ?: "0.97.4"
        // Version code derives from the version name (0.96.1 -> 9601, 0.97 -> 9700)
        // so patch releases always produce a strictly higher Android versionCode.
        versionCode = System.getenv("GAMEPAD_VERSION_CODE")
            ?.trim()
            ?.toIntOrNull()
            ?: (versionName ?: "0.97.4").split(".").let { parts ->
                val major = parts.getOrNull(0)?.toIntOrNull() ?: 0
                val minor = parts.getOrNull(1)?.toIntOrNull() ?: 0
                val patch = parts.getOrNull(2)?.toIntOrNull() ?: 0
                (major * 10000 + minor * 100 + patch).coerceAtLeast(31)
            }

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"

        val buildSha = System.getenv("GAMEPAD_BUILD_SHA")
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?.take(7)
            ?: "dev"
        resValue("string", "gamepad_build_sha", buildSha)

        val envFileLicenseUrl = listOf(
            rootProject.file("../.env.local"),
            rootProject.file("../.env"),
            rootProject.file(".env.local"),
            rootProject.file(".env"),
        ).firstNotNullOfOrNull { f ->
            if (!f.exists()) null else f.readLines().lastOrNull { line ->
                line.trimStart().removePrefix("export ").trimStart().startsWith("GAMEPAD_LICENSE_URL=")
            }?.substringAfter("=")?.trim()?.trim('\"', '\'')
        }
        val localPropsLicenseUrl = rootProject.file("local.properties").takeIf { it.exists() }?.let { f ->
            Properties().apply { f.inputStream().use { load(it) } }.getProperty("GAMEPAD_LICENSE_URL")
        }
        val licenseServerUrl = (
            System.getenv("GAMEPAD_LICENSE_URL")?.takeIf { it.isNotBlank() }
                ?: localPropsLicenseUrl?.takeIf { it.isNotBlank() }
                ?: envFileLicenseUrl?.takeIf { it.isNotBlank() }
                ?: ""
        )
            .trim()
            .trimEnd('/')
            .replace("\"", "\\\"")
        buildConfigField("String", "LICENSE_SERVER_URL", "\"$licenseServerUrl\"")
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
            applicationIdSuffix = ".debug"
            // Keep debug APK unsigned/debug-signed so release key stays release-only.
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
        buildConfig = true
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
    implementation(libs.zxing.core)
    implementation(libs.androidx.camera.core)
    implementation(libs.androidx.camera.camera2)
    implementation(libs.androidx.camera.lifecycle)
    implementation(libs.androidx.camera.view)

    testImplementation(libs.junit)
    debugImplementation(libs.androidx.ui.tooling)
}
