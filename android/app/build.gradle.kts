import java.security.MessageDigest
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Your own signing key. See "Release" in docs/DEVELOPING.md.
val key = Properties().apply {
    rootProject.file("key.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}

android {
    namespace = "com.mamf.mint"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Needed by flutter_local_notifications.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.mamf.mint"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (key.isNotEmpty()) {
            create("release") {
                storeFile = file(key.getProperty("storeFile"))
                storePassword = key.getProperty("storePassword")
                keyAlias = key.getProperty("keyAlias")
                keyPassword = key.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            proguardFiles("proguard-rules.pro")
            // Without the key the build still runs, but cannot update a released Mint.
            signingConfig = signingConfigs.getByName(if (key.isNotEmpty()) "release" else "debug")
        }
    }
}

androidComponents {
    // Only emulators and a few laptops use it, and it is a third of the download.
    onVariants(selector().withBuildType("release")) {
        it.packaging.jniLibs.excludes.add("lib/x86/**")
        // tool/emulator_test.sh needs it.
        if (System.getenv("MINT_EMULATOR") == null) it.packaging.jniLibs.excludes.add("lib/x86_64/**")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

val tesseract = "cz.adaptech.tesseract4android:tesseract4android:4.9.0"

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation(tesseract)
}

/** JitPack builds from a git tag that could be moved, so the file itself is checked. */
val checkTesseract = tasks.register("checkTesseract") {
    val files = configurations.detachedConfiguration(dependencies.create("$tesseract@aar"))
    inputs.files(files)
    doLast {
        val sha256 = MessageDigest.getInstance("SHA-256").digest(files.singleFile.readBytes()).joinToString("") { "%02x".format(it) }
        check(sha256 == "bce5d6413a1a5ae3d7240033fbbc851ba3217d0a08d9769400e17a077f42cb2a") { "$tesseract is not the file that was checked: $sha256" }
    }
}
tasks.named("preBuild") { dependsOn(checkTesseract) }
