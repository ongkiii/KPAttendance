package com.angkit.kpattendance.core.storage

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.angkit.kpattendance.core.model.ESProSession
import com.angkit.kpattendance.core.model.PortalCredentials
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Android Keystore AES-256-GCM storage for KnowledgePro credentials
 * and secondary ESPro JWT/refresh tokens.
 */
class SecureKeyValueStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    private fun encrypt(plaintext: ByteArray): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        val combined = ByteArray(1 + iv.size + ciphertext.size)
        combined[0] = iv.size.toByte()
        System.arraycopy(iv, 0, combined, 1, iv.size)
        System.arraycopy(ciphertext, 0, combined, 1 + iv.size, ciphertext.size)
        return Base64.encodeToString(combined, Base64.NO_WRAP)
    }

    private fun decrypt(encoded: String): ByteArray? =
        runCatching {
            val combined = Base64.decode(encoded, Base64.NO_WRAP)
            val ivLen = combined[0].toInt() and 0xFF
            if (ivLen <= 0 || combined.size <= 1 + ivLen) return null
            val iv = combined.copyOfRange(1, 1 + ivLen)
            val ciphertext = combined.copyOfRange(1 + ivLen, combined.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
            cipher.doFinal(ciphertext)
        }.getOrNull()

    fun saveCredentials(credentials: PortalCredentials) {
        val raw = json.encodeToString(credentials).toByteArray(Charsets.UTF_8)
        prefs.edit().putString(KEY_KP_CREDENTIALS, encrypt(raw)).apply()
    }

    fun loadCredentials(): PortalCredentials? {
        val enc = prefs.getString(KEY_KP_CREDENTIALS, null) ?: return null
        val bytes = decrypt(enc) ?: return null
        return runCatching {
            json.decodeFromString<PortalCredentials>(bytes.toString(Charsets.UTF_8))
        }.getOrNull()
    }

    fun clearCredentials() {
        prefs.edit().remove(KEY_KP_CREDENTIALS).apply()
    }

    fun saveESProSession(session: ESProSession) {
        val raw = json.encodeToString(session).toByteArray(Charsets.UTF_8)
        prefs.edit().putString(KEY_ESPRO_SESSION, encrypt(raw)).apply()
    }

    fun loadESProSession(): ESProSession? {
        val enc = prefs.getString(KEY_ESPRO_SESSION, null) ?: return null
        val bytes = decrypt(enc) ?: return null
        return runCatching {
            json.decodeFromString<ESProSession>(bytes.toString(Charsets.UTF_8))
        }.getOrNull()
    }

    fun clearESProSession() {
        prefs.edit().remove(KEY_ESPRO_SESSION).apply()
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "kpattendance_keystore_aes256_v1"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val PREFS_NAME = "kp_secure_store"
        private const val KEY_KP_CREDENTIALS = "knowledgepro.portal.credentials"
        private const val KEY_ESPRO_SESSION = "espro.portal.session"
    }
}
