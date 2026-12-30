package io.github.dernanne.hippotrophy.server

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import java.io.IOException
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress

/**
 * Which servers Android 17 calls local: an app needs a permission for them,
 * and without it simply gets no answer.
 */
object LocalNetwork {
    /** Null where nobody could say what is behind a name: then it may be local too, as the name itself may be known only there. */
    fun isLocal(host: String, addresses: List<InetAddress>?): Boolean = when {
        addresses.isNullOrEmpty() -> true
        host.endsWith(".local") -> true
        else -> addresses.any(::isLocal)
    }

    /** The same with doubt: whether a global IPv6 address is in the same house, only the router knows. */
    fun mayBeLocal(host: String, addresses: List<InetAddress>?): Boolean = isLocal(host, addresses) || addresses.orEmpty().any { it is Inet6Address }

    private fun isLocal(address: InetAddress): Boolean = when (address) {
        is Inet4Address -> {
            val (first, second) = address.address.map { it.toInt() and 0xff }
            address.isSiteLocalAddress || address.isLinkLocalAddress || (first == 100 && second in 64..127)
        }
        is Inet6Address -> address.isLinkLocalAddress || (address.address[0].toInt() and 0xfe) == 0xfc
        else -> false
    }
}

/** Whether this phone lets the app into the local network. */
class LocalNetworkAccess(private val context: Context) {
    /** Android knows no such permission before version 17. */
    val isMissing: Boolean
        get() = Build.VERSION.SDK_INT >= 37 && context.checkSelfPermission(PERMISSION) != PackageManager.PERMISSION_GRANTED

    /** To be asked for before the app goes to this server. Looks the name up, so not for the main thread. */
    fun isMissingFor(host: String): Boolean = isMissing(host, LocalNetwork::isLocal)

    /** Whether that may be why this server was not reached. */
    fun mayKeepFrom(host: String): Boolean = isMissing(host, LocalNetwork::mayBeLocal)

    private fun isMissing(host: String, isLocal: (String, List<InetAddress>?) -> Boolean): Boolean {
        if (!isMissing) return false
        val addresses = try { InetAddress.getAllByName(host).toList() } catch (_: IOException) { null }
        // This phone itself is in no network.
        return addresses?.all { it.isLoopbackAddress } != true && isLocal(host, addresses)
    }

    companion object {
        const val PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
    }
}
