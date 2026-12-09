package com.example.cash_radar

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

internal class FastLoginKeys(private val activity: FragmentActivity, messenger: BinaryMessenger) {
    private val executor = ContextCompat.getMainExecutor(activity)
    private var prompt: BiometricPrompt? = null

    init {
        MethodChannel(messenger, "cashradar/fast-login").setMethodCallHandler(::handle)
    }

    private val installation = activity.getSharedPreferences("cashradar_fast_login_v1", Context.MODE_PRIVATE)

    private fun project(call: MethodCall): String {
        val value = requireNotNull(call.argument<String>("project"))
        require(value.length in 1..255)
        return value
    }

    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun encoded(bytes: ByteArray): String =
        Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)

    private fun alias(call: MethodCall): String {
        val id = requireNotNull(call.argument<String>("id"))
        require(id.matches(Regex("[0-9a-f-]{36}")))
        val kind = requireNotNull(call.argument<String>("kind"))
        require(kind == "pin" || kind == "biometric")
        return "cashradar_fast_login_v1_${kind}_${id}"
    }

    private fun biometricAvailable() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
        BiometricManager.from(activity).canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) ==
        BiometricManager.BIOMETRIC_SUCCESS

    private fun create(alias: String, biometric: Boolean, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || (biometric && !biometricAvailable())) {
            result.error("unsupported", null, null)
            return
        }
        val keyStore = store()
        require(!keyStore.containsAlias(alias))
        val settings = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
        if (biometric) {
            settings.setUserAuthenticationRequired(true)
                .setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
                .setInvalidatedByBiometricEnrollment(true)
        }
        try {
            val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
            generator.initialize(settings.build())
            val pair = generator.generateKeyPair()
            val info = KeyFactory.getInstance(pair.private.algorithm, "AndroidKeyStore")
                .getKeySpec(pair.private, KeyInfo::class.java)
            @Suppress("DEPRECATION")
            val hardware = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                info.securityLevel in setOf(KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT, KeyProperties.SECURITY_LEVEL_STRONGBOX)
            } else {
                info.isInsideSecureHardware
            }
            if (!hardware || (biometric && !info.isUserAuthenticationRequirementEnforcedBySecureHardware)) {
                keyStore.deleteEntry(alias)
                result.error("hardware_required", null, null)
                return
            }
            result.success(encoded(pair.public.encoded))
        } catch (error: Exception) {
            keyStore.deleteEntry(alias)
            throw error
        }
    }

    fun cancel() {
        prompt?.cancelAuthentication()
    }

    private fun sign(call: MethodCall, result: MethodChannel.Result) {
        val biometric = call.argument<String>("kind") == "biometric"
        if (biometric && !biometricAvailable()) {
            result.error("biometric_unavailable", null, null)
            return
        }
        val message = requireNotNull(call.argument<ByteArray>("message"))
        require(message.size in 1..1024)
        val key = store().getKey(alias(call), null) as? PrivateKey
        if (key == null) {
            result.error("key_invalidated", null, null)
            return
        }
        val signature = Signature.getInstance("SHA256withECDSA").apply { initSign(key) }
        if (!biometric) {
            signature.update(message)
            result.success(encoded(signature.sign()))
            return
        }
        if (prompt != null) {
            result.error("busy", null, null)
            return
        }
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                prompt = null
                val cancelled = errorCode in setOf(
                    BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                    BiometricPrompt.ERROR_USER_CANCELED,
                    BiometricPrompt.ERROR_CANCELED,
                )
                result.error(if (cancelled) "cancelled" else "biometric_unavailable", null, null)
            }

            override fun onAuthenticationSucceeded(authentication: BiometricPrompt.AuthenticationResult) {
                prompt = null
                try {
                    val confirmed = requireNotNull(authentication.cryptoObject?.signature)
                    confirmed.update(message)
                    result.success(encoded(confirmed.sign()))
                } catch (_: Exception) {
                    result.error("key_invalidated", null, null)
                }
            }
        }
        val options = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Быстрый вход в CashRadar")
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .setNegativeButtonText("Отмена")
            .build()
        val biometricPrompt = BiometricPrompt(activity, executor, callback)
        prompt = biometricPrompt
        try {
            biometricPrompt.authenticate(options, BiometricPrompt.CryptoObject(signature))
        } catch (error: Exception) {
            prompt = null
            throw error
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "readRecord" -> result.success(installation.getString(project(call), null))
                "writeRecord" -> {
                    val record = requireNotNull(call.argument<String>("record"))
                    require(record.length <= 512)
                    // A killed process must still see the enrollment marker before Auth initializes.
                    check(installation.edit().putString(project(call), record).commit())
                    result.success(null)
                }
                "removeRecord" -> {
                    check(installation.edit().remove(project(call)).commit())
                    result.success(null)
                }
                "supported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
                "biometricAvailable" -> result.success(biometricAvailable())
                "create" -> create(alias(call), call.argument<String>("kind") == "biometric", result)
                "sign" -> sign(call, result)
                "delete" -> {
                    store().deleteEntry(alias(call))
                    result.success(null)
                }
                "cancel" -> {
                    cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: KeyPermanentlyInvalidatedException) {
            result.error("key_invalidated", null, null)
        } catch (_: Exception) {
            result.error("keystore_error", null, null)
        }
    }
}
