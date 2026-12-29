plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// --- IMPORTS NECESARIOS ---
import java.io.FileInputStream
import java.util.Properties
// -----------------------------------------

// Güemes y los sabores existentes conservan su firma actual.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")

if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// TuSede tiene su propia clave de subida para que sus publicaciones no dependan
// de la clave de Güemes. Este archivo nunca debe subirse al repositorio.
val tuSedeKeystoreProperties = Properties()
val tuSedeKeystorePropertiesFile = rootProject.file("key.tusede.properties")

if (tuSedeKeystorePropertiesFile.exists()) {
    tuSedeKeystoreProperties.load(FileInputStream(tuSedeKeystorePropertiesFile))
}

android {
    namespace = "com.martinguemesfutbol.app" // El namespace principal queda igual
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_1_8
        targetCompatibility = JavaVersion.VERSION_1_8
    }

    kotlinOptions {
        jvmTarget = "1.8"
    }

    sourceSets {
        getByName("main").java.srcDirs("src/main/kotlin")
    }

    defaultConfig {
        // ¡ATENCIÓN! Sacamos el applicationId de acá porque ahora lo define cada "sabor"
        minSdk = 24
        targetSdk = 36
        versionCode = 81
        versionName = "1.1.3"
        multiDexEnabled = true

        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    // =========================================================================
    // --- NUEVO BLOQUE: SOLUCIÓN A BLOQUEO DE ARCHIVOS EN WINDOWS (LINT) ---
    // =========================================================================
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }
    // =========================================================================

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?

            val storeFilePath = keystoreProperties["storeFile"] as String?
            storeFile = if (storeFilePath != null) file(storeFilePath) else null

            storePassword = keystoreProperties["storePassword"] as String?
        }
        create("tuSedeRelease") {
            keyAlias = tuSedeKeystoreProperties["keyAlias"] as String?
            keyPassword = tuSedeKeystoreProperties["keyPassword"] as String?

            val storeFilePath = tuSedeKeystoreProperties["storeFile"] as String?
            storeFile = if (storeFilePath != null) file(storeFilePath) else null

            storePassword = tuSedeKeystoreProperties["storePassword"] as String?
        }
    }

    // ========================================================
    // LA MAGIA MULTIFLAVOR: DEFINIMOS LOS SABORES (FLAVORS)
    // ========================================================
    flavorDimensions += "club"

    productFlavors {
        // SABOR 1: EL CLUB GÜEMES (El original)
        create("guemes") {
            dimension = "club"
            applicationId = "com.martinguemesfutbol.app"
            manifestPlaceholders["appName"] = "Club Martín Güemes"
            signingConfig = signingConfigs.getByName("release")
        }
        
        // SABOR 2: LA DEMO GENÉRICA (El nuevo)
        create("generico") {
            dimension = "club"
            applicationId = "com.prosdodigital.tusede" // Identificador definitivo de TuSede
            manifestPlaceholders["appName"] = "TuSede"
            signingConfig = signingConfigs.getByName("tuSedeRelease")
        }

        // SABOR 3: CLUB FÁTIMA
        create("fatima") {
            dimension = "club"
            applicationId = "com.prosdodigital.fatima"
            manifestPlaceholders["appName"] = "Club Fátima"
            signingConfig = signingConfigs.getByName("release")
        }

        // SABOR 4: CLUB LA LOMA
        create("laloma") {
            dimension = "club"
            applicationId = "com.prosdodigital.laloma"
            manifestPlaceholders["appName"] = "Club La Loma"
            signingConfig = signingConfigs.getByName("release")
        }
    }
    // ========================================================

    buildTypes {
        getByName("release") {
            // Optimizaciones
            isMinifyEnabled = true
            isShrinkResources = false
            proguardFiles(getDefaultProguardFile("proguard-android.txt"), "proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.multidex:multidex:2.0.1") 
}

configurations.all {
    resolutionStrategy {
        force("androidx.browser:browser:1.8.0")
        force("androidx.activity:activity-ktx:1.9.3")
        force("androidx.activity:activity:1.9.3")
        force("androidx.core:core-ktx:1.15.0")
        force("androidx.core:core:1.15.0")
    }
}
