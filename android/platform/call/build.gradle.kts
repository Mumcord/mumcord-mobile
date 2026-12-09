// SPDX-License-Identifier: AGPL-3.0-only

// Voice in the background: the foreground service that keeps a session alive, the session's
// registration with the phone system as a self-managed call, its call-style notification, and
// the rules for phone calls and other audio interruptions.

plugins {
    alias(libs.plugins.android.library)
}

android {
    namespace = "app.mumcord.mobile.platform.call"
    compileSdk = 37

    defaultConfig {
        minSdk = 31
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    // The JVM tests simulate the system the app targets, with the system's own resources, so that
    // Robolectric needs only the one system image the build fetches.
    testOptions {
        targetSdk = 37
        unitTests.isIncludeAndroidResources = true
    }

    lint {
        abortOnError = true
        warningsAsErrors = true
        // Versions are pinned on purpose and raised deliberately, not whenever a newer one exists.
        disable += listOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion")
    }
}


// Robolectric downloads its Android system image (about 250 MB) from Maven Central while the
// tests run, without retries, and a failed download fails every test class. Gradle fetches it
// instead, with its retries and its cache, and the tests run Robolectric offline.
val robolectricAndroidAll: Configuration by configurations.creating { isTransitive = false }
val robolectricJars = layout.buildDirectory.dir("robolectric")
val syncRobolectricJars by tasks.registering(Sync::class) {
    from(robolectricAndroidAll)
    into(robolectricJars)
}
tasks.withType<Test>().configureEach {
    dependsOn(syncRobolectricJars)
    systemProperty("robolectric.offline", "true")
    systemProperty("robolectric.dependency.dir", robolectricJars.get().asFile.absolutePath)
}

dependencies {
    implementation(libs.androidx.core.telecom)
    implementation(libs.kotlinx.coroutines.android)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    // The call's endpoints are Android values; the tests of the call run with a simulated system.
    testImplementation(libs.robolectric)
    robolectricAndroidAll(libs.robolectric.android.all)

    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
    // Drives the notification shade, which belongs to the system.
    androidTestImplementation(libs.androidx.test.uiautomator)
}
