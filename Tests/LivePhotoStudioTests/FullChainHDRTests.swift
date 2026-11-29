import XCTest
import AVFoundation
import CoreImage
import CoreVideo
import ImageIO
@testable import LivePhotoStudio

final class FullChainHDRTests: XCTestCase {
    private static let extLinear = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!
    private static let hlgCS = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
    private static let ciCtx = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020)!,
        .workingFormat: CIFormat.RGBAh,
    ])

    /// Creates a real 10-bit HLG HDR HEVC MOV with an unmistakable 3.5x extended-linear
    /// highlight patch in the top-left corner (in unrotated visual coordinates) so both
    /// HDR headroom survival and rotation orientation can be verified.
    private func makeHLGClip(
        at url: URL,
        width: Int = 320,
        height: Int = 180,
        frames: Int = 30,
        preferredTransform: CGAffineTransform = .identity
    ) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel",
            ],
        ])
        input.transform = preferredTransform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let bg = CIImage(color: CIColor(red: 0.12, green: 0.22, blue: 0.48, alpha: 1.0, colorSpace: Self.extLinear)!)
            .cropped(to: bounds)
        // Core Image Y-up: top-left quadrant is x in [0, w/2), y in [h/2, h).
        let topLeftHDR = CIImage(color: CIColor(red: 3.6, green: 3.4, blue: 2.8, alpha: 1.0, colorSpace: Self.extLinear)!)
            .cropped(to: CGRect(x: 10, y: height / 2 + 10, width: width / 2 - 20, height: height / 2 - 20))
        let frame = topLeftHDR.composited(over: bg)

        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            let buffer = try XCTUnwrap(pb)
            CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            Self.ciCtx.render(frame, to: buffer, bounds: bounds, colorSpace: Self.hlgCS)
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        XCTAssertEqual(writer.status, .completed, "HLG writer failed: \(String(describing: writer.error))")
    }

    private func makeSDRClip(at url: URL, width: Int = 320, height: Int = 180, frames: Int = 30) throws {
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
        let bg = CIImage(color: CIColor(red: 0.2, green: 0.5, blue: 0.3, alpha: 1.0))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            let buffer = try XCTUnwrap(pb)
            Self.ciCtx.render(bg, to: buffer, bounds: bg.extent, colorSpace: srgb)
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        XCTAssertEqual(writer.status, .completed)
    }

    private func firstVideoTrack(of url: URL) async throws -> AVAssetTrack {
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        return try XCTUnwrap(tracks.first)
    }

    private func maxExtendedLinearLuma(ofVideo url: URL) async throws -> Float {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        defer { reader.cancelReading() }
        let sample = try XCTUnwrap(output.copyNextSampleBuffer())
        let pb = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        let ci = CIImage(cvPixelBuffer: pb)
        let maxFilter = try XCTUnwrap(CIFilter(name: "CIAreaMaximum", parameters: [
            kCIInputImageKey: ci,
            kCIInputExtentKey: CIVector(cgRect: ci.extent),
        ]))
        var rgba = [Float](repeating: 0, count: 4)
        Self.ciCtx.render(
            try XCTUnwrap(maxFilter.outputImage),
            toBitmap: &rgba,
            rowBytes: 16,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBAf,
            colorSpace: Self.extLinear
        )
        return max(rgba[0], max(rgba[1], rgba[2]))
    }

    func testFullChainHDRLivePhotoCoverAndVideoForJPEGAndHEIC() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hdr-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("source_hlg.mov")
        try makeHLGClip(at: src)

        for useHEIC in [false, true] {
            let outDir = dir.appendingPathComponent(useHEIC ? "heic" : "jpg", isDirectory: true)
            var settings = ConversionSettings()
            settings.useHEIC = useHEIC
            settings.frameTime = 0.4
            let pair = try await LivePhotoEngine.convert(input: src, outputDir: outDir, baseName: "HDRLive", settings: settings)

            let checks = await Verifier.verify(imageURL: pair.imageURL, movURL: pair.movURL)
            XCTAssertTrue(checks.allSatisfy { $0.status == .pass }, "Verifier failed for useHEIC=\(useHEIC): \(checks)")

            // Cover must carry HDR Gain Map!
            XCTAssertTrue(
                HDRStillExtractor.hasHDRGainMap(at: pair.imageURL),
                "Expected HDR Gain Map on \(pair.imageURL.lastPathComponent)"
            )

            // Video track must preserve HDR!
            let movTrack = try await firstVideoTrack(of: pair.movURL)
            let profile = await Transcode.detectColorProfile(for: movTrack)
            XCTAssertTrue(profile.isHDR, "Expected HDR MOV output for useHEIC=\(useHEIC)")
        }
    }

    func testRotatedPortraitHDRCoverMatchesAVAssetImageGeneratorOrientation() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hdr-rot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 90° clockwise rotation (standard portrait iPhone recording of 320x180 sensor -> 180x320 display)
        let rot90 = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        let src = dir.appendingPathComponent("portrait_hlg.mov")
        try makeHLGClip(at: src, width: 320, height: 180, frames: 24, preferredTransform: rot90)

        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        var settings = ConversionSettings()
        settings.useHEIC = true
        let pair = try await LivePhotoEngine.convert(input: src, outputDir: outDir, baseName: "PortraitHDR", settings: settings)

        XCTAssertTrue(HDRStillExtractor.hasHDRGainMap(at: pair.imageURL))
        let imgSrc = try XCTUnwrap(CGImageSourceCreateWithURL(pair.imageURL as CFURL, nil))
        let hdrCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(imgSrc, 0, nil))
        XCTAssertEqual(hdrCG.width, 180)
        XCTAssertEqual(hdrCG.height, 320)

        // Compare top-right vs bottom-left brightness against AVAssetImageGenerator reference:
        // Original top-left bright patch rotated 90° CW must move to top-right quadrant!
        func avgBrightness(_ cg: CGImage, region: CGRect) -> Double {
            guard let cropped = cg.cropping(to: region) else { return 0 }
            let ci = CIImage(cgImage: cropped)
            let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)])!
            var px = [UInt8](repeating: 0, count: 4)
            Self.ciCtx.render(f.outputImage!, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3.0
        }

        let topRight = CGRect(x: 100, y: 20, width: 60, height: 120)
        let bottomLeft = CGRect(x: 20, y: 180, width: 60, height: 120)
        let refGen = AVAssetImageGenerator(asset: AVURLAsset(url: src))
        refGen.appliesPreferredTrackTransform = true
        let (refCG, _) = try await refGen.image(at: CMTime(seconds: 0.4, preferredTimescale: 60000))

        XCTAssertGreaterThan(avgBrightness(refCG, region: topRight), avgBrightness(refCG, region: bottomLeft) + 40)
        XCTAssertGreaterThan(avgBrightness(hdrCG, region: topRight), avgBrightness(hdrCG, region: bottomLeft) + 40,
                             "HDR cover orientation did not match rotated 90° CW video orientation")
    }

    func testHDRTranscodeWithWatermarkPreservesHDRAndHeadroom() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hdr-wm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("source_hlg.mov")
        try makeHLGClip(at: src)

        var wm = Watermark()
        wm.text = "实况工坊 HDR"
        wm.position = 0
        wm.opacity = 0.8

        let hevcOut = dir.appendingPathComponent("wm_hevc.mov")
        try await Transcode.run(input: src, output: hevcOut, start: 0, end: 0.8, maxEdge: 0, fps: 30, hevc: true, watermark: wm)
        let hevcTrack = try await firstVideoTrack(of: hevcOut)
        let hevcProfile = await Transcode.detectColorProfile(for: hevcTrack)
        XCTAssertTrue(hevcProfile.isHDR, "HEVC watermark transcode should preserve HDR")
        let headroom = try await maxExtendedLinearLuma(ofVideo: hevcOut)
        XCTAssertGreaterThan(headroom, 1.5, "Expected real HDR highlight headroom > 1.5 after watermark compositing, got \(headroom)")

        // H.264 must cleanly fall back to SDR
        let h264Out = dir.appendingPathComponent("wm_h264.mov")
        try await Transcode.run(input: src, output: h264Out, start: 0, end: 0.8, maxEdge: 0, fps: 30, hevc: false, watermark: wm)
        let h264Track = try await firstVideoTrack(of: h264Out)
        let h264Profile = await Transcode.detectColorProfile(for: h264Track)
        XCTAssertFalse(h264Profile.isHDR)
    }

    func testHDRCollagePreservesFullHDRVideoAndCoverGainMap() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hdr-collage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let hdr1 = dir.appendingPathComponent("hdr1.mov")
        let hdr2 = dir.appendingPathComponent("hdr2.mov")
        let sdr1 = dir.appendingPathComponent("sdr1.mov")
        try makeHLGClip(at: hdr1)
        try makeHLGClip(at: hdr2)
        try makeSDRClip(at: sdr1)

        // Case 1: Two HDR clips -> HDR collage video + HDR Gain Map cover
        var opts = CollageOptions()
        opts.duration = 0.8
        opts.fps = 30
        let pair1 = try await LiveCollage.generate(inputs: [hdr1, hdr2], options: opts, in: dir.appendingPathComponent("c1"))
        let checks1 = await Verifier.verify(imageURL: pair1.imageURL, movURL: pair1.movURL)
        XCTAssertTrue(checks1.allSatisfy { $0.status == .pass })
        let track1 = try await firstVideoTrack(of: pair1.movURL)
        let profile1 = await Transcode.detectColorProfile(for: track1)
        XCTAssertTrue(profile1.isHDR, "HDR collage video should preserve HDR")
        XCTAssertTrue(HDRStillExtractor.hasHDRGainMap(at: pair1.imageURL), "HDR collage cover should carry HDR Gain Map")

        // Case 2: Mixed HDR + SDR clips -> HLG HDR collage video + HDR Gain Map cover
        let pair2 = try await LiveCollage.generate(inputs: [hdr1, sdr1], options: opts, in: dir.appendingPathComponent("c2"))
        let checks2 = await Verifier.verify(imageURL: pair2.imageURL, movURL: pair2.movURL)
        XCTAssertTrue(checks2.allSatisfy { $0.status == .pass })
        let track2 = try await firstVideoTrack(of: pair2.movURL)
        let profile2 = await Transcode.detectColorProfile(for: track2)
        XCTAssertTrue(profile2.isHDR, "Mixed HDR+SDR collage should preserve HLG HDR")
        XCTAssertTrue(HDRStillExtractor.hasHDRGainMap(at: pair2.imageURL), "Mixed HDR+SDR collage cover should carry HDR Gain Map")
    }
}
