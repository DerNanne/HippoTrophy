package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.server.ServerAddress.Problem
import java.io.File
import java.net.InetAddress
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ServerAddressTest {
    private fun address(text: String) = (ServerAddress.parse(text) as ServerAddress.Parsed.Address).address
    private fun problem(text: String) = (ServerAddress.parse(text) as? ServerAddress.Parsed.Refused)?.problem

    @Test fun `an address leads to its API`() {
        mapOf(
            "https://hippotrophy.example.com" to "https://hippotrophy.example.com/api/data",
            "  hippotrophy.example.com/ " to "https://hippotrophy.example.com/api/data",
            "HTTPS://hippotrophy.example.com:8443" to "https://hippotrophy.example.com:8443/api/data",
            "https://example.com/training" to "https://example.com/training/api/data",
            "home_server.example.com:443" to "https://home_server.example.com:443/api/data",
            "https://[fd00::1]:8443/my training" to "https://[fd00::1]:8443/my%20training/api/data",
            "https://bücher.example.com" to "https://xn--bcher-kva.example.com/api/data",
        ).forEach { (typed, url) -> assertEquals(url, address(typed).api("data")) }
    }

    @Test fun `it is shown without the slash`() = assertEquals("https://hippotrophy.example.com", address("hippotrophy.example.com/").text)

    @Test fun `a password crosses no network in the open`() {
        for (open in listOf("http://hippotrophy.example.com", "http://localhost.example.com", "http://10.0.2.2:8080", "http://", "ftp://localhost")) {
            assertEquals(open, Problem.NotHTTPS, problem(open))
        }
        for (local in listOf("http://localhost:8080", "http://127.0.0.1:8080", "http://[::1]:8080")) assertEquals(local, address(local).text)
        assertEquals("localhost", address("http://LocalHost:8080").host)
    }

    @Test fun `what is no address is refused`() {
        assertEquals(Problem.Empty, problem(" "))
        for (text in listOf("https://", "https://alex:secret@example.com", "https://example.com/?a=b", "https://example.com/#top", "https://a b", "example.com:99999", "https://fd00::1")) {
            assertEquals(text, Problem.Invalid, problem(text))
        }
    }

    /** What Android lets pass in the open is what an address may be, and nothing else. */
    @Test fun `the network configuration has the same rule`() {
        val file = File("src/main/res/xml/network_security_config.xml")
        val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file)
        fun elements(name: String) = document.getElementsByTagName(name).let { all -> (0 until all.length).map { all.item(it) as org.w3c.dom.Element } }
        assertEquals("false", elements("base-config").single().getAttribute("cleartextTrafficPermitted"))
        assertEquals(setOf("system", "user"), elements("certificates").map { it.getAttribute("src") }.toSet())
        val domains = elements("domain")
        assertTrue(domains.all { it.getAttribute("includeSubdomains") == "false" })
        for (domain in domains) address("http://${domain.textContent}")
        assertEquals(setOf("localhost", "127.0.0.1", "[::1]", "::1"), domains.map { it.textContent }.toSet() + "::1")
    }
}

class LocalNetworkTest {
    private fun ip(text: String): InetAddress = InetAddress.getByName(text)

    @Test fun `what Android calls local needs its permission`() {
        for (local in listOf("10.0.2.2", "172.16.0.1", "172.31.255.1", "192.168.178.20", "169.254.1.1", "100.64.0.1", "100.127.0.1", "fe80::1", "fd12::1")) {
            assertTrue(local, LocalNetwork.isLocal("server.example.com", listOf(ip(local))))
        }
        for (far in listOf("93.184.216.34", "172.32.0.1", "100.128.0.1", "2001:db8::1")) {
            assertFalse(far, LocalNetwork.isLocal("server.example.com", listOf(ip(far))))
        }
        assertTrue("one of them is enough", LocalNetwork.isLocal("server.example.com", listOf(ip("93.184.216.34"), ip("192.168.0.2"))))
        assertTrue("known only there", LocalNetwork.isLocal("server.lan", null))
        assertTrue(LocalNetwork.isLocal("server.local", listOf(ip("93.184.216.34"))))
    }

    @Test fun `a global IPv6 address may be in the same house`() {
        assertTrue(LocalNetwork.mayBeLocal("server.example.com", listOf(ip("2001:db8::1"))))
        assertFalse(LocalNetwork.mayBeLocal("server.example.com", listOf(ip("93.184.216.34"))))
    }
}
