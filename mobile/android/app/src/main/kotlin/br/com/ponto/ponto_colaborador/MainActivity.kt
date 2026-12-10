package br.com.ponto.ponto_colaborador

import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showOverLockIfAlarm(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        showOverLockIfAlarm(intent)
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
                    "unlock" -> {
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
                        if (locked) moveTaskToBack(true)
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
    }

    private companion object {
        const val UPDATE_CHANNEL = "br.com.ponto.colaborador/update"
        const val ALARM_CHANNEL = "br.com.ponto.colaborador/alarm"
        const val UPDATES_DIR = "updates"
    }
}
