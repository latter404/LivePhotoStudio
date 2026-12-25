import XCTest
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import LivePhotoStudio

final class CustomCoverTests: XCTestCase {
    private static let ciCtx = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!,
        .workingFormat: CIFormat.RGBAh,
    ])

    private func makeSolidMOV(at url: URL, color: CIColor, width: Int = 320, height: Int = 180, frames: Int = 30) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let img = CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            let buffer = try XCTUnwrap(pb)
            Self.ciCtx.render(img, to: buffer, bounds: img.extent, colorSpace: srgb)
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        XCTAssertEqual(writer.status, .completed)
    }

    private func makePNG(at url: URL, color: CIColor, width: Int, height: Int) throws {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let img = CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        try Self.ciCtx.writePNGRepresentation(of: img, to: url, format: .RGBA8, colorSpace: srgb, options: [:])
    }

    private func avgRGB(ofImage url: URL) throws -> (Double, Double, Double) {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        let ci = CIImage(cgImage: cg)
        let f = try XCTUnwrap(CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: ci,
            kCIInputExtentKey: CIVector(cgRect: ci.extent),
        ]))
        var px = [UInt8](repeating: 0, count: 4)
        Self.ciCtx.render(
            try XCTUnwrap(f.outputImage),
            toBitmap: &px,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
        )
        return (Double(px[0]), Double(px[1]), Double(px[2]))
    }

    func testExternalPNGCoverPreservesPassthroughAndReplacesCoverPixels() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-cover-png-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Blue video + bright orange external PNG (different aspect ratio 400x300)
        let videoURL = dir.appendingPathComponent("blue.mov")
        let coverPNG = dir.appendingPathComponent("orange_cover.png")
        try makeSolidMOV(at: videoURL, color: CIColor(red: 0.05, green: 0.15, blue: 0.90))
        try makePNG(at: coverPNG, color: CIColor(red: 0.95, green: 0.45, blue: 0.05), width: 400, height: 300)

        for useHEIC in [false, true] {
            let prep = LivePreparation(
                input: videoURL, start: 0, length: 0.8, cover: 0.4,
                custom: useHEIC, edge: 0, fps: 0, hevc: true, mute: false,
                turns: 0, watermark: nil, crop: nil, speed: 1,
                useHEIC: useHEIC, customCoverURL: coverPNG
            )
            let outDir = dir.appendingPathComponent(useHEIC ? "heic" : "jpg", isDirectory: true)
            let pair = try await prep.generate(in: outDir)

            if !useHEIC {
                XCTAssertTrue(pair.videoWasCopied, "External cover alone should keep video passthrough")
            }
            let checks = await Verifier.verify(imageURL: pair.imageURL, movURL: pair.movURL)
            XCTAssertTrue(checks.allSatisfy { $0.status == .pass })

            // Verify cover dimensions & orange color came from external PNG, not blue video
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(pair.imageURL as CFURL, nil))
            let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
            XCTAssertEqual(cg.width, 400)
            XCTAssertEqual(cg.height, 300)
            let (r, _, b) = try avgRGB(ofImage: pair.imageURL)
            XCTAssertGreaterThan(r, 200, "Cover should be orange from external PNG, got R=\(r)")
            XCTAssertLessThan(b, 60, "Cover should not be blue from video, got B=\(b)")
        }
    }

    func testExternalHDRGainMapCoverPreservesGainMapLosslesslyAndCrossFormat() async throws {
        guard #available(macOS 15.0, *) else {
            throw XCTSkip("ISO HDR Gain Map test requires macOS 15+")
        }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-cover-hdr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appendingPathComponent("clip.mov")
        try makeSolidMOV(at: videoURL, color: CIColor(red: 0.1, green: 0.2, blue: 0.3))

        // Create an external HDR Gain Map HEIC photo (like an iPhone HDR photo)
        let extLinear = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!
        let sdrCS = CGColorSpace(name: CGColorSpace.displayP3)!
        let hdrImg = CIImage(color: CIColor(red: 3.2, green: 2.8, blue: 2.4, alpha: 1.0, colorSpace: extLinear)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
        let hdrCoverURL = dir.appendingPathComponent("iphone_hdr_photo.heic")
        try Self.ciCtx.writeHEIFRepresentation(
            of: hdrImg,
            to: hdrCoverURL,
            format: .RGBA8,
            colorSpace: sdrCS,
            options: [.hdrImage: hdrImg]
        )
        XCTAssertTrue(HDRStillExtractor.hasHDRGainMap(at: hdrCoverURL))

        // Test both same-format (HEIC -> HEIC lossless copy) and cross-format (HEIC -> JPG)
        for useHEIC in [true, false] {
            let outDir = dir.appendingPathComponent(useHEIC ? "out_heic" : "out_jpg", isDirectory: true)
            var settings = ConversionSettings()
            settings.useHEIC = useHEIC
            settings.customCoverURL = hdrCoverURL
            let pair = try await LivePhotoEngine.convert(input: videoURL, outputDir: outDir, baseName: "HDRCustom", settings: settings)
            let checks = await Verifier.verify(imageURL: pair.imageURL, movURL: pair.movURL)
            XCTAssertTrue(checks.allSatisfy { $0.status == .pass })
            XCTAssertTrue(
                HDRStillExtractor.hasHDRGainMap(at: pair.imageURL),
                "External HDR Gain Map should survive for useHEIC=\(useHEIC)"
            )
        }
    }

    func testMissingCustomCoverFailsCleanly() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-cover-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appendingPathComponent("clip.mov")
        try makeSolidMOV(at: videoURL, color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
        let missingURL = dir.appendingPathComponent("does_not_exist.jpg")

        var settings = ConversionSettings()
        settings.customCoverURL = missingURL
        do {
            _ = try await LivePhotoEngine.convert(input: videoURL, outputDir: dir.appendingPathComponent("out"), baseName: "Fail", settings: settings)
            XCTFail("Expected missing external cover to throw")
        } catch {
            // Expected clean error
        }
    }
}
