package io.github.dernanne.hippotrophy.server

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.ProviderException
import java.security.UnrecoverableKeyException
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** One word that is kept on this phone and goes along to no other one. */
interface Secret {
    /** It is not known whether there is one: no reason to take it for none. */
    class Unavailable(cause: Throwable) : Exception("The key store does not answer.", cause)

    fun read(): String?

    /** Null forgets it. */
    fun write(text: String?)
}

/** In a file that no backup and no move to a new phone takes along: put it into `noBackupFilesDir`. */
class LocalFile(file: File) : Secret {
    private val file = AtomicFile(file)

    override fun read(): String? = bytes()?.decodeToString()
    override fun write(text: String?) = put(text?.encodeToByteArray())

    fun bytes(): ByteArray? = try {
        file.readFully()
    } catch (_: FileNotFoundException) {
        null
    }

    fun put(data: ByteArray?) {
        if (data == null) return file.delete()
        val stream = file.startWrite()
        try {
            stream.write(data)
        } catch (e: IOException) {
            file.failWrite(stream)
            throw e
        }
        file.finishWrite(stream)
    }
}

/** The same, sealed with a key that never leaves this phone's key store: a copy of the file is of no use anywhere. */
class SealedFile(file: File, private val alias: String) : Secret {
    private val file = LocalFile(file)

    /** Null also where the key it was sealed with is gone: nobody will ever read it. */
    override fun read(): String? {
        val sealed = file.bytes() ?: return null
        if (sealed.size <= NONCE) return null
        return asking {
            val key = key() ?: return@asking null
            try {
                val cipher = Cipher.getInstance(CIPHER).apply { init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, sealed, 0, NONCE)) }
                cipher.doFinal(sealed, NONCE, sealed.size - NONCE).decodeToString()
            } catch (_: AEADBadTagException) {
                null
            } catch (_: InvalidKeyException) {
                null
            }
        }
    }

    override fun write(text: String?) {
        if (text == null) return file.put(null)
        file.put(
            asking {
                // A new key for every word: the old one opens nothing any more.
                val cipher = Cipher.getInstance(CIPHER).apply { init(Cipher.ENCRYPT_MODE, newKey()) }
                cipher.iv + cipher.doFinal(text.encodeToByteArray())
            },
        )
    }

    private fun key(): SecretKey? = KeyStore.getInstance(STORE).apply { load(null) }.let {
        try {
            it.getKey(alias, null) as? SecretKey
        } catch (_: UnrecoverableKeyException) {
            null
        }
    }

    private fun newKey(): SecretKey = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).apply {
        init(
            KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build(),
        )
    }.generateKey()

    private fun <T> asking(block: () -> T): T = try {
        block()
    } catch (e: GeneralSecurityException) {
        throw Secret.Unavailable(e)
    } catch (e: ProviderException) {
        throw Secret.Unavailable(e)
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val CIPHER = "AES/GCM/NoPadding"
        const val NONCE = 12
        const val TAG_BITS = 128
    }
}
