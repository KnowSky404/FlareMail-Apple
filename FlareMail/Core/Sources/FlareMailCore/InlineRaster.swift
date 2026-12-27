#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import ImageIO
import zlib

/// A single, eagerly decoded in-memory raster. No URL or document importer.
public struct InlineRaster: Sendable {
    public let image: CGImage

    private enum Failure: Error { case invalid }
    private static let invalid = Failure.invalid

    static func decode(_ bytes: Data, type: String, width: Int, height: Int) throws -> InlineRaster {
        try Task.checkCancellation()
        guard (1...2_097_152).contains(bytes.count),
              (1...4096).contains(width), (1...4096).contains(height),
              width * height <= 4_194_304 else { throw invalid }
        let identifier: String
        switch type {
        case "image/png":
            try validatePNG(Array(bytes), width, height)
            identifier = "public.png"
        case "image/jpeg":
            try validateJPEG(Array(bytes), width, height)
            identifier = "public.jpeg"
        default: throw invalid
        }

        try Task.checkCancellation()
        let metadata = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(bytes as CFData, metadata),
              CGImageSourceGetType(source) as String? == identifier,
              CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, metadata) as? [CFString: Any],
              info[kCGImagePropertyPixelWidth] as? Int == width,
              info[kCGImagePropertyPixelHeight] as? Int == height else { throw invalid }

        try Task.checkCancellation()
        let decode = [kCGImageSourceShouldCache: true, kCGImageSourceShouldCacheImmediately: true,
                      kCGImageSourceShouldAllowFloat: false] as CFDictionary
        guard let raster = CGImageSourceCreateImageAtIndex(source, 0, decode),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              raster.width == width, raster.height == height,
              raster.bitsPerComponent == 8, raster.bitsPerPixel <= 32,
              raster.bytesPerRow <= 16_777_216 / height else { throw invalid }
        try Task.checkCancellation()
        return InlineRaster(image: raster)
    }

    private static func integer(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { ($0 << 8) | Int($1) }
    }

    private static func validatePNG(_ b: [UInt8], _ width: Int, _ height: Int) throws {
        guard b.count >= 45, b.starts(with: [137,80,78,71,13,10,26,10]),
              integer(b[16..<20]) == width, integer(b[20..<24]) == height, b[24] == 8,
              let channels = [0:1, 2:3, 3:1, 4:2, 6:4][Int(b[25])],
              b[26...28].allSatisfy({ $0 == 0 }) else { throw invalid }
        var cursor = 8
        var compressed = [UInt8]()
        var seen = Set<String>()
        for _ in 0..<512 {
            try Task.checkCancellation()
            guard cursor + 12 <= b.count else { throw invalid }
            let start = cursor + 8, end = start + integer(b[cursor..<(cursor + 4)])
            guard end + 4 <= b.count else { throw invalid }
            let crc = b[(start - 4)..<end].withUnsafeBufferPointer {
                crc32(0, $0.baseAddress, uInt($0.count))
            }
            let name = String(decoding: b[(start - 4)..<start], as: UTF8.self)
            guard crc == integer(b[end..<(end + 4)]), cursor != 8 || name == "IHDR",
                  name == "IDAT" || seen.insert(name).inserted else { throw invalid }
            switch name {
            case "IHDR":
                guard end - start == 13 else { throw invalid }
            case "IDAT":
                guard b[25] != 3 || seen.contains("PLTE") else { throw invalid }
                compressed.append(contentsOf: b[start..<end])
            case "IEND":
                guard end == start, end + 4 == b.count, !compressed.isEmpty else { throw invalid }
                return try checkRows(&compressed, 1 + width * channels, height)
            case "PLTE", "tRNS", "gAMA", "cHRM", "sRGB", "pHYs", "bKGD", "sBIT":
                guard compressed.isEmpty, end - start <= 768 else { throw invalid }
            default: throw invalid
            }
            cursor = end + 4
        }
        throw invalid
    }

    // ImageIO may recover a partial image. Require exactly one complete zlib
    // stream and a valid filter byte for each row before passing it to ImageIO.
    private static func checkRows(_ bytes: inout [UInt8], _ length: Int, _ height: Int) throws {
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw invalid }
        defer { inflateEnd(&stream) }
        var row = [UInt8](repeating: 0, count: length + 1)
        try bytes.withUnsafeMutableBufferPointer { input in
            stream.next_in = input.baseAddress
            stream.avail_in = uInt(input.count)
            for index in 0..<height {
                try Task.checkCancellation()
                let final = index == height - 1
                let status = row.withUnsafeMutableBufferPointer { output in
                    stream.next_out = output.baseAddress
                    stream.avail_out = uInt(length + (final ? 1 : 0))
                    return inflate(&stream, Z_NO_FLUSH)
                }
                guard row[0] <= 4, stream.total_out == length * (index + 1),
                      final ? status == Z_STREAM_END && stream.avail_in == 0 : status == Z_OK else { throw invalid }
            }
        }
    }

    private static func validateJPEG(_ b: [UInt8], _ width: Int, _ height: Int) throws {
        guard b.starts(with: [0xff, 0xd8]), b.suffix(2).elementsEqual([0xff, 0xd9]) else { throw invalid }
        var cursor = 2
        var components = Set<UInt8>()
        var markers = Set<UInt8>()
        for _ in 0..<128 {
            guard cursor + 4 <= b.count, b[cursor] == 0xff else { throw invalid }
            let marker = b[cursor + 1], start = cursor + 4
            let end = cursor + 2 + integer(b[(cursor + 2)..<start])
            guard start <= end, end <= b.count - 2 else { throw invalid }
            let size = end - start
            switch marker {
            case 0xc0: // SOF0, 8-bit sequential baseline
                guard components.isEmpty, size >= 9, b[start] == 8,
                      integer(b[(start + 1)...(start + 2)]) == height,
                      integer(b[(start + 3)...(start + 4)]) == width else { throw invalid }
                let count = Int(b[start + 5])
                guard (count == 1 || count == 3), size == 6 + 3 * count else { throw invalid }
                for i in stride(from: start + 6, to: end, by: 3) {
                    guard components.insert(b[i]).inserted else { throw invalid }
                }
            case 0xda: // One interleaved scan covering every component.
                guard !components.isEmpty, markers.isSuperset(of: [0xdb, 0xc4]),
                      size == 4 + 2 * components.count, b[start] == components.count,
                      b[(end - 3)..<end].elementsEqual([0, 63, 0]), end < b.count - 2 else { throw invalid }
                for i in stride(from: start + 1, to: end - 3, by: 2) {
                    guard components.remove(b[i]) != nil else { throw invalid }
                }
                var scan = end
                while scan < b.count - 2 {
                    if b[scan] == 0xff {
                        scan += 1
                        guard b[scan] == 0 || (0xd0...0xd7).contains(b[scan]) else { throw invalid }
                    }
                    scan += 1
                }
                return
            case 0xdb where size >= 65, 0xc4 where size >= 18, 0xdd where size == 2, 0xe0: break
            default: throw invalid
            }
            markers.insert(marker)
            cursor = end
        }
        throw invalid
    }
}
#endif
