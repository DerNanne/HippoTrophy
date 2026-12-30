package io.github.dernanne.hippotrophy.server

import java.net.IDN

/** An address the user typed for a server of their own, cleaned up. */
class ServerAddress private constructor(
    /**
     * Ends in a slash, so that what is appended goes inside the path the user
     * gave and not beside its last part.
     */
    val url: String,
    /** Without the brackets of an IPv6 one. */
    val host: String,
) {
    enum class Problem { Empty, NotHTTPS, Invalid }

    sealed interface Parsed {
        data class Address(val address: ServerAddress) : Parsed
        data class Refused(val problem: Problem) : Parsed
    }

    /** What the server answers under, beside the web app: `api/data`. */
    fun api(path: String): String = url + "api/" + path

    /** As one would say it: `https://hippotrophy.example.com`. */
    val text: String get() = url.removeSuffix("/")

    override fun equals(other: Any?) = other is ServerAddress && other.url == url
    override fun hashCode() = url.hashCode()
    override fun toString() = text

    companion object {
        /** The only ones for which `res/xml/network_security_config.xml` lets `http` pass. */
        private val loopback = setOf("localhost", "127.0.0.1", "::1")

        private val parts = Regex("""([A-Za-z][A-Za-z0-9+.-]*)://([^/?#]*)([^?#]*)(.*)""")
        private val authority = Regex("""(\[[0-9A-Fa-f:.]+]|[^\s:\[\]@<>"\\^`{|}%]+)(?::(\d{1,5}))?""")
        private const val PLAIN_IN_PATH = "-._~!$&'()*+,;=:@/%"

        /**
         * Without a scheme it is taken as HTTPS; with `http` it is refused,
         * because the password would cross the network as it is. Only for a
         * server on this very device `http` will do: what is sent there
         * crosses no network.
         */
        fun parse(text: String): Parsed {
            val trimmed = text.trim().ifEmpty { return Parsed.Refused(Problem.Empty) }
            val (scheme, place, path, rest) = parts.matchEntire(if ("://" in trimmed) trimmed else "https://$trimmed")?.destructured
                ?: return Parsed.Refused(Problem.Invalid)
            val (typed, port) = authority.matchEntire(place)?.destructured ?: return Parsed.Refused(if (isPlain(scheme)) Problem.NotHTTPS else Problem.Invalid)
            val host = typed.lowercase().removeSurrounding("[", "]")
            if (isPlain(scheme) && !(scheme.equals("http", ignoreCase = true) && host in loopback)) return Parsed.Refused(Problem.NotHTTPS)
            if (rest.isNotEmpty() || (port.isNotEmpty() && port.toInt() !in 1..65535)) return Parsed.Refused(Problem.Invalid)
            // A name with an umlaut goes over the line spelled in ASCII.
            val spelled = if (typed.startsWith("[")) "[$host]" else try { IDN.toASCII(host) } catch (_: IllegalArgumentException) { return Parsed.Refused(Problem.Invalid) }
            val url = scheme.lowercase() + "://" + spelled + (if (port.isEmpty()) "" else ":$port") + escaped(path.removeSuffix("/")) + "/"
            return Parsed.Address(ServerAddress(url, spelled.removeSurrounding("[", "]")))
        }

        private fun isPlain(scheme: String) = !scheme.equals("https", ignoreCase = true)

        private fun escaped(path: String) = path.toByteArray().joinToString("") {
            val char = (it.toInt() and 0xff).toChar()
            if (char in 'a'..'z' || char in 'A'..'Z' || char in '0'..'9' || char in PLAIN_IN_PATH) char.toString() else "%%%02X".format(it)
        }
    }
}
