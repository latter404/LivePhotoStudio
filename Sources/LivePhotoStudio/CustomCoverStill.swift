import AppKit
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes a user-chosen external image (JPG, HEIC, PNG, TIFF, etc.) as a Live Photo
/// still cover with exact `MakerApple[17]` pairing metadata, preserving EXIF orientation
/// and embedded HDR Gain Maps whenever available.
enum CustomCoverStill {
    private static let workingColorSpace =
        CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    private static let sdrColorSpace =
        CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpace(name: CGColorSpace.sRGB)
        ?? CGColorSpaceCreateDeviceRGB()

    private static let context = CIContext(options: [
        .workingColorSpace: workingColorSpace,
        .workingFormat: CIFormat.RGBAh,
    ])

    static func write(from sourceURL: URL, to destinationURL: URL, heic: Bool, assetID: String) throws {
        guard FileManager.default.isReadableFile(atPath: sourceURL.path) else {
            throw EngineError.stillExtractionFailed(L("自定义封面图片不可用，请重新选择图片"))
        }
        guard let imageSource = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              CGImageSourceGetCount(imageSource) > 0,
              let sourceUTI = CGImageSourceGetType(imageSource) as String? else {
            throw EngineError.stillExtractionFailed(L("无法读取自定义封面图片，请选择有效的 JPG、HEIC 或 PNG 图片"))
        }

        let targetType: UTType = heic ? .heic : .jpeg
        let sourceType = UTType(sourceUTI)

        // Fast lossless path: when source is already the target container (JPEG -> JPG or HEIC -> HEIC),
        // merge MakerApple[17] directly without re-encoding pixels, preserving full EXIF, orientation,
        // color profile, and any Apple/ISO HDR Gain Map untouched.
        if let sourceType, sourceType.conforms(to: targetType) {
            if try copyLosslessWithAssetID(source: imageSource, targetType: targetType, to: destinationURL, assetID: assetID) {
                return
            }
        }

        // Cross-format or PNG/TIFF path: apply EXIF orientation and preserve HDR Gain Map when present.
        let hasHDR = HDRStillExtractor.hasHDRGainMap(at: sourceURL)
        guard let sdrLoaded = CIImage(contentsOf: sourceURL, options: [.applyOrientationProperty: true]),
              sdrLoaded.extent.width >= 2, sdrLoaded.extent.height >= 2 else {
            throw EngineError.stillExtractionFailed(L("无法解码自定义封面图片"))
        }

        let canvas = CGRect(origin: .zero, size: sdrLoaded.extent.size)
        let normalizedSDR = sdrLoaded
            .transformed(by: CGAffineTransform(translationX: -sdrLoaded.extent.minX, y: -sdrLoaded.extent.minY))
            .composited(over: CIImage(color: .black).cropped(to: canvas))
            .cropped(to: canvas)

        let taggedBase = normalizedSDR.settingProperties([
            kCGImagePropertyMakerAppleDictionary as String: [LivePhotoEngine.makerAppleAssetIDKey: assetID],
        ])
        let qualityKey = CIImageRepresentationOption(
            rawValue: kCGImageDestinationLossyCompressionQuality as String
        )

        if #available(macOS 15.0, *), hasHDR,
           let hdrLoaded = CIImage(contentsOf: sourceURL, options: [
               .applyOrientationProperty: true,
               .expandToHDR: true,
           ]) {
            let normalizedHDR = hdrLoaded
                .transformed(by: CGAffineTransform(translationX: -hdrLoaded.extent.minX, y: -hdrLoaded.extent.minY))
                .cropped(to: canvas)
            if heic {
                try context.writeHEIFRepresentation(
                    of: taggedBase,
                    to: destinationURL,
                    format: .RGBA8,
                    colorSpace: sdrColorSpace,
                    options: [qualityKey: 0.95, .hdrImage: normalizedHDR]
                )
            } else {
                try context.writeJPEGRepresentation(
                    of: taggedBase,
                    to: destinationURL,
                    colorSpace: sdrColorSpace,
                    options: [qualityKey: 0.98, .hdrImage: normalizedHDR]
                )
            }
        } else if heic {
            try context.writeHEIFRepresentation(
                of: taggedBase,
                to: destinationURL,
                format: .RGBA8,
                colorSpace: sdrColorSpace,
                options: [qualityKey: 0.95]
            )
        } else {
            try context.writeJPEGRepresentation(
                of: taggedBase,
                to: destinationURL,
                colorSpace: sdrColorSpace,
                options: [qualityKey: 0.98]
            )
        }

        guard Verifier.imageAssetID(destinationURL) == assetID else {
            try? FileManager.default.removeItem(at: destinationURL)
            throw EngineError.stillExtractionFailed(L("自定义封面写入实况配对信息失败"))
        }
    }

    private static func copyLosslessWithAssetID(
        source: CGImageSource,
        targetType: UTType,
        to destinationURL: URL,
        assetID: String
    ) throws -> Bool {
        try? FileManager.default.removeItem(at: destinationURL)
        guard let dest = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            targetType.identifier as CFString,
            1,
            nil
        ) else {
            return false
        }
        var maker = ((CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyMakerAppleDictionary] as? [String: Any]) ?? [:]
        maker[LivePhotoEngine.makerAppleAssetIDKey] = assetID

        let options: [CFString: Any] = [
            kCGImageDestinationMergeMetadata: true,
            kCGImagePropertyMakerAppleDictionary: maker,
        ]
        var copyError: Unmanaged<CFError>?
        let copied = CGImageDestinationCopyImageSource(dest, source, options as CFDictionary, &copyError)
        copyError?.release()
        if copied && Verifier.imageAssetID(destinationURL) == assetID {
            return true
        }
        try? FileManager.default.removeItem(at: destinationURL)
        return false
    }

    /// Loads an oriented preview `NSImage` bounded to `maxPixelSize` for responsive UI display.
    static func loadPreviewImage(from url: URL, maxPixelSize: Int = 1600) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
