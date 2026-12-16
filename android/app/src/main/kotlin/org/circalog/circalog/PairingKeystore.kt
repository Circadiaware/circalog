package org.circalog.circalog

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.util.Arrays
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Wraps a Snow-generated identity in a non-exportable AndroidKeyStore AES-GCM
 * key. Only the IV and authenticated ciphertext are written to app-private
 * storage. If AndroidKeyStore or an existing wrapped identity cannot be
 * opened, the call fails; there is no plaintext fallback.
 */
class PairingKeystore(context: Context, messenger: BinaryMessenger) {
    companion object {
        private const val PROVIDER = "AndroidKeyStore"
        private const val ALIAS = "circalog.pairing.identity.v1"
        private const val FILE = "identity.bin"
        private const val VERSION = 1
        private const val GCM_TAG_BITS = 128
    }

    private val app = context.applicationContext
    private val channel = MethodChannel(messenger, "org.circalog/pairing_keystore")

    init {
        channel.setMethodCallHandler { call, reply ->
            try {
                val directory = call.argument<String>("directory")
                if (directory.isNullOrBlank()) {
                    reply.error("keystore", "Protected key storage needs a private directory.", null)
                    return@setMethodCallHandler
                }
                val target = File(directory, FILE)
                when (call.method) {
                    "exists" -> reply.success(target.isFile)
                    "store" -> {
                        val clear = call.argument<ByteArray>("clear")
                        val public = call.argument<ByteArray>("publicKey")
                        if (clear == null || clear.size != 32 || public == null || public.size != 32) {
                            reply.error("keystore", "The generated identity is invalid.", null)
                            return@setMethodCallHandler
                        }
                        if (target.exists()) {
                            reply.error("exists", "An identity is already protected here.", null)
                            return@setMethodCallHandler
                        }
                        reply.success(store(directory, clear, public))
                    }
                    "loadPublic" -> {
                        val clear = decode(target)
                        val public = clear.copyOfRange(32, 64)
                        Arrays.fill(clear, 0)
                        reply.success(public)
                    }
                    "unwrap" -> {
                        val clear = decode(target)
                        if (clear.size != 64) {
                            Arrays.fill(clear, 0)
                            reply.error("keystore", "The protected identity is invalid.", null)
                            return@setMethodCallHandler
                        }
                        val out = clear.copyOf()
                        Arrays.fill(clear, 0)
                        reply.success(out)
                    }
                    "clear" -> reply.success(clear(target))
                    else -> reply.notImplemented()
                }
            } catch (_: Throwable) {
                // Never include key material or platform exception details in the reply.
                reply.error("keystore", "Protected pairing key storage is unavailable.", null)
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }

    private fun store(directory: String, privateKey: ByteArray, publicKey: ByteArray): ByteArray {
        val folder = File(directory)
        if (!folder.exists() && !folder.mkdirs()) throw IllegalStateException()
        val target = File(folder, FILE)
        if (target.exists()) throw IllegalStateException()
        val clear = ByteArray(64)
        try {
            System.arraycopy(privateKey, 0, clear, 0, 32)
            System.arraycopy(publicKey, 0, clear, 32, 32)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key(true))
            val iv = cipher.iv
            if (iv == null || iv.isEmpty() || iv.size > 255) throw IllegalStateException()
            val sealed = cipher.doFinal(clear)
            val encoded = ByteArray(2 + iv.size + sealed.size)
            encoded[0] = VERSION.toByte()
            encoded[1] = iv.size.toByte()
            System.arraycopy(iv, 0, encoded, 2, iv.size)
            System.arraycopy(sealed, 0, encoded, 2 + iv.size, sealed.size)
            val temporary = File(folder, "identity.new")
            temporary.outputStream().use { stream ->
                stream.write(encoded)
                stream.flush()
            }
            if (target.exists() || !temporary.renameTo(target)) {
                temporary.delete()
                throw IllegalStateException()
            }
            return publicKey.copyOf()
        } finally {
            Arrays.fill(clear, 0)
            Arrays.fill(privateKey, 0)
        }
    }

    private fun decode(file: File): ByteArray {
        if (!file.isFile) throw IllegalStateException()
        val encoded = file.readBytes()
        if (encoded.size < 2 + 12 + 16 || encoded[0].toInt() != VERSION) throw IllegalStateException()
        val ivLength = encoded[1].toInt() and 0xff
        if (ivLength < 12 || ivLength > 16 || encoded.size <= 2 + ivLength + 16) throw IllegalStateException()
        val iv = encoded.copyOfRange(2, 2 + ivLength)
        val sealed = encoded.copyOfRange(2 + ivLength, encoded.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(GCM_TAG_BITS, iv))
        val clear = cipher.doFinal(sealed)
        Arrays.fill(sealed, 0)
        if (clear.size != 64) {
            Arrays.fill(clear, 0)
            throw IllegalStateException()
        }
        return clear
    }

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance(PROVIDER)
        store.load(null)
        val existing = store.getKey(ALIAS, null) as? SecretKey
        if (existing != null) return existing
        if (!create) throw IllegalStateException()
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        return generator.generateKey()
    }

    private fun clear(target: File): Boolean {
        val temporary = File(target.parentFile, "identity.new")
        if (target.exists() && !target.delete()) throw IllegalStateException()
        if (temporary.exists() && !temporary.delete()) throw IllegalStateException()
        val store = KeyStore.getInstance(PROVIDER)
        store.load(null)
        if (store.containsAlias(ALIAS)) store.deleteEntry(ALIAS)
        if (store.containsAlias(ALIAS)) throw IllegalStateException()
        return !target.exists() && !temporary.exists()
    }
}
