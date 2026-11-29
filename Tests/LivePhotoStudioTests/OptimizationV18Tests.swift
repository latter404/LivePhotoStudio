import XCTest
import AppKit
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import LivePhotoStudio

final class OptimizationV18Tests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("LivePhotoV18Tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    func testWatermarkImageCacheRefreshesOnOverwriteAndRespectsEXIFOrientation() throws {
        let url = scratch.appendingPathComponent("logo.png")
        try writeSolidImage(at: url, width: 80, height: 40, red: 1, green: 0, blue: 0, type: .png, orientation: nil)

        var mark = Watermark()
        mark.imageMode = true
        mark.imagePath = url.path
        mark.scale = 0.08
        mark.opacity = 1

        let (firstImage, _) = try XCTUnwrap(mark.stamp(in: CGSize(width: 800, height: 600)))
        let firstPixel = centerRGB(of: firstImage)
        XCTAssertGreaterThan(firstPixel.r, 200)
        XCTAssertLessThan(firstPixel.b, 40)

        // Overwrite same path with different size & blue fill + bumped mtime.
        try writeSolidImage(at: url, width: 100, height: 40, red: 0, green: 0, blue: 1, type: .png, orientation: nil)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)

        let (secondImage, _) = try XCTUnwrap(mark.stamp(in: CGSize(width: 800, height: 600)))
        let secondPixel = centerRGB(of: secondImage)
        XCTAssertGreaterThan(secondPixel.b, 200, "WatermarkImageCache must refresh when the file changes on disk")
        XCTAssertLessThan(secondPixel.r, 40)

        // Portrait EXIF orientation (6 = 90° CW) on raw 80x40 JPEG must display as 40x80 (portrait).
        let orientedURL = scratch.appendingPathComponent("portrait-exif.jpg")
        try writeSolidImage(at: orientedURL, width: 80, height: 40, red: 0.1, green: 0.8, blue: 0.2, type: .jpeg, orientation: 6)
        mark.imagePath = orientedURL.path
        let (_, orientedRect) = try XCTUnwrap(mark.stamp(in: CGSize(width: 800, height: 600)))
        XCTAssertLessThan(orientedRect.width, orientedRect.height, "EXIF-rotated portrait image watermark must stay upright")
    }

    @MainActor func testCollageAudioToggleAndPreviewMaxEdge() {
        var options = CollageOptions()
        options.includeFirstAudio = true
        options.audioIndex = 0

        // Clicking active speaker mutes all.
        CollageView.toggleAudio(options: &options, index: 0)
        XCTAssertFalse(options.includeFirstAudio)

        // Clicking tile 2 enables tile 2 audio.
        CollageView.toggleAudio(options: &options, index: 2)
        XCTAssertTrue(options.includeFirstAudio)
        XCTAssertEqual(options.audioIndex, 2)

        // Clicking tile 1 switches audio to tile 1 without muting.
        CollageView.toggleAudio(options: &options, index: 1)
        XCTAssertTrue(options.includeFirstAudio)
        XCTAssertEqual(options.audioIndex, 1)

        // Preview maxEdge for "Original" (0) must preview crisply at 1920 instead of 480.
        XCTAssertEqual(CollageLivePreviewLoader.previewMaxEdge(for: 0), 1920)
        XCTAssertEqual(CollageLivePreviewLoader.previewMaxEdge(for: 854), 854)
        XCTAssertEqual(CollageLivePreviewLoader.previewMaxEdge(for: 3840), 1920)
        XCTAssertEqual(CollageLivePreviewLoader.previewMaxEdge(for: 7680), 1920)
    }

    func testEnglishAndChineseErrorStatusDetection() {
        XCTAssertTrue(FinishedActions.isErrorStatus("Export failed: disk full", flagged: false))
        XCTAssertTrue(FinishedActions.isErrorStatus("Could not read media", flagged: false))
        XCTAssertTrue(FinishedActions.isErrorStatus("AirDrop is unavailable.", flagged: false))
        XCTAssertTrue(FinishedActions.isErrorStatus("导出失败", flagged: false))
        XCTAssertTrue(FinishedActions.isErrorStatus("Custom notice", flagged: true))
        XCTAssertFalse(FinishedActions.isErrorStatus("Processing complete", flagged: false))
        XCTAssertFalse(FinishedActions.isErrorStatus("已完成处理", flagged: false))
    }

    func testGIFDirtyRectReducesStaticBackgroundSizeAndPreservesFrames() async throws {
        let fullURL = scratch.appendingPathComponent("full.gif")
        let deltaURL = scratch.appendingPathComponent("delta.gif")
        let fullWriter = try StreamingGIFWriter(url: fullURL, enableDeltaOptimization: false)
        let deltaWriter = try StreamingGIFWriter(url: deltaURL, enableDeltaOptimization: true)

        let width = 160, height = 120
        for i in 0..<10 {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // Textured static background (harder for LZW when re-encoded full-frame).
            for y in stride(from: 0, to: height, by: 4) {
                for x in stride(from: 0, to: width, by: 4) {
                    let shade = Double(((x * 7 + y * 13) % 97)) / 120.0 + 0.1
                    ctx.setFillColor(CGColor(red: shade, green: shade * 0.8, blue: 1.0 - shade * 0.5, alpha: 1))
                    ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
            // Small moving patch in the upper-left corner only.
            ctx.setFillColor(CGColor(red: 1, green: 0.9, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 8 + i * 2, y: 8, width: 16, height: 16))
            let img = try XCTUnwrap(ctx.makeImage())
            try fullWriter.append(img, delay: 4)
            try deltaWriter.append(img, delay: 4)
        }
        try fullWriter.finish()
        try deltaWriter.finish()

        let fullSize = try XCTUnwrap(fullURL.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let deltaSize = try XCTUnwrap(deltaURL.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(deltaSize, fullSize, "Dirty-rect GIF should be smaller than full-frame GIF on static scenes")

        let decoder = FinishedGIFDecoder(url: deltaURL, maxPixelSize: 320)
        let frameCount = try await decoder.frameCount()
        XCTAssertEqual(frameCount, 10)
        let first = try await decoder.frame(at: 0)
        let last = try await decoder.frame(at: 9)
        XCTAssertEqual(first.image.width, width)
        XCTAssertEqual(last.image.height, height)
        await decoder.close()
    }

    func testFinishedStoreExplicitCollageFlagAndTargetedValidate() async throws {
        let root = scratch.appendingPathComponent("Finished", isDirectory: true)
        let store = FinishedStore(root: root)
        let gif = scratch.appendingPathComponent("sample.gif")
        try writeSolidImage(at: gif, width: 32, height: 32, red: 0.3, green: 0.6, blue: 0.9, type: .gif, orientation: nil)

        let saved = try await store.addGIF(gif, title: "实况拼图", start: 0, duration: 1)
        XCTAssertFalse(saved.isCollage, "Explicit isCollage=false must not be misclassified by title alone")

        // Place an unrelated corrupt UUID folder in Finished/.
        let corrupt = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: corrupt, withIntermediateDirectories: true)
        try Data("bad".utf8).write(to: corrupt.appendingPathComponent("item.json"))

        // Targeted validate(ids:) should validate only requested ID cleanly.
        let validated = try await store.validate(ids: [saved.id])
        XCTAssertEqual(validated.map(\.id), [saved.id])
        XCTAssertTrue(validated[0].isAvailable)
    }

    @MainActor func testModelWatermarkValidationAndNudgeCover() {
        let model = Model()
        model.url = URL(fileURLWithPath: "/tmp/demo.mov")
        model.duration = 10
        model.start = 1
        model.length = 3
        model.cover = 1.5

        model.watermarkEnabled = true
        model.watermark.imageMode = true
        model.watermark.imagePath = scratch.appendingPathComponent("missing.png").path
        XCTAssertFalse(model.validateWatermarkForExport())
        XCTAssertTrue(model.statusIsError)

        model.nudgeCover(by: 0.5)
        XCTAssertEqual(model.cover, 2.0, accuracy: 0.0001)
        model.nudgeCover(by: 5.0)
        XCTAssertLessThan(model.cover, model.length)
        model.nudgeCover(by: -10.0)
        XCTAssertEqual(model.cover, 0.0, accuracy: 0.0001)
    }

    func testHEICLivePhotoStoreAndExportAndHDRDetection() async throws {
        let src = scratch.appendingPathComponent("heic-test.mov")
        try makeVideo(at: src)

        var settings = ConversionSettings()
        settings.useHEIC = true
        let pair = try await LivePhotoEngine.convert(input: src, outputDir: scratch, baseName: "HEIC_TEST", settings: settings)
        XCTAssertEqual(pair.imageURL.pathExtension.uppercased(), "HEIC")

        let root = scratch.appendingPathComponent("FinishedHEIC", isDirectory: true)
        let store = FinishedStore(root: root)
        let item = try await store.addLive(pair, title: "HEIC Clip", start: 0, duration: pair.clipDuration, isCollage: true)
        XCTAssertEqual(item.resolvedImageExtension, "HEIC")
        XCTAssertTrue(item.isCollage)
        XCTAssertEqual(item.imageURL(in: root).lastPathComponent, "LivePhoto.HEIC")

        let validated = try await store.validate(ids: [item.id])
        XCTAssertEqual(validated.count, 1)
        XCTAssertTrue(validated[0].isAvailable)

        let exportDir = scratch.appendingPathComponent("ExportHEIC", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let published = try await FinishedExport.publish(validated, from: root, to: exportDir)
        XCTAssertEqual(published.count, 2)
        XCTAssertTrue(published.contains { $0.pathExtension.uppercased() == "HEIC" })
        XCTAssertTrue(published.contains { $0.pathExtension.uppercased() == "MOV" })

        // Verify SDR track detection returns isHDR == false.
        let tracks = try await AVURLAsset(url: src).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let profile = await Transcode.detectColorProfile(for: track)
        XCTAssertFalse(profile.isHDR)
    }

    private func writeSolidImage(at url: URL, width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat, type: UTType, orientation: Int?) throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let img = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var props: [CFString: Any] = [:]
        if let orientation { props[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(dest, img, props.isEmpty ? nil : props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func centerRGB(of image: CGImage) -> (r: Int, g: Int, b: Int) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let idx = ((h / 2) * w + (w / 2)) * 4
        return (Int(bytes[idx]), Int(bytes[idx + 1]), Int(bytes[idx + 2]))
    }

    private func makeVideo(at url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<15 {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 120, kCVPixelFormatType_32ARGB, nil, &pb)
            let p = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(p, [])
            memset(CVPixelBufferGetBaseAddress(p), Int32(40 + i * 8), CVPixelBufferGetDataSize(p))
            CVPixelBufferUnlockBaseAddress(p, [])
            while !input.isReadyForMoreMediaData { usleep(1000) }
            XCTAssertTrue(adaptor.append(p, withPresentationTime: CMTime(value: Int64(i), timescale: 30)))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        XCTAssertEqual(writer.status, .completed)
    }
}
