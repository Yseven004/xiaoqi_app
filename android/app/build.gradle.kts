import com.android.build.api.dsl.ApplicationExtension
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android Gradle Plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing material is intentionally kept out of the repository.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

// `--target-platform` controls Flutter's AOT architectures, but a bare
// `flutter build apk` may request architectures beyond the project policy, and
// third-party Android plugins ship native libraries for every ABI. These NDK
// filters encode the project ABI policy by build mode:
//   release / profile -> arm64-v8a only
//   debug             -> arm64-v8a + x86_64
// `flutter run` targets the connected device and may still build only that
// device's ABI (Flutter resolves this before Gradle); a dual-ABI debug package
// comes from `flutter build apk --debug`.
val targetPlatformAbis = (project.findProperty("target-platform") as? String)
    .orEmpty()
    .split(",")
    .mapNotNull { platform ->
        when (platform.trim()) {
            "android-arm" -> "armeabi-v7a"
            "android-arm64" -> "arm64-v8a"
            "android-x64" -> "x86_64"
            else -> null
        }
    }
val taskNames = gradle.startParameter.taskNames
val isReleaseBuild = taskNames.any { it.contains("Release", ignoreCase = true) }
val isProfileBuild = taskNames.any { it.contains("Profile", ignoreCase = true) }
val isDebugBuild = taskNames.any { it.contains("Debug", ignoreCase = true) }
val requestedAbis = targetPlatformAbis.toSet()
val dualDebugAbis = listOf("arm64-v8a", "x86_64")
val targetAbis: List<String> = when {
    isReleaseBuild || isProfileBuild -> {
        if (requestedAbis.isNotEmpty() && "arm64-v8a" !in requestedAbis) {
            throw GradleException(
                "Release and profile builds only allow arm64-v8a. " +
                    "Use --target-platform android-arm64.",
            )
        }
        listOf("arm64-v8a")
    }
    isDebugBuild -> {
        if (requestedAbis.isEmpty() || requestedAbis.containsAll(dualDebugAbis)) {
            dualDebugAbis
        } else {
            // `flutter run` asks for just the connected device ABI. Keep that
            // target instead of adding a Flutter engine that was not built.
            targetPlatformAbis
        }
    }
    else -> targetPlatformAbis
}

extensions.configure<ApplicationExtension> {
    namespace = "com.example.xiaoqi_app"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        resValues = true
    }

    packaging {
        jniLibs {
            // Store native libraries compressed in the APK. This trades a
            // little install-time extraction for a much smaller update
            // download, which matters for a remote update over mobile data.
            useLegacyPackaging = true
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.xiaoqi_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        resValue("string", "app_name", "π")
        if (targetAbis.isNotEmpty()) {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(targetAbis)
            }
        }
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                storeType = "PKCS12"
            }
        }
    }

    buildTypes {
        getByName("debug") {
            applicationIdSuffix = ".debug"
            resValue("string", "app_name", "π 调试")
        }
        getByName("profile") {
            // Profile is a local performance build. Keep it installable next
            // to the release and debug apps instead of colliding with the
            // release package while using the debug signing key.
            applicationIdSuffix = ".profile"
            resValue("string", "app_name", "π 性能")
        }
        release {
            // A release build must never fall back to the Android debug key.
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

dependencies {
    implementation("cz.adaptech.tesseract4android:tesseract4android:4.9.0")
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}
