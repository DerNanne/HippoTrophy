import Foundation
import Testing
@testable import HippoTrophy

struct FieldKeyTests {
    @Test func aFreshKeyIsFUnderscoreAndEightHexDigits() {
        for _ in 0..<20 {
            let key = FieldKey.fresh()
            #expect(key.hasPrefix("f_"))
            #expect(key.count == 10)
            #expect(key.dropFirst(2).allSatisfy { $0.isHexDigit && !$0.isUppercase })
        }
    }

    /// Nothing a standard field is stored under, and nothing counted up.
    @Test func aFreshKeyIsNeitherAStandardNorANumberedOne() {
        let key = FieldKey.fresh()
        #expect(FieldType.allCases.compactMap(\.standardKey).contains(key) == false)
        #expect(Int(key.dropFirst()) == nil)
    }
}
