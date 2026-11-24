plugins {
    id("com.google.gms.google-services") version "4.4.2" apply false
    id("com.google.firebase.crashlytics") version "3.0.2" apply false
}
allprojects {
    repositories {
        google()
        mavenCentral()
    }
    // posthog_flutter 5.24.1 declares its native SDK as [3.38.0,4.0.0] — the
    // upper bound is inclusive, so Gradle now resolves posthog-android 4.0.0,
    // which removed APIs the plugin compiles against (PostHogOnFeatureFlags,
    // RRStyle) and breaks the release build. Pin the last 3.x until the plugin
    // is upgraded to a version built for 4.x.
    configurations.configureEach {
        resolutionStrategy.eachDependency {
            if (requested.group == "com.posthog" && requested.name == "posthog-android") {
                useVersion("3.76.0")
                because("posthog_flutter 5.24.1 does not compile against posthog-android 4.x")
            }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
        compilerOptions {
            languageVersion.set(org.jetbrains.kotlin.gradle.dsl.KotlinVersion.KOTLIN_1_9)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
