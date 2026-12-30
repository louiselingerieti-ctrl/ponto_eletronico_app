package br.com.ponto.ponto_colaborador

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import androidx.core.content.ContextCompat
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingEvent
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Chegada ao local: o sistema do celular avisa quando ele ENTRA ou SAI de uma
 * área de trabalho (geofence do Google Play Services), mesmo com o app fechado.
 *
 * Guarda SÓ: a área, entrou/saiu e a hora. Nada de coordenadas ou trajeto. Os
 * eventos ficam numa fila no aparelho até o app enviar ao servidor (ao abrir).
 * Não é marcação de ponto.
 *
 * A configuração (organização, vínculo e áreas) fica guardada para recadastrar
 * as áreas depois de reiniciar o celular ou atualizar o app.
 */
object PresenceGeofence {
    private const val PREFS = "presence_geofence"
    private const val KEY_CONFIG = "config"
    private const val KEY_PENDING = "pending"
    /** A configuração que o sistema está vigiando agora, e desde quando. */
    private const val KEY_WATCHED = "watched"
    private const val KEY_WATCHED_AT = "watched_at"
    /** O Android não detecta bem área menor que isso. */
    private const val MIN_RADIUS_M = 150f
    /** Limite do sistema por app. */
    private const val MAX_AREAS = 100
    /** Fila no aparelho: além disso, o mais antigo sai (o app envia ao abrir). */
    private const val MAX_PENDING = 500

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun hasFine(context: Context) =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

    fun hasBackground(context: Context) =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED
        } else {
            hasFine(context)
        }

    fun servicesOn(context: Context): Boolean {
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) lm.isLocationEnabled else lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) || lm.isProviderEnabled(LocationManager.GPS_PROVIDER)
    }

    fun configured(context: Context) = prefs(context).getString(KEY_CONFIG, null) != null

    /** A configuração vigiada agora, ou null se é preciso cadastrar as áreas (de novo). */
    fun watched(context: Context): String? {
        // Sem permissão ou com a localização desligada o sistema pode ter largado as áreas.
        if (!hasFine(context) || !hasBackground(context) || !servicesOn(context)) forgetWatched(context)
        return prefs(context).getString(KEY_WATCHED, null)
    }

    fun watchedAtMs(context: Context): Long = prefs(context).getLong(KEY_WATCHED_AT, 0)

    fun forgetWatched(context: Context) = prefs(context).edit().remove(KEY_WATCHED).remove(KEY_WATCHED_AT).apply()

    private fun pendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, PresenceGeofenceReceiver::class.java).setAction(ACTION_TRANSITION)
        // O sistema completa o Intent com o evento: precisa ser mutável (Android 12+).
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(context, 0, intent, flags)
    }

    /** Guarda a configuração e cadastra as áreas. Chama [done] com true se o sistema aceitou. */
    fun start(context: Context, config: String, done: (Boolean) -> Unit) {
        JSONObject(config).getJSONArray("areas") // estragada: falha aqui, antes de guardar
        prefs(context).edit().putString(KEY_CONFIG, config).apply()
        register(context, done)
    }

    /** Cadastra de novo as áreas guardadas (ao abrir, depois de reiniciar ou atualizar). */
    @SuppressLint("MissingPermission")
    fun register(context: Context, done: (Boolean) -> Unit = {}) {
        val raw = prefs(context).getString(KEY_CONFIG, null)
        forgetWatched(context)
        if (raw == null || !hasFine(context) || !hasBackground(context)) return done(false)
        val areas = JSONObject(raw).getJSONArray("areas")
        val fences = (0 until minOf(areas.length(), MAX_AREAS)).map { i ->
            val a = areas.getJSONObject(i)
            Geofence.Builder()
                .setRequestId(a.getString("id"))
                .setCircularRegion(a.getDouble("latitude"), a.getDouble("longitude"), maxOf(a.getDouble("radiusM").toFloat(), MIN_RADIUS_M))
                .setExpirationDuration(Geofence.NEVER_EXPIRE)
                .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_EXIT)
                .build()
        }
        val client = LocationServices.getGeofencingClient(context)
        val intent = pendingIntent(context)
        client.removeGeofences(intent).addOnCompleteListener {
            if (fences.isEmpty()) return@addOnCompleteListener done(false)
            // Sem gatilho inicial: já estar dentro na hora de ligar não vira "entrou".
            val request = GeofencingRequest.Builder().setInitialTrigger(0).addGeofences(fences).build()
            try {
                client.addGeofences(request, intent)
                    .addOnSuccessListener {
                        // Desligada ou trocada enquanto o sistema respondia: não vale mais.
                        if (prefs(context).getString(KEY_CONFIG, null) == raw) prefs(context).edit().putString(KEY_WATCHED, raw).putLong(KEY_WATCHED_AT, System.currentTimeMillis()).apply()
                        done(true)
                    }
                    .addOnFailureListener { done(false) }
            } catch (_: SecurityException) {
                done(false)
            }
        }
    }

    /** Desliga: tira as áreas do sistema e esquece a configuração. [discard] também apaga a fila (ao sair da conta). */
    fun stop(context: Context, discard: Boolean) {
        LocationServices.getGeofencingClient(context).removeGeofences(pendingIntent(context))
        val edit = prefs(context).edit().remove(KEY_CONFIG).remove(KEY_WATCHED).remove(KEY_WATCHED_AT)
        if (discard) edit.remove(KEY_PENDING)
        edit.apply()
    }

    @Synchronized
    fun append(context: Context, areaIds: List<String>, transition: String, observedAtMs: Long) {
        val raw = prefs(context).getString(KEY_CONFIG, null) ?: return
        val config = JSONObject(raw)
        val pending = JSONArray(prefs(context).getString(KEY_PENDING, "[]"))
        for (areaId in areaIds) {
            pending.put(
                JSONObject()
                    .put("id", UUID.randomUUID().toString())
                    .put("tenantId", config.getString("tenantId"))
                    .put("employmentLinkId", config.getString("employmentLinkId"))
                    .put("areaId", areaId)
                    .put("transition", transition)
                    .put("observedAtMs", observedAtMs)
            )
        }
        val trimmed = JSONArray()
        for (i in maxOf(0, pending.length() - MAX_PENDING) until pending.length()) trimmed.put(pending.get(i))
        prefs(context).edit().putString(KEY_PENDING, trimmed.toString()).commit()
    }

    @Synchronized
    fun pending(context: Context): String = prefs(context).getString(KEY_PENDING, "[]")!!

    /** Tira da fila os eventos que o servidor já respondeu. */
    @Synchronized
    fun ack(context: Context, ids: Set<String>) {
        val pending = JSONArray(prefs(context).getString(KEY_PENDING, "[]"))
        val kept = JSONArray()
        for (i in 0 until pending.length()) {
            val e = pending.getJSONObject(i)
            if (e.getString("id") !in ids) kept.put(e)
        }
        prefs(context).edit().putString(KEY_PENDING, kept.toString()).commit()
    }

    const val ACTION_TRANSITION = "br.com.ponto.colaborador.PRESENCE_TRANSITION"
}

/** Recebe do sistema a entrada ou saída de uma área e põe na fila do aparelho. */
class PresenceGeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent) ?: return
        // Erro (ex.: localização desligada): o sistema tira as áreas; o app recadastra ao abrir.
        if (event.hasError()) return PresenceGeofence.forgetWatched(context)
        val transition = when (event.geofenceTransition) {
            Geofence.GEOFENCE_TRANSITION_ENTER -> "enter"
            Geofence.GEOFENCE_TRANSITION_EXIT -> "exit"
            else -> return
        }
        val ids = event.triggeringGeofences?.map { it.requestId }.orEmpty()
        if (ids.isEmpty()) return
        // Hora da leitura que disparou o aviso; sem ela, a hora do recebimento.
        val at = event.triggeringLocation?.time?.takeIf { it > 0 } ?: System.currentTimeMillis()
        PresenceGeofence.append(context, ids, transition, at)
    }
}

/** Depois de reiniciar o celular ou atualizar o app, o sistema esquece as áreas: cadastra de novo. */
class PresenceBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                if (!PresenceGeofence.configured(context)) return
                val pending = goAsync()
                PresenceGeofence.register(context) { pending.finish() }
            }
        }
    }
}
