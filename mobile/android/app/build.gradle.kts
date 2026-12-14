import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "br.com.ponto.ponto_colaborador"
    // flutter_local_notifications 23 exige compilar com o SDK 37 ou mais novo.
    // Só muda contra qual SDK se compila; minSdk e targetSdk continuam os do Flutter.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Exigido pelo flutter_local_notifications (avisos agendados).
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // Mesmo padrão do tablet (br.com.ponto.ponto_terminal). Trocar o ID faz o
        // Android tratar como outro app: a versão demo precisa ser desinstalada.
        applicationId = "br.com.ponto.ponto_colaborador"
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

    // Assinatura de RELEASE. A chave e as senhas nunca ficam no repositório:
    //  - no GitHub Actions vêm de variáveis de ambiente (secrets do ambiente
    //    "production");
    //  - nesta máquina, de android/key.properties (ignorado pelo git).
    // Sem nenhum dos dois, o release é assinado com a chave de debug, só para
    // `flutter run --release` e testes locais.
    val keyProps = Properties().apply {
        val file = rootProject.file("key.properties")
        if (file.exists()) file.inputStream().use { load(it) }
    }
    fun signingValue(env: String, prop: String): String? =
        System.getenv(env)?.takeIf { it.isNotBlank() } ?: keyProps.getProperty(prop)?.takeIf { it.isNotBlank() }

    val releaseStoreFile = signingValue("ANDROID_KEYSTORE_PATH", "storeFile")
    val releaseStorePassword = signingValue("ANDROID_KEYSTORE_PASSWORD", "storePassword")
    val releaseKeyAlias = signingValue("ANDROID_KEY_ALIAS", "keyAlias")
    val releaseKeyPassword = signingValue("ANDROID_KEY_PASSWORD", "keyPassword")
    val hasReleaseKey = listOf(releaseStoreFile, releaseStorePassword, releaseKeyAlias, releaseKeyPassword).all { it != null }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(releaseStoreFile!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
            // Regras do R8 (ML Kit precisa delas para funcionar no release).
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Chegada ao local: geofence do sistema (Google Play Services).
    implementation("com.google.android.gms:play-services-location:21.3.0")
}
