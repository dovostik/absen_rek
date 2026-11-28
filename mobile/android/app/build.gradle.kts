import java.util.Properties

val kunciProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "id.hamparanmulya.absen_rek"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
                applicationId = "id.hamparanmulya.absen_rek"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("rilis") {
            if (kunciProps.isNotEmpty()) {
                storeFile = file(kunciProps.getProperty("storeFile"))
                storePassword = kunciProps.getProperty("storePassword")
                keyAlias = kunciProps.getProperty("keyAlias")
                keyPassword = kunciProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Kunci rilis dari android/key.properties (tidak disimpan di git).
            // Tanpa file itu, jatuh ke kunci debug (hanya untuk uji coba).
            signingConfig = if (kunciProps.isNotEmpty()) signingConfigs.getByName("rilis")
                            else signingConfigs.getByName("debug")
            // Jangan kecilkan/acak kode: R8 membuang kelas ML Kit sehingga
            // pendeteksi wajah gagal (NullPointerException getClass()).
            isMinifyEnabled = false
            isShrinkResources = false
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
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
