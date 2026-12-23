package br.com.ponto.ponto_colaborador

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.core.app.AppComponentFactory
import androidx.core.app.NotificationManagerCompat
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import org.json.JSONObject

/**
 * Tela do alarme com o celular EM USO. Nesse caso o Android troca a tela cheia
 * da notificação por uma faixa no alto, que some sozinha enquanto o som segue.
 * Com "Aparecer sobre outros apps" liberado, o app abre a tela do alarme na
 * hora em que ele toca. Sem a permissão, continua só a faixa.
 */
object AlarmWindow {
    /** A tela abriu por cima de outro app: ao fechar, volta para ele. */
    const val EXTRA_OVER = "br.com.ponto.colaborador.OVER_OTHER_APP"
    private const val TAG = "AlarmWindow"

    /** O canal do alarme (o mesmo nome está em local_punch_reminders.dart). */
    private const val ALARM_CHANNEL = "ponto_alarme"
    private const val KEY_ID = "id"
    private const val KEY_PAYLOAD = "payload"

    /** Antes do Android 9 não há como ligar a tela ao alarme: nada a pedir. */
    val supported get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P

    fun allowed(context: Context) = !supported || Settings.canDrawOverlays(context)

    private fun store(context: Context) = context.getSharedPreferences("alarm_window", Context.MODE_PRIVATE)

    /**
     * O alarme que está tocando agora (o payload dele), ou null. O Android não
     * devolve o payload de um aviso já na barra: fica guardado o do último que
     * tocou, e só vale enquanto o aviso dele continua lá.
     */
    fun ringing(context: Context): String? {
        val payload = store(context).getString(KEY_PAYLOAD, null) ?: return null
        val id = store(context).getInt(KEY_ID, 0)
        val active = (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).activeNotifications
        if (active.any { it.id == id && it.notification.channelId == ALARM_CHANNEL }) return payload
        store(context).edit().clear().apply()
        return null
    }

    fun open(context: Context, scheduled: Intent) {
        try {
            val details = JSONObject(scheduled.getStringExtra("notificationDetails") ?: return)
            val payload = details.optString("payload")
            if (!payload.startsWith("alarme:")) return // lembrete ou aviso parado
            store(context).edit().putInt(KEY_ID, details.getInt("id")).putString(KEY_PAYLOAD, payload).apply()
            if (!Settings.canDrawOverlays(context)) return
            // Sem notificação não há som: a tela abriria muda.
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
            // Em ligação, a tela não entra na frente: fica a faixa.
            val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (audio.mode == AudioManager.MODE_IN_CALL || audio.mode == AudioManager.MODE_IN_COMMUNICATION) return
            // O mesmo pedido que a notificação faria ao abrir o app.
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
            context.startActivity(
                launch.setAction("SELECT_NOTIFICATION")
                    .putExtra("notificationId", details.getInt("id"))
                    .putExtra("payload", payload)
                    .putExtra(EXTRA_OVER, !MainActivity.onScreen)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (e: Exception) {
            Log.w(TAG, "tela do alarme não abriu: ${e.javaClass.simpleName}")
        }
    }
}

/**
 * O aviso agendado de sempre e, se for um alarme, também a tela. Antes de um
 * alarme tocar, confere se o ponto já foi batido (ver AlarmGate).
 */
class AlarmWindowReceiver : ScheduledNotificationReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val payload = AlarmGate.payloadToCheck(intent) ?: return ring(context, intent)
        val broadcast = goAsync()
        AlarmGate.ask(context.applicationContext, payload) { punched ->
            try {
                if (!punched) ring(context, intent)
            } finally {
                broadcast.finish()
            }
        }
    }

    private fun ring(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        AlarmWindow.open(context, intent)
    }
}

/**
 * A biblioteca agenda sempre para a classe dela. Trocar aqui, na criação, vale
 * para todos os alarmes, inclusive os já agendados, os adiados e os refeitos
 * depois de reiniciar o celular (Android 9+).
 */
class PontoComponentFactory : AppComponentFactory() {
    override fun instantiateReceiverCompat(cl: ClassLoader, className: String, intent: Intent?): BroadcastReceiver =
        if (className == ScheduledNotificationReceiver::class.java.name) AlarmWindowReceiver()
        else super.instantiateReceiverCompat(cl, className, intent)
}
