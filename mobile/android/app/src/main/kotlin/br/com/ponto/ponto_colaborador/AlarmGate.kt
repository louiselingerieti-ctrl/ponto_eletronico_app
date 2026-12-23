package br.com.ponto.ponto_colaborador

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/**
 * Na hora de o alarme tocar, pergunta ao servidor se o ponto já foi batido (no
 * tablet, por exemplo): o celular não fica sabendo disso sozinho. A regra é a
 * mesma do app, em Dart (alarmGate, em work_manager_refresh.dart), e roda sem
 * tela. Sem resposta em [ANSWER_MS], ou com qualquer falha, o alarme TOCA.
 */
object AlarmGate {
    private const val TAG = "AlarmGate"
    private const val CHANNEL = "br.com.ponto.colaborador/alarm-gate"
    private const val LIBRARY = "package:casa_futuro_colaborador/integration/device/work_manager_refresh.dart"
    private const val ENTRYPOINT = "alarmGate"
    private const val PREFIX = "alarme:"

    /** O Android dá 10 s a quem recebe o alarme; sobra tempo para tocar. */
    private const val ANSWER_MS = 6_000L

    /** Resposta atrasada ainda vale: o Dart apaga o alarme que já toca. */
    private const val ENGINE_MS = 20_000L

    /** O conteúdo do alarme, ou null quando não há o que conferir (lembrete, aviso parado, alarme de versão antiga). */
    fun payloadToCheck(scheduled: Intent): String? = try {
        val payload = JSONObject(scheduled.getStringExtra("notificationDetails") ?: "{}").optString("payload")
        val alarm = if (payload.startsWith(PREFIX)) JSONObject(payload.removePrefix(PREFIX)) else null
        payload.takeIf { alarm != null && (alarm.has("target") || alarm.has("exit")) }
    } catch (e: Exception) {
        null
    }

    /** Chamar na thread principal. [answer] é chamado uma vez só, na mesma thread. */
    fun ask(context: Context, payload: String, answer: (punched: Boolean) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        var answered = false
        fun reply(punched: Boolean) {
            if (answered) return
            answered = true
            answer(punched)
        }
        var engine: FlutterEngine? = null
        fun close() {
            engine?.destroy()
            engine = null
        }
        main.postDelayed({ reply(false) }, ANSWER_MS)
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            if (!loader.initialized()) loader.startInitialization(context)
            loader.ensureInitializationCompleteAsync(context, null, main) {
                try {
                    val started = FlutterEngine(context)
                    engine = started
                    MethodChannel(started.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
                        when (call.method) {
                            "payload" -> result.success(payload)
                            "answer" -> {
                                result.success(null)
                                reply(call.arguments == true)
                                // Fora da chamada que veio do próprio motor.
                                main.post { close() }
                            }
                            else -> result.notImplemented()
                        }
                    }
                    started.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), LIBRARY, ENTRYPOINT))
                    main.postDelayed({ close() }, ENGINE_MS)
                } catch (e: Throwable) {
                    failed(e)
                    reply(false)
                    close()
                }
            }
        } catch (e: Throwable) {
            failed(e)
            reply(false)
        }
    }

    private fun failed(e: Throwable) {
        Log.w(TAG, "não deu para conferir o ponto: ${e.javaClass.simpleName}")
    }
}
