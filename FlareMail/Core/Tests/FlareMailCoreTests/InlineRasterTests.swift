#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import Foundation
import Testing
@testable import FlareMailCore

// Locally constructed RGB rows and a single neutral block encoded with
// one-symbol DC/AC tables. No external image files or image URLs.
private let pngRows = "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAC0lEQVR4nGNgQAYAAA4AAamRc7EAAAAASUVORK5CYII="
private let jpegBlock = "/9j/2wBDAAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQH/wAALCAABAAEBAREA/8QAJgABAAAAAAAAAAAAAAAAAAAAABABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQAAPwA//9k="

@Test func inlineRasterDecodesStaticRowsAndBaselineBlock() throws {
    for (type, count, encoded) in [("image/png", 2, pngRows), ("image/jpeg", 1, jpegBlock)] {
        let bytes = try #require(Data(base64Encoded: encoded))
        let raster = try InlineRaster.decode(bytes, type: type, width: count, height: count)
        #expect(raster.image.width == count)
        #expect(raster.image.height == count)
        #expect(raster.image.bitsPerComponent == 8)
        #expect(raster.image.bytesPerRow * count <= 16_777_216)
    }
}

@Test func inlineRasterRejectsFalseTypeDimensionsAndTruncation() throws {
    let png = try #require(Data(base64Encoded: pngRows))
    let jpeg = try #require(Data(base64Encoded: jpegBlock))
    for type in ["image/jpeg", "image/gif", "image/PNG", "image/png; charset=utf-8"] {
        #expect(throws: (any Error).self) { try InlineRaster.decode(png, type: type, width: 2, height: 2) }
    }
    for (width, height) in [(2,1), (0,2), (2,-1), (4097,1), (1,4097), (2049,2048), (Int.max,Int.max)] {
        #expect(throws: (any Error).self) { try InlineRaster.decode(png, type: "image/png", width: width, height: height) }
    }
    let tooLarge = png + Data(count: 2_097_153 - png.count)
    #expect(throws: (any Error).self) { try InlineRaster.decode(tooLarge, type: "image/png", width: 2, height: 2) }
    for (type, count, bytes) in [("image/png", 2, png), ("image/jpeg", 1, jpeg)] {
        for n in 0..<bytes.count {
            #expect(throws: (any Error).self) {
                try InlineRaster.decode(bytes.prefix(n), type: type, width: count, height: count)
            }
        }
        #expect(throws: (any Error).self) {
            try InlineRaster.decode(bytes + bytes, type: type, width: count, height: count)
        }
    }
}

@Test func inlineRasterRejectsAnimationBadCRCAndCorruptRows() throws {
    // Valid chunk checksums, but respectively animation control, missing
    // second scanline, and a deflate stream larger than the declared raster.
    for encoded in [
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACGFjVEwAAAACAAAAAPONk3AAAAALSURBVHicY2BABgAADgABqZFzsQAAAABJRU5ErkJggg==",
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAC0lEQVR4nGNgAAMAAAcAAbKGrPQAAAAASUVORK5CYII=",
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAC0lEQVR4nGNgQAEAAA8AAbVWKT4AAAAASUVORK5CYII="
    ] {
        let bytes = try #require(Data(base64Encoded: encoded))
        #expect(throws: (any Error).self) { try InlineRaster.decode(bytes, type: "image/png", width: 2, height: 2) }
    }
    let source = try #require(Data(base64Encoded: pngRows))
    for index in [0, 8, 32, 33, 55, source.count - 1] {
        var broken = source
        broken[index] ^= 0xff
        #expect(throws: (any Error).self) { try InlineRaster.decode(broken, type: "image/png", width: 2, height: 2) }
    }
}

@Test func inlineRasterRejectsProgressiveMultipleScansAndMetadata() throws {
    let source = try #require(Data(base64Encoded: jpegBlock))
    let sof = try #require(source.range(of: Data([0xff,0xc0])))
    let sos = try #require(source.range(of: Data([0xff,0xda])))
    var progressive = source
    progressive[sof.lowerBound + 1] = 0xc2
    let extraScan = source.dropLast(2) + source[sos.lowerBound...]
    let additionalFrame = source.prefix(sos.lowerBound) + source[sof.lowerBound...]
    #expect(additionalFrame.ranges(of: Data([0xff, 0xc0])).count == 2)
    let profile = source.prefix(2) + Data([0xff,0xe2,0,4,1,2]) + source.dropFirst(2)
    for bytes in [progressive, extraScan, additionalFrame, profile] {
        #expect(throws: (any Error).self) { try InlineRaster.decode(bytes, type: "image/jpeg", width: 1, height: 1) }
    }
}
#endif
