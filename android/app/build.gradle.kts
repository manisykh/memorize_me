import java.util.Base64
import java.io.FileInputStream
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services") apply false
    id("com.google.firebase.crashlytics") apply false
}

// Dart와 같은 빌드 인자를 사용해 납품판에서 Firebase 자동 시작을 차단한다.
val appDefines = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",").filter { it.isNotEmpty() }.associate {
        val value = String(Base64.getDecoder().decode(it), Charsets.UTF_8)
        value.substringBefore("=") to value.substringAfter("=")
    }
val appProfile = appDefines["APP_PROFILE"] ?: "personal"
val personalBuild = appProfile == "personal"
if (personalBuild) {
    apply(plugin = "com.google.gms.google-services")
    apply(plugin = "com.google.firebase.crashlytics")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
val isReleaseBuildRequested = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}
val shouldConfigureReleaseSigning = hasReleaseKeystore && isReleaseBuildRequested

if (shouldConfigureReleaseSigning) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

fun releaseKeystoreProperty(name: String): String {
    val value = keystoreProperties[name]?.toString()?.trim()
    require(!value.isNullOrEmpty()) {
        "Missing '$name' in android/key.properties. Run android/setup_release_signing.ps1 or copy android/key.properties.example."
    }
    return value
}

android {
    namespace = "com.memorize.me"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = if (personalBuild) "com.memorize.me" else
            appDefines["ANDROID_APP_ID"] ?: "com.memorize.me.$appProfile"
        manifestPlaceholders["firebaseEnabled"] = personalBuild.toString()
        manifestPlaceholders["brandLabel"] = appDefines["APP_NAME"] ?: "Memorize Me"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (shouldConfigureReleaseSigning) {
            create("release") {
                keyAlias = releaseKeystoreProperty("keyAlias")
                keyPassword = releaseKeystoreProperty("keyPassword")
                val releaseStoreFile = file(releaseKeystoreProperty("storeFile"))
                require(releaseStoreFile.exists()) {
                    "Release keystore file not found: ${releaseStoreFile.absolutePath}"
                }
                storeFile = releaseStoreFile
                storePassword = releaseKeystoreProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Keep the Play bundle smaller and make reverse engineering of the
            // Android wrapper harder. Flutter/Dart code is still compiled AOT;
            // these settings harden and trim the Android/Java side.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (shouldConfigureReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            } else if (isReleaseBuildRequested) {
                throw GradleException(
                    "Missing android/key.properties. Run android/setup_release_signing.ps1 or copy android/key.properties.example."
                )
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.google.android.gms:play-services-auth:21.6.0")
}
