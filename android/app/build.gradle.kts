import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// Optional release key from local.properties (git-ignored); without one, release builds use the debug key.
val localProps = Properties().apply {
    rootProject.file("local.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}

// One version for every app: the VERSION file at the repository root (tools/release.sh writes it). versionCode grows
// with every release: major*1000000 + minor*10000 + patch*100 + 99, a pre-release (1.2.0-rc.3) takes its number
// (03) in place of 99 so it sorts before the release.
val appVersion = rootProject.file("../VERSION").readText().trim()
val tetherVersionCode = Regex("""(\d+)\.(\d+)\.(\d+)(?:-[A-Za-z]+\.?(\d+)?)?""").matchEntire(appVersion)
    ?.destructured?.let { (ma, mi, pa, pre) ->
        ma.toInt() * 1_000_000 + mi.toInt() * 10_000 + pa.toInt() * 100 +
            (if (appVersion.contains('-')) (pre.toIntOrNull() ?: 0).coerceAtMost(98) else 99)
    } ?: error("VERSION must look like 1.2.3 or 1.2.3-rc.1, not '$appVersion'")

android {
    namespace = "online.ymessage"
    compileSdk = 36

    defaultConfig {
        applicationId = "online.ymessage.app"
        minSdk = 23
        targetSdk = 36
        versionCode = tetherVersionCode
        versionName = appVersion
    }

    signingConfigs {
        localProps.getProperty("ym.signing.storeFile")?.let { store ->
            create("own") {
                storeFile = file(store)
                storePassword = localProps.getProperty("ym.signing.storePassword")
                keyAlias = localProps.getProperty("ym.signing.keyAlias")
                keyPassword = localProps.getProperty("ym.signing.keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("own") ?: signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true   // java.time and the newer collection calls on Android 6 and 7
    }
    packaging {
        resources.excludes += setOf("META-INF/versions/9/OSGI-INF/MANIFEST.MF", "META-INF/DEPENDENCIES")
    }
    testOptions {
        unitTests.isReturnDefaultValues = true
        unitTests.isIncludeAndroidResources = true   // the screen tests (Robolectric) read the app's resources
    }
    lint {
        abortOnError = false
        error += "NewApi"
    }
    sourceSets["test"].resources.srcDir("../../protocol")
}

kotlin { jvmToolchain(17) }

apply(from = rootProject.file("gradle/robolectric.gradle.kts"))   // screen tests on the JVM

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation(project(":helper"))
    implementation(project(":core")) { exclude(group = "org.json") } // protocol and codecs, shared with the Android client
    implementation("com.google.zxing:core:3.5.4")
    implementation("com.github.MuntashirAkon:libadb-android:3.1.1")
    implementation("org.conscrypt:conscrypt-android:2.10.0")
    implementation("org.bouncycastle:bcpkix-jdk15to18:1.87")
    // Liquid Glass for Views (github.com/QWEA0/Liquid-Glass-Android, MIT): the JitPack AAR v2.0.11, kept here so builds need no JitPack.
    implementation(files("libs/liquidglass-v2.0.11.aar"))
    implementation("androidx.core:core-ktx:1.13.1")   // the glass library's one runtime dependency
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20260814")
}
