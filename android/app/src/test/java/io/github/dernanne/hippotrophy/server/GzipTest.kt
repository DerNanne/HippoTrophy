package io.github.dernanne.hippotrophy.server

import java.util.Base64
import kotlin.experimental.xor
import kotlin.random.Random
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class GzipTest {
    private val text = "Three sets of eight. ".repeat(5_000).encodeToByteArray()

    @Test fun `what is packed unpacks to the same`() {
        for (data in listOf(ByteArray(0), ByteArray(1), text, Random(1).nextBytes(200_000))) {
            val packed = Gzip.pack(data)
            assertArrayEquals("the server looks at these two", byteArrayOf(0x1f, 0x8b.toByte()), packed.copyOf(2))
            assertArrayEquals(data, Gzip.unpack(packed))
        }
        assertTrue(Gzip.pack(text).size < text.size / 20)
    }

    /** Made by `gzip -9` from a file named `note.txt`: with a name and a time in its header. */
    @Test fun `what another program packed unpacks too`() {
        val packed = Base64.getDecoder().decode("H4sICLBTVmkCA25vdGUudHh0AAvJKEpNVShOLSlWyE9TSM1MzyjR4wIAB0F+HBUAAAA=")
        assertEquals("Three sets of eight.\n", Gzip.unpack(packed).decodeToString())
    }

    @Test fun `a damaged one is said to be`() {
        val packed = Gzip.pack(text)
        fun turning(at: Int) = packed.copyOf().also { it[at] = it[at] xor 0x55 }
        val damaged = listOf(
            ByteArray(0), byteArrayOf(0x1f, 0x8b.toByte()), "{}".encodeToByteArray(), packed.copyOf(packed.size - 20), turning(packed.size / 2),
            turning(packed.size - 6), packed.copyOf(18), packed.copyOf(packed.size - 1),
        )
        for (data in damaged) assertThrows(Gzip.Problem.Damaged::class.java) { Gzip.unpack(data) }
    }

    @Test fun `a small one cannot fill the memory`() {
        val packed = Gzip.pack(ByteArray(10_000_000))
        assertTrue(packed.size < 50_000)
        assertThrows(Gzip.Problem.TooLarge::class.java) { Gzip.unpack(packed, upTo = 1_000_000) }
        assertEquals(10_000_000, Gzip.unpack(packed, upTo = 10_000_000).size)
    }
}
