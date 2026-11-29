import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// Extracts a frame-accurate HDR cover still (HEIC or JPEG) with an embedded
/// Apple/ISO HDR Gain Map and Live Photo pairing metadata (`MakerApple[17]`).
/// Callers fall back to standard SDR `AVAssetImageGenerator` if extraction fails.
enum HDRStillExtractor {
    private static let workingColorSpace =
        CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)
        ?? CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    private static let sdrColorSpace =
        CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpace(name: CGColorSpace.sRGB)
        ?? CGColorSpaceCreateDeviceRGB()

    private static let context = CIContext(options: [
        .workingColorSpace: workingColorSpace,
        .workingFormat: CIFormat.RGBAh,
    ])

    /// Returns true if the image at `url` contains either an Apple HDR Gain Map
    /// or an ISO 21496-1 Adaptive HDR Gain Map.
    static func hasHDRGainMap(at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil {
            return true
        }
        if #available(macOS 15.0, *),
           CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil {
            return true
        }
        return false
    }

    static func extractHDRStill(
        asset: AVAsset,
        videoTrack: AVAssetTrack,
        at time: Double,
        to url: URL,
        heic: Bool,
        assetID: String
    ) async throws -> Bool {
        let profile = await Transcode.detectColorProfile(for: videoTrack)
        guard profile.isHDR else { return false }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let duration = try await asset.load(.duration).seconds
        let clampedTime = min(max(0, time), max(0, duration - 1.0 / 60000))

        guard let pixelBuffer = try readClosestHDRFrame(
            asset: asset,
            track: videoTrack,
            targetSeconds: clampedTime,
            duration: duration
        ) else {
            return false
        }

        let rawCI = CIImage(cvPixelBuffer: pixelBuffer)
        let hdrCI = applyPreferredTransform(preferredTransform, naturalSize: naturalSize, to: rawCI)
        guard hdrCI.extent.width >= 2, hdrCI.extent.height >= 2 else { return false }

        // Produce a clean SDR base image while preserving the full HDR image for gain-map generation.
        let sdrBase: CIImage
        if #available(macOS 15.0, *),
           let toneMap = CIFilter(name: "CIToneMapHeadroom") {
            toneMap.setValue(hdrCI, forKey: kCIInputImageKey)
            toneMap.setValue(1.0, forKey: "inputTargetHeadroom")
            sdrBase = toneMap.outputImage ?? hdrCI
        } else {
            sdrBase = hdrCI
        }

        let taggedBase = sdrBase.settingProperties([
            kCGImagePropertyMakerAppleDictionary as String: [LivePhotoEngine.makerAppleAssetIDKey: assetID],
        ])

        let qualityKey = CIImageRepresentationOption(
            rawValue: kCGImageDestinationLossyCompressionQuality as String
        )

        if #available(macOS 15.0, *) {
            if heic {
                try context.writeHEIFRepresentation(
                    of: taggedBase,
                    to: url,
                    format: .RGBA8,
                    colorSpace: sdrColorSpace,
                    options: [
                        qualityKey: 0.95,
                        .hdrImage: hdrCI,
                    ]
                )
            } else {
                try context.writeJPEGRepresentation(
                    of: taggedBase,
                    to: url,
                    colorSpace: sdrColorSpace,
                    options: [
                        qualityKey: 0.98,
                        .hdrImage: hdrCI,
                    ]
                )
            }
        } else if heic {
            let hdrTargetCS = (profile.transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ
                ? CGColorSpace(name: CGColorSpace.itur_2100_PQ)
                : CGColorSpace(name: CGColorSpace.itur_2100_HLG)) ?? sdrColorSpace
            let taggedHDR = hdrCI.settingProperties([
                kCGImagePropertyMakerAppleDictionary as String: [LivePhotoEngine.makerAppleAssetIDKey: assetID],
            ])
            try context.writeHEIF10Representation(
                of: taggedHDR,
                to: url,
                colorSpace: hdrTargetCS,
                options: [qualityKey: 0.95]
            )
        } else {
            return false
        }

        // Only accept the HDR still if pairing metadata survived intact.
        guard Verifier.imageAssetID(url) == assetID else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }

    /// Conjugates AVFoundation's top-left (Y-down) `preferredTransform` into
    /// Core Image's bottom-left (Y-up) coordinate space so rotated HDR covers
    /// match `AVAssetImageGenerator(appliesPreferredTrackTransform: true)`.
    static func applyPreferredTransform(
        _ preferredTransform: CGAffineTransform,
        naturalSize: CGSize,
        to image: CIImage
    ) -> CIImage {
        let base = image.transformed(
            by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY)
        )
        let rawBounds = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let outWidth = abs(rawBounds.width)
        let outHeight = abs(rawBounds.height)
        guard outWidth > 0, outHeight > 0 else { return base }

        let normalizedYDown = preferredTransform.concatenating(
            CGAffineTransform(translationX: -rawBounds.minX, y: -rawBounds.minY)
        )
        let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: naturalSize.height)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: outHeight)
        let ciTransform = flipIn.concatenating(normalizedYDown).concatenating(flipOut)

        let transformed = base.transformed(by: ciTransform)
        let originNormalized = transformed.transformed(
            by: CGAffineTransform(translationX: -transformed.extent.minX, y: -transformed.extent.minY)
        )
        return originNormalized.cropped(
            to: CGRect(x: 0, y: 0, width: outWidth.rounded(), height: outHeight.rounded())
        )
    }

    private static func readClosestHDRFrame(
        asset: AVAsset,
        track: AVAssetTrack,
        targetSeconds: Double,
        duration: Double
    ) throws -> CVPixelBuffer? {
        // Try a tight window around the requested timestamp first for fast seeks on long clips,
        // then widen to the full asset if sparse keyframes prevent a hit in the local window.
        let windowStart = max(0, targetSeconds - 0.15)
        let windowDuration = max(0.6, min(duration - windowStart, 1.0))
        if let buffer = try readBestBuffer(
            asset: asset,
            track: track,
            timeRange: CMTimeRange(
                start: CMTime(seconds: windowStart, preferredTimescale: 60000),
                duration: CMTime(seconds: windowDuration, preferredTimescale: 60000)
            ),
            targetSeconds: targetSeconds
        ) {
            return buffer
        }
        return try readBestBuffer(
            asset: asset,
            track: track,
            timeRange: nil,
            targetSeconds: targetSeconds
        )
    }

    private static func readBestBuffer(
        asset: AVAsset,
        track: AVAssetTrack,
        timeRange: CMTimeRange?,
        targetSeconds: Double
    ) throws -> CVPixelBuffer? {
        let reader = try AVAssetReader(asset: asset)
        if let timeRange {
            reader.timeRange = timeRange
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        defer { reader.cancelReading() }

        var bestBuffer: CVPixelBuffer?
        var bestDelta = Double.greatestFiniteMagnitude

        while let sample = output.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let delta = abs(pts - targetSeconds)
            if delta <= bestDelta {
                bestDelta = delta
                bestBuffer = pb
            }
            if pts >= targetSeconds + 0.05 && bestBuffer != nil {
                break
            }
        }
        return bestBuffer
    }
}
