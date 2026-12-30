package br.com.ponto.ponto_colaborador

import android.Manifest
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showOverLockIfAlarm(intent)
        if (savedInstanceState == null) noteOverOtherApp(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        showOverLockIfAlarm(intent)
        noteOverOtherApp(intent)
    }

    override fun onStart() {
        super.onStart()
        onScreen = true
    }

    override fun onStop() {
        super.onStop()
        onScreen = false
        // A pessoa saiu da tela: quando voltar, foi ela que abriu o app.
        overOtherApp = false
    }

    /** O alarme abriu por cima de outro app: ao fechar, devolve a pessoa a ele. */
    private var overOtherApp = false

    private fun noteOverOtherApp(intent: Intent?) {
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (intent.getBooleanExtra(AlarmWindow.EXTRA_OVER, false)) overOtherApp = true
    }

    /**
     * O alarme do ponto abriu o app (tela cheia): acende a tela e aparece por
     * cima da tela bloqueada, como o despertador. Só nesse caso: abrir o app
     * de outro jeito continua pedindo o desbloqueio normal.
     */
    private fun showOverLockIfAlarm(intent: Intent?) {
        if (intent?.action != "SELECT_NOTIFICATION") return
        if (intent.getStringExtra("payload")?.startsWith("alarme:") != true) return
        setOverLock(true)
    }

    private fun setOverLock(on: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(on)
            setTurnScreenOn(on)
        } else {
            @Suppress("DEPRECATION")
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (on) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    private val keyguard get() = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Alarme do ponto: tela cheia liberada? desbloquear; sair de cima da tela bloqueada.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ALARM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "fullScreenAllowed" -> result.success(
                        if (Build.VERSION.SDK_INT >= 34) {
                            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).canUseFullScreenIntent()
                        } else {
                            true
                        }
                    )
                    // Alarme por cima de outros apps (ver AlarmWindow).
                    "overAppsAllowed" -> result.success(AlarmWindow.allowed(this))
                    "requestOverApps" -> askOverApps(result)
                    "openChannel" -> openChannel(call.argument<String>("id"), result)
                    "ringing" -> result.success(AlarmWindow.ringing(this))
                    "unlock" -> {
                        overOtherApp = false // a pessoa segue no app
                        if (!keyguard.isKeyguardLocked) {
                            setOverLock(false)
                            result.success(true)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            keyguard.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
                                override fun onDismissSucceeded() {
                                    setOverLock(false)
                                    result.success(true)
                                }
                                override fun onDismissCancelled() = result.success(false)
                                override fun onDismissError() = result.success(false)
                            })
                        } else {
                            result.success(false)
                        }
                    }
                    "leave" -> {
                        val locked = keyguard.isKeyguardLocked
                        setOverLock(false)
                        if (locked || overOtherApp) moveTaskToBack(true)
                        overOtherApp = false
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Atualização do app: build instalado, pasta dos APKs, permissão
        // "instalar apps desconhecidos" e a tela "Instalar?" (a pessoa confirma).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "versionCode" -> {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                info.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode.toLong()
                            }
                            result.success(code.toInt())
                        }
                        "dir" -> result.success(File(filesDir, UPDATES_DIR).apply { mkdirs() }.absolutePath)
                        "canInstall" -> result.success(
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                packageManager.canRequestPackageInstalls()
                            } else {
                                @Suppress("DEPRECATION")
                                Settings.Secure.getInt(contentResolver, Settings.Secure.INSTALL_NON_MARKET_APPS, 0) == 1
                            }
                        )
                        "openSettings" -> {
                            val specific = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                            } else {
                                null
                            }
                            // Algumas ROMs não têm a tela específica: cai na de segurança.
                            val intent = specific?.takeIf { it.resolveActivity(packageManager) != null }
                                ?: Intent(Settings.ACTION_SECURITY_SETTINGS)
                            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(null)
                        }
                        "install" -> {
                            val dir = File(filesDir, UPDATES_DIR).canonicalFile
                            val apk = File(call.argument<String>("path") ?: error("path ausente")).canonicalFile
                            // Só APK da pasta de atualizações.
                            if (apk.parentFile != dir || !apk.name.endsWith(".apk") || !apk.isFile) error("arquivo inválido")
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                            startActivity(
                                Intent(Intent.ACTION_VIEW)
                                    .setDataAndType(uri, "application/vnd.android.package-archive")
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("UPDATE_ERROR", e.javaClass.simpleName, null)
                }
            }
        // Abrir uma página do portal (senha, verificação em duas etapas) no
        // navegador do celular. Só https; sem navegador → false (o app copia o link).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BROWSER_CHANNEL)
            .setMethodCallHandler { call, result ->
                val uri = Uri.parse(call.argument<String>("url") ?: "")
                val intent = when (call.method) {
                    "open" -> {
                        if (uri.scheme != "https" || uri.host.isNullOrEmpty()) return@setMethodCallHandler result.success(false)
                        Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE)
                    }
                    // Chave da verificação em duas etapas, no app autenticador.
                    "openAuthenticator" -> {
                        if (uri.scheme != "otpauth" || uri.host != "totp") return@setMethodCallHandler result.success(false)
                        Intent(Intent.ACTION_VIEW, uri)
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                try {
                    startActivity(intent)
                    result.success(true)
                } catch (e: android.content.ActivityNotFoundException) {
                    result.success(false)
                }
            }
        // Entrar com a digital: chave no Android Keystore (ver DeviceKey).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_KEY_CHANNEL)
            .setMethodCallHandler { call, result -> DeviceKey.handle(this, call, result) }
        // Chegada ao local: permissões de localização, áreas no sistema e a fila
        // de entradas/saídas guardada no aparelho (ver PresenceGeofence).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PRESENCE_CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "status" -> result.success(
                            mapOf(
                                "fine" to PresenceGeofence.hasFine(this),
                                "background" to PresenceGeofence.hasBackground(this),
                                "servicesOn" to PresenceGeofence.servicesOn(this),
                                "configured" to PresenceGeofence.configured(this),
                                "watched" to PresenceGeofence.watched(this),
                                "watchedAtMs" to PresenceGeofence.watchedAtMs(this),
                            )
                        )
                        "requestFine" -> askPermissions(
                            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
                            REQUEST_FINE,
                            result,
                        ) { PresenceGeofence.hasFine(this) }
                        // No Android 11+ o sistema leva às Configurações ("Permitir o tempo todo").
                        "requestBackground" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            askPermissions(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), REQUEST_BACKGROUND, result) { PresenceGeofence.hasBackground(this) }
                        } else {
                            result.success(PresenceGeofence.hasFine(this))
                        }
                        "openSettings" -> {
                            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(null)
                        }
                        "start" -> PresenceGeofence.start(this, call.argument<String>("config") ?: error("config ausente")) { ok -> result.success(ok) }
                        "stop" -> {
                            PresenceGeofence.stop(this, call.argument<Boolean>("discard") == true)
                            result.success(null)
                        }
                        "pending" -> result.success(PresenceGeofence.pending(this))
                        "ack" -> {
                            PresenceGeofence.ack(this, call.argument<List<String>>("ids").orEmpty().toSet())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("PRESENCE_ERROR", e.javaClass.simpleName, null)
                }
            }
    }

    private var overAppsWait: MethodChannel.Result? = null

    /** Abre a tela do Android "Aparecer sobre outros apps"; responde na volta. */
    private fun askOverApps(result: MethodChannel.Result) {
        if (AlarmWindow.allowed(this)) return result.success(true)
        overAppsWait?.success(false)
        overAppsWait = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")), REQUEST_OVER_APPS)
        } catch (e: android.content.ActivityNotFoundException) {
            overAppsWait = null
            result.success(false)
        }
    }

    private var channelWait: MethodChannel.Result? = null

    /** Abre os ajustes de um tipo de notificação do app; responde quando a pessoa volta. */
    private fun openChannel(id: String?, result: MethodChannel.Result) {
        if (id == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return result.success(null)
        channelWait?.success(null)
        channelWait = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, id),
                REQUEST_CHANNEL,
            )
        } catch (e: android.content.ActivityNotFoundException) {
            channelWait = null
            result.success(null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_CHANNEL) {
            channelWait?.success(null)
            channelWait = null
        }
        if (requestCode != REQUEST_OVER_APPS) return
        overAppsWait?.success(AlarmWindow.allowed(this))
        overAppsWait = null
    }

    private val permissionWaits = mutableMapOf<Int, Pair<MethodChannel.Result, () -> Boolean>>()

    private fun askPermissions(perms: Array<String>, code: Int, result: MethodChannel.Result, granted: () -> Boolean) {
        if (granted()) return result.success(true)
        // Um pedido de cada tipo por vez: o anterior (se houver) responde "não".
        permissionWaits.remove(code)?.first?.success(false)
        permissionWaits[code] = result to granted
        ActivityCompat.requestPermissions(this, perms, code)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val (result, granted) = permissionWaits.remove(requestCode) ?: return
        result.success(granted())
    }

    companion object {
        /** O app está na tela agora? (o alarme não precisa devolver a pessoa a outro app) */
        @Volatile
        var onScreen = false
            private set

        private const val UPDATE_CHANNEL = "br.com.ponto.colaborador/update"
        private const val ALARM_CHANNEL = "br.com.ponto.colaborador/alarm"
        private const val PRESENCE_CHANNEL = "br.com.ponto.colaborador/presence"
        private const val BROWSER_CHANNEL = "br.com.ponto.colaborador/browser"
        private const val DEVICE_KEY_CHANNEL = "br.com.ponto.colaborador/device-key"
        private const val UPDATES_DIR = "updates"
        private const val REQUEST_FINE = 7101
        private const val REQUEST_BACKGROUND = 7102
        private const val REQUEST_OVER_APPS = 7103
        private const val REQUEST_CHANNEL = 7104
    }
}
