import java.io.File

plugins {
  alias(libs.plugins.android.application)
  alias(libs.plugins.compose.compiler)
  alias(libs.plugins.kotlin.serialization)
}

fun resolveAppVersion(): String {
  val prop = providers.gradleProperty("kpVersionName").orNull?.trim()?.removePrefix("v")
  if (!prop.isNullOrEmpty()) return prop
  val versionFile = rootProject.projectDir.parentFile.resolve("VERSION")
  if (versionFile.exists()) {
    val raw = versionFile.readText().trim().removePrefix("v")
    if (raw.isNotEmpty()) return raw
  }
  return "1.1.10"
}

fun resolveBuildNumber(): Int {
  val prop = providers.gradleProperty("kpVersionCode").orNull?.trim()?.toIntOrNull()
  if (prop != null && prop > 0) return prop
  return 22
}

android {
  namespace = "com.angkit.kpattendance"
  compileSdk = 36

  defaultConfig {
    applicationId = "com.angkit.kpattendance"
    minSdk = 26
    targetSdk = 36
    versionCode = resolveBuildNumber()
    versionName = resolveAppVersion()
    testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
  }

  signingConfigs {
    val storePath = System.getenv("ANDROID_KEYSTORE_PATH")
      ?: providers.gradleProperty("kpKeystorePath").orNull
    val storePass = System.getenv("ANDROID_KEYSTORE_PASSWORD")
      ?: providers.gradleProperty("kpKeystorePassword").orNull
    val keyAliasVal = System.getenv("ANDROID_KEY_ALIAS")
      ?: providers.gradleProperty("kpKeyAlias").orNull
    val keyPass = System.getenv("ANDROID_KEY_PASSWORD")
      ?: providers.gradleProperty("kpKeyPassword").orNull

    if (!storePath.isNullOrBlank() &&
      !storePass.isNullOrBlank() &&
      !keyAliasVal.isNullOrBlank() &&
      !keyPass.isNullOrBlank() &&
      File(storePath).exists()
    ) {
      create("releaseSigning") {
        storeFile = File(storePath)
        storePassword = storePass
        keyAlias = keyAliasVal
        keyPassword = keyPass
      }
    }
  }

  buildTypes {
    release {
      isMinifyEnabled = true
      isShrinkResources = true
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
      signingConfig = signingConfigs.findByName("releaseSigning")
        ?: signingConfigs.getByName("debug")
    }
  }

  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }

  buildFeatures {
    compose = true
    buildConfig = true
    aidl = false
    shaders = false
  }

  packaging {
    resources {
      excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
  }
}

kotlin {
  jvmToolchain(17)
}

dependencies {
  val composeBom = platform(libs.androidx.compose.bom)
  implementation(composeBom)

  implementation(libs.androidx.core.ktx)
  implementation(libs.androidx.lifecycle.runtime.ktx)
  implementation(libs.androidx.activity.compose)
  implementation(libs.androidx.lifecycle.runtime.compose)
  implementation(libs.androidx.lifecycle.viewmodel.compose)

  implementation(libs.androidx.compose.ui)
  implementation(libs.androidx.compose.ui.tooling.preview)
  implementation(libs.androidx.compose.material3)
  implementation(libs.androidx.compose.material.icons.extended)
  debugImplementation(libs.androidx.compose.ui.tooling)
  debugImplementation(libs.androidx.compose.ui.test.manifest)

  implementation(libs.androidx.glance.appwidget)
  implementation(libs.androidx.glance.material3)
  implementation(libs.androidx.work.runtime.ktx)

  implementation(libs.kotlinx.coroutines.android)
  implementation(libs.kotlinx.serialization.json)
  implementation(libs.okhttp)

  testImplementation(libs.junit)
  testImplementation(libs.kotlinx.coroutines.test)
}
