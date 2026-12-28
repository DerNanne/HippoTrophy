package io.github.dernanne.hippotrophy.backup

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipException
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/**
 * A backup as it travels: plain JSON without photos, or a ZIP of that JSON as
 * `backup.json` beside the pictures, which the records name by their path.
 */
class BackupPackage(val file: BackupFile, val photos: Map<String, ByteArray> = emptyMap()) {
    val missingPhotoCount: Int get() = file.photoNames.count { it !in photos }

    fun encoded(): ByteArray {
        val json = BackupCoding.json.encodeToString(BackupFile.serializer(), file).toByteArray()
        if (photos.isEmpty()) return json
        val output = ByteArrayOutputStream()
        ZipOutputStream(output).use { zip ->
            // Stored with their sizes up front, the way the iOS app packs them.
            fun add(name: String, data: ByteArray) {
                zip.putNextEntry(
                    ZipEntry(name).apply {
                        method = ZipEntry.STORED
                        size = data.size.toLong()
                        crc = CRC32().apply { update(data) }.value
                        time = file.exportedAt.toEpochMilli()
                    },
                )
                zip.write(data)
            }
            add(FILE_NAME, json)
            photos.forEach { (name, data) -> add(name, data) }
        }
        return output.toByteArray()
    }

    companion object {
        const val FILE_NAME = "backup.json"
        const val PHOTO_FOLDER = "photos/"

        /** More than any backup holds, so a broken or hostile file cannot fill the memory. */
        private const val LARGEST_TOTAL = 256 * 1024 * 1024

        /** The first bytes say which wrapping it is, whatever the file is called. */
        fun read(input: InputStream): BackupPackage {
            val data = input.readLimited(LARGEST_TOTAL)
            val isZip = data.size > 4 && data[0] == 0x50.toByte() && data[1] == 0x4B.toByte() && data[2] == 3.toByte() && data[3] == 4.toByte()
            if (!isZip) return BackupPackage(BackupCoding.read(data.decodeToString()))

            var json: String? = null
            val photos = mutableMapOf<String, ByteArray>()
            var left = LARGEST_TOTAL
            try {
                ZipInputStream(data.inputStream()).use { zip ->
                    while (true) {
                        val entry = zip.nextEntry ?: break
                        if (entry.name != FILE_NAME && !entry.name.startsWith(PHOTO_FOLDER) || entry.isDirectory) continue
                        val content = zip.readLimited(left)
                        left -= content.size
                        if (entry.name == FILE_NAME) json = content.decodeToString() else photos[entry.name] = content
                    }
                }
            } catch (e: ZipException) {
                throw BackupReadException("This ZIP file is damaged or packed in a way the app cannot read.", e)
            }
            val text = json ?: throw BackupReadException("This ZIP file is not a HippoTrophy backup: it has no $FILE_NAME inside.")
            return BackupPackage(BackupCoding.read(text), photos)
        }

        private fun InputStream.readLimited(limit: Int): ByteArray {
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = read(buffer)
                if (count < 0) return output.toByteArray()
                if (output.size() + count > limit) throw BackupReadException("This file is too large for a backup.")
                output.write(buffer, 0, count)
            }
        }
    }
}
