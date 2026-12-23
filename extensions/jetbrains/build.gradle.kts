import org.jetbrains.intellij.platform.gradle.IntelliJPlatformType
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.dsl.KotlinVersion

plugins {
    id("java")
    id("org.jetbrains.kotlin.jvm") version "2.4.21"
    id("org.jetbrains.intellij.platform") version "2.20.1"
}

group = "com.district5.gitstrip"
version = providers.gradleProperty("pluginVersion").get()

repositories {
    mavenCentral()
    intellijPlatform {
        defaultRepositories()
    }
}

dependencies {
    intellijPlatform {
        intellijIdeaCommunity(providers.gradleProperty("platformVersion"))
    }
    testImplementation(platform("org.junit:junit-bom:5.11.4"))
    testImplementation("org.junit.jupiter:junit-jupiter")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
    // The IntelliJ Platform test setup expects JUnit 4 on the class path even for JUnit 5 tests.
    testRuntimeOnly("junit:junit:4.13.2")
}

kotlin {
    jvmToolchain(21)
    compilerOptions {
        jvmTarget = JvmTarget.JVM_21
        // 2024.3 ships Kotlin 2.0: compile against that so the plugin runs in every IDE from 243 on.
        apiVersion = KotlinVersion.KOTLIN_2_0
        languageVersion = KotlinVersion.KOTLIN_2_0
    }
}

intellijPlatform {
    buildSearchableOptions = false
    pluginConfiguration {
        id = "com.district5.gitstrip"
        name = "GitStrip"
        version = providers.gradleProperty("pluginVersion")
        ideaVersion {
            sinceBuild = providers.gradleProperty("pluginSinceBuild")
            // Open-ended: no upper limit, so new IDE versions keep the plugin.
            untilBuild = provider { null }
        }
        vendor {
            name = "District5 Ltd"
            url = "https://github.com/GitStrip"
        }
    }
    pluginVerification {
        ides {
            // The oldest supported IDE and a current one.
            create(IntelliJPlatformType.IntellijIdeaCommunity, providers.gradleProperty("platformVersion"))
            create(IntelliJPlatformType.IntellijIdea, providers.gradleProperty("verifyLatestVersion"))
        }
    }
}

tasks {
    test {
        useJUnitPlatform()
        // Extracted copies of GitStrip's harmless test fixtures, when present (read only, never run).
        System.getenv("GITSTRIP_FIXTURES")?.let { systemProperty("gitstrip.fixtures", it) }
    }
}
