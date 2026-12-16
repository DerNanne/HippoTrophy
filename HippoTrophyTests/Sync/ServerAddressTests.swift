import Foundation
import Testing
@testable import HippoTrophy

struct ServerAddressTests {
    @Test(arguments: [
        ("https://hippotrophy.example.com", "https://hippotrophy.example.com/api/data"),
        ("  hippotrophy.example.com/ ", "https://hippotrophy.example.com/api/data"),
        ("HTTPS://hippotrophy.example.com:8443", "https://hippotrophy.example.com:8443/api/data"),
        ("https://example.com/training", "https://example.com/training/api/data"),
    ])
    func anAddressLeadsToItsAPI(typed: String, url: String) throws {
        #expect(try ServerAddress.parse(typed).get().api("data").absoluteString == url)
    }

    @Test func itIsShownWithoutTheSlash() throws {
        #expect(try ServerAddress.parse("hippotrophy.example.com/").get().text == "https://hippotrophy.example.com")
    }

    @Test func aPasswordCrossesNoNetworkInTheOpen() throws {
        #expect(throws: ServerAddress.Problem.notHTTPS) { try ServerAddress.parse("http://hippotrophy.example.com", allowsLoopback: true).get() }
        #expect(throws: ServerAddress.Problem.notHTTPS) { try ServerAddress.parse("http://localhost:8080").get() }
        #expect(throws: ServerAddress.Problem.notHTTPS) { try ServerAddress.parse("http://localhost.example.com", allowsLoopback: true).get() }
        for local in ["http://localhost:8080", "http://127.0.0.1:8080", "http://[::1]:8080"] {
            #expect(try ServerAddress.parse(local, allowsLoopback: true).get().text == local)
        }
    }

    @Test func whatIsNoAddressIsRefused() {
        #expect(throws: ServerAddress.Problem.empty) { try ServerAddress.parse(" ").get() }
        for text in ["https://", "https://alex:secret@example.com", "https://example.com/?a=b", "https://example.com/#top"] {
            #expect(throws: ServerAddress.Problem.invalid) { try ServerAddress.parse(text).get() }
        }
    }
}
