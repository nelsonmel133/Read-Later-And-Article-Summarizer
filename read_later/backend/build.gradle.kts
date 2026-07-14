plugins {
    kotlin("jvm") version "1.9.24"
    kotlin("plugin.serialization") version "1.9.24"
    id("io.ktor.plugin") version "2.3.12"
}

group = "com.readlater"
version = "1.0.0"

repositories {
    mavenCentral()
}

application {
    mainClass.set("com.readlater.ApplicationKt")
}

dependencies {
    implementation("io.ktor:ktor-server-core-jvm:2.3.12")
    implementation("io.ktor:ktor-server-netty-jvm:2.3.12")

    implementation("io.ktor:ktor-server-content-negotiation-jvm:2.3.12")
    implementation("io.ktor:ktor-serialization-kotlinx-json-jvm:2.3.12")

    implementation("io.ktor:ktor-server-cors-jvm:2.3.12")
    implementation("io.ktor:ktor-server-status-pages-jvm:2.3.12")

    // Request validation / call logging — nice-to-have for a REST API.
    implementation("io.ktor:ktor-server-call-logging-jvm:2.3.12")

    // Jsoup: a Java/Kotlin HTML parser library, used here to fetch and
    // parse the target article's HTML server-side.
    implementation("org.jsoup:jsoup:1.17.2")

    implementation("ch.qos.logback:logback-classic:1.5.6")

    testImplementation("io.ktor:ktor-server-tests-jvm:2.3.12")
    testImplementation("org.jetbrains.kotlin:kotlin-test-junit:1.9.24")
}

kotlin {
    jvmToolchain(17)
}
