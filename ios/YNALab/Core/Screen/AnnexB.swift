import Foundation

/// H.264 as it leaves the PC's encoder ("Annex B"): 00 00 01, or 00 00 00 01, then one unit, and so on.
enum AnnexB {
    struct Picture: Equatable {
        /// The parameter sets, present in a key picture.
        var sps: Data?
        var pps: Data?
        /// The units of the picture, each after its length in four bytes, as CoreMedia wants them.
        var units = Data()
    }

    static func parse(_ data: Data) -> Picture {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var picture = Picture()
            picture.units.reserveCapacity(bytes.count + 16)
            for range in units(in: bytes) {
                let unit = UnsafeRawBufferPointer(rebasing: bytes[range])
                switch unit[0] & 0x1F {
                case 7: picture.sps = Data(unit)
                case 8: picture.pps = Data(unit)
                case 9, 12: break // delimiter, filler
                default:
                    withUnsafeBytes(of: UInt32(unit.count).bigEndian) { picture.units.append(contentsOf: $0) }
                    picture.units.append(contentsOf: unit)
                }
            }
            return picture
        }
    }

    /// Where the units are, without the marks between them.
    static func units(in bytes: UnsafeRawBufferPointer) -> [Range<Int>] {
        var found: [Range<Int>] = []
        var start: Int?
        var i = 0
        func close(at limit: Int) {
            guard let start else { return }
            var end = limit
            while end > start, bytes[end - 1] == 0 { end -= 1 } // the first zero of a mark of four bytes
            if end > start { found.append(start..<end) }
        }
        while i + 2 < bytes.count {
            if bytes[i + 2] > 1 {
                i += 3 // no mark can begin here or in the next two bytes
            } else if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 {
                close(at: i)
                start = i + 3
                i += 3
            } else {
                i += 1
            }
        }
        close(at: bytes.count)
        return found
    }
}

/// One picture of a monitor as it travels: sixteen bytes, little-endian, then the picture itself.
struct VideoPacket: Equatable {
    enum Kind: UInt8 { case h264 = 1, jpeg = 2 }

    let kind: Kind
    /// It can be decoded by itself.
    let isKey: Bool
    /// Changes with the size, the monitor or the codec.
    let epoch: UInt16
    let number: UInt32
    let picture: Data

    init?(_ message: Data) {
        guard message.count > 16 else { return nil }
        let head = [UInt8](message.prefix(8))
        guard let kind = Kind(rawValue: head[0]) else { return nil }
        self.kind = kind
        isKey = head[1] & 1 == 1
        epoch = UInt16(head[2]) | UInt16(head[3]) << 8
        number = UInt32(head[4]) | UInt32(head[5]) << 8 | UInt32(head[6]) << 16 | UInt32(head[7]) << 24
        picture = message.dropFirst(16)
    }
}
