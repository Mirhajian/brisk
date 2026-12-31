import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyProperties = Properties()
val keyPropertiesFile = rootProject.file("key.properties")
if (keyPropertiesFile.isFile) {
    FileInputStream(keyPropertiesFile).use { keyProperties.load(it) }
}

fun resolveSigningValue(envName: String, propName: String): String? {
    val fromEnv = System.getenv(envName)?.trim()
    if (!fromEnv.isNullOrEmpty()) return fromEnv
    val fromProp = keyProperties.getProperty(propName)?.trim()
    if (!fromProp.isNullOrEmpty()) return fromProp
    return null
}

val releaseStorePath = resolveSigningValue("BRISK_KEYSTORE_PATH", "storeFile")
val releaseStorePassword = resolveSigningValue("BRISK_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = resolveSigningValue("BRISK_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = resolveSigningValue("BRISK_KEY_PASSWORD", "keyPassword")
val releaseStoreFile = releaseStorePath?.let { File(it) }
val hasReleaseSigning = releaseStoreFile != null &&
    releaseStoreFile.isFile &&
    !releaseStorePassword.isNullOrEmpty() &&
    !releaseKeyAlias.isNullOrEmpty() &&
    !releaseKeyPassword.isNullOrEmpty()

val isReleaseTaskRequested = gradle.startParameter.taskNames.any { task ->
    task.contains("Release", ignoreCase = true)
}

if (isReleaseTaskRequested && !hasReleaseSigning) {
    val missing = mutableListOf<String>()
    if (releaseStorePath.isNullOrEmpty()) {
        missing += "BRISK_KEYSTORE_PATH (or key.properties storeFile)"
    } else if (releaseStoreFile == null || !releaseStoreFile.isFile) {
        missing += "keystore file not found at BRISK_KEYSTORE_PATH"
    }
    if (releaseStorePassword.isNullOrEmpty()) missing += "BRISK_KEYSTORE_PASSWORD"
    if (releaseKeyAlias.isNullOrEmpty()) missing += "BRISK_KEY_ALIAS"
    if (releaseKeyPassword.isNullOrEmpty()) missing += "BRISK_KEY_PASSWORD"
    throw GradleException(
        "Android release signing credentials are missing (${missing.joinToString(", ")}). " +
            "Refusing to fall back to debug signing."
    )
}

gradle.taskGraph.whenReady {
    val runsRelease = allTasks.any { task ->
        task.project == project && task.name.contains("Release", ignoreCase = true)
    }
    if (runsRelease && !hasReleaseSigning) {
        throw GradleException(
            "Android release signing credentials are missing. Refusing to fall back to debug signing."
        )
    }
}

android {
    namespace = "io.github.mirhajian.brisk"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.mirhajian.brisk"
        minSdk = 24
        targetSdk = 35
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    // Flutter's Gradle plugin resets defaultConfig.ndk.abiFilters to PLATFORM_ABI_LIST
    // during configureAbiWithoutSplits, so explicitly exclude non-arm64-v8a native libs
    // to guarantee release APKs ship only arm64-v8a (32-bit armeabi-v7a and x86_64 unsupported).
    packaging {
        jniLibs {
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86_64/**", "lib/x86/**")
        }
    }

    signingConfigs {
        create("release") {
            if (hasReleaseSigning) {
                storeFile = releaseStoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Release builds require a persistent release keystore; no debug fallback.
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

val rustAbiToTarget = mapOf(
    "arm64-v8a" to "aarch64-linux-android",
    "armeabi-v7a" to "armv7-linux-androideabi",
    "x86_64" to "x86_64-linux-android",
    "x86" to "i686-linux-android",
)

val rustDir: File = layout.projectDirectory.dir("../../rust").asFile
val rustJniLibsDir: File = layout.projectDirectory.dir("src/main/jniLibs").asFile
val configuredRustAbis: List<String> = providers.gradleProperty("brisk.rustAbis")
    .orNull
    ?.split(',')
    ?.map { it.trim() }
    ?.filter { it.isNotEmpty() }
    ?: listOf("arm64-v8a")

val buildRustAndroidLibs = tasks.register("buildRustAndroidLibs") {
    group = "build"
    description = "Compiles brisk_matrix_core Rust library for Android via cargo ndk (release)."

    inputs.property("rustAbis", configuredRustAbis)
    inputs.property("androidNdkHomeEnv", providers.environmentVariable("ANDROID_NDK_HOME").orElse(""))
    inputs.property("androidNdkRootEnv", providers.environmentVariable("ANDROID_NDK_ROOT").orElse(""))
    inputs.property("pathEnv", providers.environmentVariable("PATH").orElse(""))
    inputs.file(File(rustDir, "Cargo.toml"))
    val cargoLock = File(rustDir, "Cargo.lock")
    if (cargoLock.exists()) {
        inputs.file(cargoLock)
    }
    val buildRs = File(rustDir, "build.rs")
    if (buildRs.exists()) {
        inputs.file(buildRs)
    }
    inputs.dir(File(rustDir, "src"))
    outputs.files(configuredRustAbis.map { File(rustJniLibsDir, "$it/libbrisk_matrix_core.so") })

    val fallbackNdkDir: File? = android.ndkDirectory
    val abis = configuredRustAbis
    val localRustDir = rustDir
    val localJniLibsDir = rustJniLibsDir

    doLast {
        fun findExecutable(baseName: String): File? {
            val isWindows = System.getProperty("os.name").lowercase().contains("win")
            val candidates = if (isWindows) listOf("$baseName.exe", baseName) else listOf(baseName)
            val pathEntries = (System.getenv("PATH") ?: "")
                .split(File.pathSeparator)
                .filter { it.isNotBlank() }
            val home = System.getProperty("user.home") ?: System.getenv("HOME") ?: ""
            val cargoBin = if (home.isNotBlank()) File(home, ".cargo/bin").absolutePath else ""
            val searchDirs = (pathEntries + listOf(cargoBin)).filter { it.isNotBlank() }.distinct()
            for (dir in searchDirs) {
                for (name in candidates) {
                    val file = File(dir, name)
                    if (file.isFile && file.canExecute()) {
                        return file
                    }
                }
            }
            return null
        }

        if (abis.isEmpty()) {
            throw GradleException("buildRustAndroidLibs: No Android ABIs configured (brisk.rustAbis is empty).")
        }
        val targetsByAbi = abis.associateWith { abi ->
            rustAbiToTarget[abi] ?: throw GradleException(
                "buildRustAndroidLibs: Unsupported Rust Android ABI '$abi'. Supported: ${rustAbiToTarget.keys.joinToString(", ")}."
            )
        }

        val manifestFile = File(localRustDir, "Cargo.toml")
        if (!manifestFile.isFile) {
            throw GradleException("buildRustAndroidLibs: Missing Rust manifest at ${manifestFile.absolutePath}.")
        }

        val envNdkHome = System.getenv("ANDROID_NDK_HOME")?.takeIf { it.isNotBlank() }
        val envNdkRoot = System.getenv("ANDROID_NDK_ROOT")?.takeIf { it.isNotBlank() }
        val (ndkSource, ndkDir) = when {
            envNdkHome != null -> "ANDROID_NDK_HOME" to File(envNdkHome)
            envNdkRoot != null -> "ANDROID_NDK_ROOT" to File(envNdkRoot)
            fallbackNdkDir != null -> "android.ndkDirectory" to fallbackNdkDir
            else -> throw GradleException(
                "buildRustAndroidLibs: Android NDK not found. Set ANDROID_NDK_HOME or configure android.ndkVersion."
            )
        }
        if (!ndkDir.isDirectory || !File(ndkDir, "toolchains/llvm/prebuilt").isDirectory) {
            throw GradleException(
                "buildRustAndroidLibs: Invalid Android NDK from $ndkSource: '${ndkDir.absolutePath}' " +
                    "(missing toolchains/llvm/prebuilt). Refusing to fall back to stale prebuilt .so files."
            )
        }

        val cargoExe = findExecutable("cargo") ?: throw GradleException(
            "buildRustAndroidLibs: 'cargo' not found on PATH or in ~/.cargo/bin. " +
                "Install Rust (https://rustup.rs) to build Android native libraries."
        )
        val cargoNdkExe = findExecutable("cargo-ndk") ?: throw GradleException(
            "buildRustAndroidLibs: 'cargo-ndk' not found on PATH or in ~/.cargo/bin. " +
                "Install it with: cargo install cargo-ndk"
        )
        val rustupExe = findExecutable("rustup") ?: throw GradleException(
            "buildRustAndroidLibs: 'rustup' not found on PATH or in ~/.cargo/bin. " +
                "Install Rust via rustup to verify Android targets."
        )

        val extraDirs = listOfNotNull(cargoExe.parent, cargoNdkExe.parent, rustupExe.parent).distinct()
        val existingPath = System.getenv("PATH") ?: ""
        val combinedPath = (extraDirs + listOf(existingPath)).filter { it.isNotBlank() }.distinct()
            .joinToString(File.pathSeparator)

        fun runChecked(command: List<String>, description: String): String {
            val pb = ProcessBuilder(command)
                .directory(localRustDir)
                .redirectErrorStream(true)
            pb.environment()["PATH"] = combinedPath
            pb.environment()["ANDROID_NDK_HOME"] = ndkDir.absolutePath
            val process = pb.start()
            val output = StringBuilder()
            process.inputStream.bufferedReader().useLines { lines ->
                lines.forEach { line ->
                    output.appendLine(line)
                    logger.lifecycle(line)
                }
            }
            val exitCode = process.waitFor()
            if (exitCode != 0) {
                val tail = output.toString().lines().takeLast(30).joinToString("\n")
                throw GradleException(
                    "buildRustAndroidLibs: $description failed (exit $exitCode).\n$tail"
                )
            }
            return output.toString()
        }

        val installedTargets = runChecked(
            listOf(rustupExe.absolutePath, "target", "list", "--installed"),
            "rustup target check",
        ).lines().map { it.trim() }.filter { it.isNotEmpty() }.toSet()

        val missingTargets = targetsByAbi.values.filterNot { it in installedTargets }.distinct()
        if (missingTargets.isNotEmpty()) {
            throw GradleException(
                "buildRustAndroidLibs: Missing Rust Android target(s): ${missingTargets.joinToString(", ")}. " +
                    "Install with: rustup target add ${missingTargets.joinToString(" ")}"
            )
        }

        val cmd = mutableListOf(cargoExe.absolutePath, "ndk")
        for (abi in abis) {
            cmd += listOf("-t", abi)
        }
        cmd += listOf(
            "-o", localJniLibsDir.absolutePath,
            "build", "--release",
            "--manifest-path", manifestFile.absolutePath,
        )
        logger.lifecycle("buildRustAndroidLibs: Building ${abis.joinToString(", ")} with NDK ${ndkDir.absolutePath}")
        runChecked(cmd, "cargo ndk release build")

        for (abi in abis) {
            val soFile = File(localJniLibsDir, "$abi/libbrisk_matrix_core.so")
            if (!soFile.isFile || soFile.length() == 0L) {
                throw GradleException(
                    "buildRustAndroidLibs: Expected output missing or empty: ${soFile.absolutePath}"
                )
            }
        }
    }
}

tasks.matching {
    it.name == "preBuild" || (it.name.startsWith("merge") && it.name.endsWith("JniLibFolders"))
}.configureEach {
    dependsOn(buildRustAndroidLibs)
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.appcompat:appcompat:1.7.0")
}

flutter {
    source = "../.."
}
