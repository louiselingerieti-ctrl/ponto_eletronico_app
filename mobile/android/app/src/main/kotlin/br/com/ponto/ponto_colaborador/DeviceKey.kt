package br.com.ponto.ponto_colaborador

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.UnrecoverableKeyException
import java.security.spec.ECGenParameterSpec
import java.util.UUID

/**
 * Chave do aparelho para entrar com a digital (Android 9+).
 *
 * O par P-256 nasce no Android Keystore: a parte privada nunca sai de lá e cada
 * assinatura exige a digital. O app não recebe nada da digital. Cadastrar uma
 * digital nova no celular inutiliza a chave (setInvalidatedByBiometricEnrollment).
 */
object DeviceKey {
    private const val STORE = "AndroidKeyStore"
    private const val PREFIX = "ponto.login."
    private var prompt: CancellationSignal? = null

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            return if (call.method == "status") result.success("unsupported") else result.error("unavailable", null, null)
        }
        try {
            when (call.method) {
                "status" -> result.success(status(activity))
                "create" -> result.success(create())
                "sign" -> sign(activity, alias(call), call.argument<String>("message")!!, call.argument<String>("subtitle"), result)
                "delete" -> {
                    keyStore().deleteEntry(alias(call))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("failed", e.javaClass.simpleName, null)
        }
    }

    /** Só as chaves deste recurso. */
    private fun alias(call: MethodCall): String =
        call.argument<String>("alias")?.takeIf { it.startsWith(PREFIX) } ?: error("alias inválido")

    private fun keyStore(): KeyStore = KeyStore.getInstance(STORE).apply { load(null) }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun status(context: Context): String {
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)) return "unsupported"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val manager = context.getSystemService(BiometricManager::class.java) ?: return "unsupported"
            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            } else {
                @Suppress("DEPRECATION")
                manager.canAuthenticate()
            }
            return when (code) {
                BiometricManager.BIOMETRIC_SUCCESS -> "ready"
                BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> "notEnrolled"
                else -> "unsupported"
            }
        }
        // Android 9: sem consulta própria; sem digital cadastrada, criar a chave falha.
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        return if (keyguard.isDeviceSecure) "ready" else "notEnrolled"
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun create(): Map<String, String> {
        val alias = PREFIX + UUID.randomUUID()
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
            .apply {
                // Digital a cada uso; nunca o PIN do celular.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
                }
            }
            .build()
        val pair = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, STORE).run {
            initialize(spec)
            generateKeyPair()
        }
        return mapOf(
            "alias" to alias,
            "publicKey" to Base64.encodeToString(pair.public.encoded, Base64.NO_WRAP),
            "deviceName" to "${Build.MANUFACTURER} ${Build.MODEL}".trim().take(80).ifEmpty { "Android" },
        )
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun sign(activity: Activity, alias: String, message: String, subtitle: String?, result: MethodChannel.Result) {
        val signature = Signature.getInstance("SHA256withECDSA")
        try {
            val key = keyStore().getKey(alias, null) as? PrivateKey ?: return result.error("changed", null, null)
            signature.initSign(key)
        } catch (e: KeyPermanentlyInvalidatedException) {
            return result.error("changed", null, null)
        } catch (e: UnrecoverableKeyException) {
            return result.error("changed", null, null)
        }

        // Um pedido por vez; cada pedido responde uma vez só.
        prompt?.cancel()
        val cancel = CancellationSignal()
        prompt = cancel
        var done = false
        fun finish(block: () -> Unit) {
            if (done) return
            done = true
            if (prompt === cancel) prompt = null
            block()
        }

        val executor = activity.mainExecutor
        val builder = BiometricPrompt.Builder(activity)
            .setTitle("Entrar com a digital")
            .setNegativeButton("Cancelar", executor) { _, _ -> finish { result.error("cancelled", null, null) } }
        if (!subtitle.isNullOrBlank()) builder.setSubtitle(subtitle)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        }
        builder.build().authenticate(
            BiometricPrompt.CryptoObject(signature), cancel, executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) = finish {
                    try {
                        val s = auth.cryptoObject!!.signature!!
                        s.update(message.toByteArray(Charsets.UTF_8))
                        result.success(Base64.encodeToString(s.sign(), Base64.NO_WRAP))
                    } catch (e: Exception) {
                        result.error("failed", e.javaClass.simpleName, null)
                    }
                }

                override fun onAuthenticationError(code: Int, message: CharSequence?) = finish {
                    val reason = when (code) {
                        BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED,
                        BiometricPrompt.BIOMETRIC_ERROR_CANCELED,
                        BiometricPrompt.BIOMETRIC_ERROR_TIMEOUT -> "cancelled"
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT,
                        BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT -> "lockout"
                        else -> "failed"
                    }
                    result.error(reason, null, null)
                }
            },
        )
    }
}
