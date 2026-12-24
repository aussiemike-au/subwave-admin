package app.equinoxradio.admin

import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume

/**
 * Fingerprint/face/screen-lock gate on launch, and again after the app has been
 * in the background for more than a minute (iOS AppLock). [confirm] is for
 * Tier 3+ Debug actions.
 */
class AppLock {
    var isUnlocked by mutableStateOf(false); private set
    var isAuthenticating by mutableStateOf(false); private set
    var problem by mutableStateOf<String?>(null); private set
    /** Debug builds may continue when the device has no screen lock (the emulator). */
    var canBypass by mutableStateOf(false); private set

    private var backgroundedAt: Long? = null

    suspend fun unlock(activity: FragmentActivity) {
        if (isUnlocked || isAuthenticating) return
        isAuthenticating = true
        try {
            if (evaluate(activity, "Unlock SubWave Admin")) {
                isUnlocked = true
                problem = null
            }
        } finally {
            isAuthenticating = false
        }
    }

    /** A fresh authentication for a disruptive action, regardless of lock state. */
    suspend fun confirm(activity: FragmentActivity, reason: String) = evaluate(activity, reason)

    fun onBackground() { backgroundedAt = System.currentTimeMillis() }

    fun onForeground() {
        backgroundedAt?.let { if (System.currentTimeMillis() - it > RELOCK_AFTER_MS) isUnlocked = false }
        backgroundedAt = null
    }

    fun bypassForDevelopment() {
        if (BuildConfig.DEBUG) isUnlocked = true
    }

    private suspend fun evaluate(activity: FragmentActivity, reason: String): Boolean {
        // WEAK covers strong biometrics too; STRONG|DEVICE_CREDENTIAL isn't allowed on Android 10.
        val authenticators = BIOMETRIC_WEAK or DEVICE_CREDENTIAL
        when (BiometricManager.from(activity).canAuthenticate(authenticators)) {
            BiometricManager.BIOMETRIC_SUCCESS -> Unit
            BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED -> {
                problem = "Set a screen lock (PIN, pattern or fingerprint) on this device to use the app."
                canBypass = BuildConfig.DEBUG
                return false
            }
            else -> {
                problem = "This device can't authenticate."
                canBypass = BuildConfig.DEBUG
                return false
            }
        }
        return suspendCancellableCoroutine { cont ->
            val prompt = BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    if (cont.isActive) cont.resume(true)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    val cancelled = errorCode == BiometricPrompt.ERROR_USER_CANCELED || errorCode == BiometricPrompt.ERROR_CANCELED || errorCode == BiometricPrompt.ERROR_NEGATIVE_BUTTON
                    problem = if (cancelled) null else errString.toString()
                    if (cont.isActive) cont.resume(false)
                }
            })
            prompt.authenticate(
                BiometricPrompt.PromptInfo.Builder()
                    .setTitle(reason)
                    .setAllowedAuthenticators(authenticators)
                    .build()
            )
        }
    }

    private companion object {
        const val RELOCK_AFTER_MS = 60_000L
    }
}
