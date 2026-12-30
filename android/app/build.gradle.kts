plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ksp)
}

val repository: File = rootDir.parentFile

/**
 * The build of the iPhone app the catalog here is from, read from its project.
 * In the document that devices share, the catalog of the higher build stands;
 * this app counts builds of its own, which say nothing about the catalog.
 */
val catalogBuild: Int = providers.fileContents(layout.projectDirectory.file("../../HippoTrophy.xcodeproj/project.pbxproj")).asText.map { project ->
    Regex("""buildSettings = \{.*?\n\t\t\t\};""", RegexOption.DOT_MATCHES_ALL).findAll(project).map { it.value }
        .filter { "PRODUCT_BUNDLE_IDENTIFIER = io.github.dernanne.hippotrophy;" in it }
        .map { Regex("""CURRENT_PROJECT_VERSION = (\d+);""").find(it)?.groupValues?.get(1)?.toInt() }
        .distinct().singleOrNull() ?: error("The Xcode project does not say one build number for the iPhone app.")
}.get()

android {
    namespace = "io.github.dernanne.hippotrophy"
    compileSdk { version = release(37) { minorApiLevel = 2 } }
    buildToolsVersion = "37.0.0"
    defaultConfig {
        applicationId = "io.github.dernanne.hippotrophy"
        minSdk = 29
        targetSdk = 37
        versionCode = 3
        versionName = "0.3"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        buildConfigField("int", "CATALOG_BUILD", "$catalogBuild")
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // The iOS app's test backups are the yardstick for this app's import.
    sourceSets["androidTest"].assets.directories += listOf("$repository/export", "$repository/HippoTrophyTests/Backup", "$projectDir/stores")
    // The stand-in for the server, for the tests on this machine and on a device.
    listOf("test", "androidTest").forEach { sourceSets[it].kotlin.directories += "$projectDir/src/sharedTest/java" }
    testOptions.unitTests.all {
        it.systemProperty("repository", repository.path)
        // What the tests read from there. Gradle takes their last result for
        // the current one when nothing it knows of has changed. A file from
        // elsewhere belongs here and in `.github/workflows/android.yml`.
        it.inputs.files(
            fileTree(repository.resolve("export")),
            fileTree(repository.resolve("HippoTrophyTests/Backup")) { include("CoverageBackup*.json", "CoverageBackup*.zip") },
            repository.resolve("HippoTrophy/Catalog/Catalog.json"),
            repository.resolve("HippoTrophy.xcodeproj/project.pbxproj"),
            fileTree("stores"), fileTree("schemas"),
        ).withPropertyName("sharedFiles").withPathSensitivity(PathSensitivity.RELATIVE)
    }
}

ksp { arg("room.schemaLocation", "$projectDir/schemas") }

/** The exercise catalog, its pictograms and the figures of the heat map, taken from the iOS app so there is one of each. */
abstract class SharedAssets : DefaultTask() {
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE) abstract val catalog: RegularFileProperty
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE) abstract val outlines: RegularFileProperty
    @get:InputFiles @get:PathSensitive(PathSensitivity.NAME_ONLY) abstract val pictograms: ConfigurableFileCollection
    @get:OutputDirectory abstract val output: DirectoryProperty

    @TaskAction fun copy() {
        val folder = output.get().asFile
        folder.deleteRecursively()
        folder.resolve("pictograms").mkdirs()
        catalog.get().asFile.copyTo(folder.resolve("Catalog.json"))
        outlines.get().asFile.copyTo(folder.resolve("outlines.json"))
        pictograms.forEach { it.copyTo(folder.resolve("pictograms/${it.name.removePrefix("pictogram-")}")) }
    }
}

val sharedAssets = tasks.register<SharedAssets>("sharedAssets") {
    catalog.set(repository.resolve("HippoTrophy/Catalog/Catalog.json"))
    outlines.set(repository.resolve("export/outlines.json"))
    pictograms.from(fileTree(repository.resolve("HippoTrophy/Resources/Assets.xcassets/Pictograms")) { include("**/*.svg") })
}
androidComponents.onVariants { it.sources.assets?.addGeneratedSourceDirectory(sharedAssets, SharedAssets::output) }

dependencies {
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.material3)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.navigation.compose)
    implementation(libs.room.ktx)
    ksp(libs.room.compiler)
    implementation(libs.serialization.json)
    implementation(libs.coroutines.android)
    implementation(libs.coil.compose)
    implementation(libs.coil.svg)

    testImplementation(libs.junit)
    testImplementation(libs.sqlite.jdbc)
    androidTestImplementation(platform(libs.compose.bom))
    androidTestImplementation(libs.compose.ui.test)
    androidTestImplementation(libs.test.junit)
    androidTestImplementation(libs.test.runner)
    androidTestImplementation(libs.espresso.core)
    debugImplementation(libs.compose.ui.test.manifest)
}
