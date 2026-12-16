import Foundation
import Testing
@testable import HippoTrophy

struct GzipTests {
    private let text = Data(String(repeating: "Three sets of eight. ", count: 5_000).utf8)

    @Test func whatIsPackedUnpacksToTheSame() throws {
        for data in [Data(), Data([0]), text, Data((0..<200_000).map { _ in UInt8.random(in: 0...255) })] {
            let packed = try Gzip.pack(data)
            #expect(packed.starts(with: [0x1f, 0x8b]), "the server looks at these two")
            #expect(try Gzip.unpack(packed) == data)
        }
        #expect(try Gzip.pack(text).count < text.count / 20)
    }

    /// Made by `gzip -9` from a file named `note.txt`: with a name and a time
    /// in its header.
    @Test func whatAnotherProgramPackedUnpacksToo() throws {
        let packed = try #require(Data(base64Encoded: Self.byGzip))
        #expect(try Gzip.unpack(packed) == Data("Three sets of eight.\n".utf8))
    }

    private static let byGzip = "H4sICLBTVmkCA25vdGUudHh0AAvJKEpNVShOLSlWyE9TSM1MzyjR4wIAB0F+HBUAAAA="

    @Test func aDamagedOneIsSaidToBe() throws {
        let packed = try Gzip.pack(text)
        var turned = packed
        turned[turned.count / 2] ^= 0xff
        var wrongSum = packed
        wrongSum[wrongSum.count - 6] ^= 1
        for damaged in [Data(), Data([0x1f, 0x8b]), Data("{}".utf8), packed.dropLast(20), turned, wrongSum, packed.prefix(18)] {
            #expect(throws: Gzip.Problem.damaged) { try Gzip.unpack(damaged) }
        }
    }

    @Test func aSmallOneCannotFillTheMemory() throws {
        let packed = try Gzip.pack(Data(count: 10_000_000))
        #expect(packed.count < 50_000)
        #expect(throws: Gzip.Problem.tooLarge) { try Gzip.unpack(packed, upTo: 1_000_000) }
        #expect(try Gzip.unpack(packed, upTo: 10_000_000).count == 10_000_000)
    }
}
