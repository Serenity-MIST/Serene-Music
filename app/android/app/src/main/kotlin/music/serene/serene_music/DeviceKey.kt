package music.serene.serene_music

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * This phone's own 32-byte key. It is stored only wrapped by a key that never
 * leaves Android's key store, and is left out of backups. Never log it.
 */
object DeviceKey {
    private const val STORE = "AndroidKeyStore"
    private const val ALIAS = "serene_device_key"
    private const val PREFS = "serene_device_key" // named in backup_rules.xml and data_extraction_rules.xml

    @Synchronized
    fun get(c: Context): String {
        val prefs = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        val iv = prefs.getString("iv", null)
        val data = prefs.getString("data", null)
        val wrap = store.getKey(ALIAS, null) as? SecretKey
        if (iv != null && data != null && wrap != null) {
            try {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, wrap, GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP)))
                return Base64.encodeToString(cipher.doFinal(Base64.decode(data, Base64.NO_WRAP)), Base64.NO_WRAP)
            } catch (_: AEADBadTagException) {
                // The wrapped bytes are not from this key: they can never be read again.
            } catch (_: InvalidKeyException) {
                // The wrapping key was made invalid. Any other error is passing: it is
                // thrown, so a good key is never replaced because of a bad moment.
            }
        }
        val wrapping = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
            init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            generateKey()
        }
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrapping)
        val wrapped = cipher.doFinal(key)
        // Saved before it is used: a key lost at once would lock what it encrypted.
        val saved = prefs.edit()
            .putString("iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
            .putString("data", Base64.encodeToString(wrapped, Base64.NO_WRAP))
            .commit()
        check(saved) { "not saved" }
        return Base64.encodeToString(key, Base64.NO_WRAP)
    }
}
