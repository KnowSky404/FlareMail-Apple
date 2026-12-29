#if FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Local-only first-page/frame preview. Return a bounded inert PNG, never an
/// HTML document, PDF viewer with active links, external URL or original image
/// payload. This is not a malware scanner; failures remain Files-export-only.
enum DraftFileRasterPreview {
    private static let edge = 1024
    private static let pixels = 32 * 1024 * 1024
    private static let maxPNG = 5 * 1024 * 1024

    static func render(_ verified: VerifiedDraftDownload) async throws -> Data? {
        let task = Task.detached(priority:.userInitiated) { try renderLocal(verified) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    private static func renderLocal(_ file: VerifiedDraftDownload) throws -> Data? {
        try Task.checkCancellation()
        let image: CGImage?
        switch file.preview {
        case .image: image = thumbnail(file.bytes,mime:file.contentType)
        case .pdf: image = firstPage(file.bytes)
        case .text, .fileOnly: return nil
        }
        try Task.checkCancellation()
        guard let image, image.width > 0, image.height > 0, image.width <= edge, image.height <= edge else { return nil }
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(output,image,nil)
        guard CGImageDestinationFinalize(output), (1...maxPNG).contains(data.length) else { return nil }
        try Task.checkCancellation()
        return data as Data
    }

    private static func thumbnail(_ data: Data,mime: String) -> CGImage? {
        let read = [kCGImageSourceShouldCache:false] as CFDictionary
        let allowedType = ["image/jpeg":"public.jpeg","image/png":"public.png",
                           "image/gif":"com.compuserve.gif","image/webp":"org.webmproject.webp"][mime]
        guard let allowedType, let source = CGImageSourceCreateWithData(data as CFData,read),
              CGImageSourceGetCount(source) > 0, CGImageSourceGetStatus(source) == .statusComplete,
              let type = CGImageSourceGetType(source), type as String == allowedType,
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,read) as NSDictionary?,
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...pixels).contains(width), (1...pixels).contains(height), width <= pixels/height else { return nil }
        // Only the first frame, with orientation and scale applied. Do not
        // decode animation frames or expose the original metadata.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                       kCGImageSourceShouldCacheImmediately:true,kCGImageSourceThumbnailMaxPixelSize:edge] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source,0,options)
    }

    private static func firstPage(_ data: Data) -> CGImage? {
        guard let provider = CGDataProvider(data:data as CFData), let pdf = CGPDFDocument(provider), !pdf.isEncrypted,
              (1...512).contains(pdf.numberOfPages), let page = pdf.page(at:1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard [box.origin.x,box.origin.y,box.width,box.height].allSatisfy(\.isFinite),
              box.width > 0, box.height > 0, box.width <= 20_000, box.height <= 20_000 else { return nil }
        // Account for page rotation; scale into a bounded white canvas. The
        // PDF page itself is drawn with CoreGraphics, not an interactive viewer.
        let rotated = [90,270,-90,-270].contains(Int(page.rotationAngle))
        let axes = rotated ? CGSize(width:box.height,height:box.width) : box.size
        let scale = min(CGFloat(edge)/axes.width,CGFloat(edge)/axes.height)
        let width = max(1,Int((axes.width*scale).rounded(.down)))
        let height = max(1,Int((axes.height*scale).rounded(.down)))
        guard width <= edge, height <= edge,
              let context = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(x:0,y:0,width:width,height:height)
        context.setFillColor(gray:1,alpha:1)
        context.fill(bounds)
        context.concatenate(page.getDrawingTransform(.cropBox,rect:bounds,rotate:0,preserveAspectRatio:true))
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
#endif
