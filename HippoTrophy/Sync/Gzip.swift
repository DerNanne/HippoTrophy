import Compression
import Foundation

/// The document goes over the line gzipped. iOS has the deflate in it and not
/// the few bytes around it, which are here.
nonisolated enum Gzip {
    enum Problem: Error, Equatable {
        case damaged
        /// Unpacked it would be more than any document is. Stops a small
        /// answer from filling all the memory there is.
        case tooLarge
    }

    /// Of a document unpacked, 64 MiB.
    static let largest = 64 * 1024 * 1024

    private static let page = 64 * 1024
    /// Deflate, no optional parts, no time, from no system in particular.
    private static let header = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff])

    static func pack(_ data: Data) throws -> Data {
        var packed = header
        let filter = try OutputFilter(.compress, using: .zlib, bufferCapacity: page) { part in
            if let part { packed.append(part) }
        }
        try filter.write(data)
        try filter.finalize()
        for value in [BackupZip.crc32(data), UInt32(truncatingIfNeeded: data.count)] {
            withUnsafeBytes(of: value.littleEndian) { packed.append(contentsOf: $0) }
        }
        return packed
    }

    static func unpack(_ packed: Data, upTo largest: Int = Gzip.largest) throws -> Data {
        let bytes = Data(packed)
        let start = try headerLength(of: bytes)
        guard bytes.count >= start + 8 else { throw Problem.damaged }
        let deflated = bytes[start..<(bytes.count - 8)]

        var rest = deflated
        var unpacked = Data()
        do {
            let filter = try InputFilter(.decompress, using: .zlib, bufferCapacity: page) { count -> Data? in
                let part = rest.prefix(count)
                rest = rest.dropFirst(count)
                return part.isEmpty ? nil : Data(part)
            }
            while let part = try filter.readData(ofLength: page), !part.isEmpty {
                unpacked.append(part)
                guard unpacked.count <= largest else { throw Problem.tooLarge }
            }
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem.damaged
        }
        guard number(in: bytes, at: bytes.count - 8) == BackupZip.crc32(unpacked),
              number(in: bytes, at: bytes.count - 4) == UInt32(truncatingIfNeeded: unpacked.count)
        else { throw Problem.damaged }
        return unpacked
    }

    /// Ten bytes, and what the flags say follows them: another program may
    /// write a name or a comment there.
    private static func headerLength(of bytes: Data) throws -> Int {
        guard bytes.count >= header.count, bytes.starts(with: [0x1f, 0x8b, 8]) else { throw Problem.damaged }
        let flags = bytes[3]
        var length = header.count
        if flags & 0b100 != 0 {
            guard bytes.count >= length + 2 else { throw Problem.damaged }
            length += 2 + Int(bytes[length]) + Int(bytes[length + 1]) << 8
        }
        // A name, then a comment: each up to a zero.
        for flag in [UInt8(0b1000), 0b10000] where flags & flag != 0 {
            guard length < bytes.count, let end = bytes[length...].firstIndex(of: 0) else { throw Problem.damaged }
            length = end + 1
        }
        if flags & 0b10 != 0 { length += 2 }
        return length
    }

    private static func number(in bytes: Data, at offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
    }
}
