import AVFoundation
import CoreImage
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import Foundation

struct GIFRecipe: Equatable, Sendable {
 let input:URL
 let start:Double
 let length:Double
 let maxEdge:Int
 let fps:Int
 var quarterTurns:Int = 0
 var watermark:Watermark? = nil
 var crop:CropRegion? = nil
 var speed:Double = 1
}

struct GIFSizeEstimate: Sendable {
 let bytes:Int64
 let sampledFrames:Int
 let totalFrames:Int
}

/// Serialize estimates, including cancellation, so rapid edits cannot stack decoders.
actor GIFSizeEstimator {
 static let shared=GIFSizeEstimator()
 private var previous:Task<GIFSizeEstimate,Error>?
 private var cachedRecipe:GIFRecipe?
 private var cachedStamp:Date?
 private var cachedEstimate:GIFSizeEstimate?
 func estimate(_ recipe:GIFRecipe) async throws -> GIFSizeEstimate {
  let stamp=try? recipe.input.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
  if recipe == cachedRecipe,stamp == cachedStamp,let cachedEstimate { return cachedEstimate }
  let preceding=previous
  let task=Task.detached(priority:.utility) {
   _ = await preceding?.result
   try Task.checkCancellation()
   return try await GIFExporter.estimate(recipe)
  }
  previous=task
  let value=try await withTaskCancellationHandler { try await task.value } onCancel:{ task.cancel() }
  try Task.checkCancellation()
  cachedRecipe=recipe;cachedStamp=stamp;cachedEstimate=value
  return value
 }
}

private final class GIFGeneratorCancellation: @unchecked Sendable {
 let generator: AVAssetImageGenerator
 init(_ generator: AVAssetImageGenerator) { self.generator = generator }
 func cancel() { generator.cancelAllCGImageGeneration() }
}

enum GIFExporter {
 private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

 static func run(input:URL,output:URL,start:Double,length:Double,maxEdge:Int,fps:Int,quarterTurns:Int = 0,watermark:Watermark? = nil,crop:CropRegion? = nil,speed:Double = 1,progress:(@Sendable(Int,Int)->Void)?=nil) async throws {
  let recipe=GIFRecipe(input:input,start:start,length:length,maxEdge:maxEdge,fps:fps,quarterTurns:quarterTurns,watermark:watermark,crop:crop,speed:speed)
  let temp=output.deletingLastPathComponent().appendingPathComponent(".gif-\(UUID().uuidString).gif")
  defer { try? FileManager.default.removeItem(at:temp) }
  _ = try await encode(recipe,output:temp,sampleOnly:false,progress:progress)
  try Task.checkCancellation()
  if FileManager.default.fileExists(atPath:output.path) { _=try FileManager.default.replaceItemAt(output,withItemAt:temp) } else { try FileManager.default.moveItem(at:temp,to:output) }
 }

 static func estimate(_ recipe:GIFRecipe) async throws -> GIFSizeEstimate {
  let temp=FileManager.default.temporaryDirectory.appendingPathComponent("LivePhoto-GIFEstimate-\(UUID().uuidString).gif")
  defer { try? FileManager.default.removeItem(at:temp) }
  let (count,samples)=try await encode(recipe,output:temp,sampleOnly:true,progress:nil)
  let bytes=try temp.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
  // 32-byte stream header + trailer; the remaining independent frame blocks
  // use exactly the same palette/LZW encoder as the final output.
  let estimate=Double(max(0,bytes-33))/Double(samples)*Double(count)+33
  guard estimate.isFinite,estimate<Double(Int64.max) else { throw EngineError.cannotWrite("GIF 片段过长") }
  return GIFSizeEstimate(bytes:Int64(estimate.rounded()),sampledFrames:samples,totalFrames:count)
 }

 private static func encode(_ recipe:GIFRecipe,output:URL,sampleOnly:Bool,progress:(@Sendable(Int,Int)->Void)?) async throws -> (Int,Int) {
  try Task.checkCancellation()
  try MediaTiming.validate(speed:recipe.speed)
  if let crop=recipe.crop {
   let r=crop.rect
   guard r.minX.isFinite,r.minY.isFinite,r.width.isFinite,r.height.isFinite,r.width>0,r.height>0,r.minX>=0,r.minY>=0,r.maxX<=1.00000001,r.maxY<=1.00000001 else { throw EngineError.cannotWrite("裁切范围无效") }
  }
  let activeCrop=recipe.crop.flatMap { $0.isFull ? nil : $0 }
  let asset=try await Rotation.asset(url:recipe.input,turns:recipe.quarterTurns)
  let total=try await asset.load(.duration).seconds
  let track=try await asset.loadTracks(withMediaType:.video).first
  let sourceFPS=try await track?.load(.nominalFrameRate) ?? 30
  let fps=recipe.fps == 0 ? min(50,max(1,Double(sourceFPS)*recipe.speed)) : Double(recipe.fps)
  guard recipe.length.isFinite,recipe.start.isFinite,total.isFinite,recipe.length>0,recipe.start>=0,recipe.start<total,fps.isFinite,fps>=1,fps<=50,recipe.maxEdge>=0 else { throw EngineError.cannotWrite("GIF 时间范围或帧率无效") }
  let outputLength=min(recipe.length,total-recipe.start)/recipe.speed
  let ticks=max(2,round(outputLength*100))
  let frameCount=min(ceil(outputLength*fps-1e-8),floor(ticks/2))
  guard frameCount.isFinite,frameCount<Double(Int.max) else { throw EngineError.cannotWrite("GIF 片段过长") }
  let count=max(1,Int(frameCount))
  let indices=sampleOnly ? Array(Set([0,count/2,count-1])).sorted() : []
  let sampleCount=sampleOnly ? indices.count : count

  // Sequential AVAssetReader decoding avoids dozens of random-access GOP seeks on full exports.
  if !sampleOnly, count >= 4, let videoTrack = track,
     let orientation = try? await orthogonalOrientation(for: videoTrack) {
   let sequentialSucceeded = try await encodeSequential(
    asset: asset, track: videoTrack, orientation: orientation,
    recipe: recipe, activeCrop: activeCrop, total: total,
    fps: fps, ticks: ticks, count: count, output: output, progress: progress
   )
   if sequentialSucceeded { return (count, count) }
   try? FileManager.default.removeItem(at: output)
  }

  let stream=try StreamingGIFWriter(url:output,enableDeltaOptimization:!sampleOnly)
  let generator=AVAssetImageGenerator(asset:asset)
  generator.appliesPreferredTrackTransform=true
  generator.maximumSize=activeCrop == nil ? CGSize(width:recipe.maxEdge,height:recipe.maxEdge) : .zero
  generator.requestedTimeToleranceBefore = .zero;generator.requestedTimeToleranceAfter = .zero
  let cancellation=GIFGeneratorCancellation(generator)
  try await withTaskCancellationHandler {
   for j in 0..<sampleCount {
    try Task.checkCancellation()
    let i=sampleOnly ? indices[j] : j
    let t=recipe.start+Double(i)/fps*recipe.speed
    let (image,_)=try await generator.image(at:CMTime(seconds:t,preferredTimescale:60000))
    try Task.checkCancellation()
    let a=round(Double(i)*ticks/Double(count)),b=round(Double(i+1)*ticks/Double(count))
    try autoreleasepool {
     let cropped:CGImage
     if let activeCrop {
      let region=activeCrop.pixelRect(in:CGSize(width:image.width,height:image.height))
      guard let cut=image.cropping(to:region) else { throw EngineError.cannotWrite("无法裁切 GIF 画面") }
      cropped=try resized(cut,maxEdge:recipe.maxEdge)
     } else { cropped=image }
     try stream.append(recipe.watermark?.applying(to:cropped) ?? cropped,delay:Int(b-a))
    }
    progress?(j+1,count)
   }
  } onCancel: {
   cancellation.cancel()
  }
  try stream.finish()
  return (count,sampleCount)
 }

 private static func orthogonalOrientation(for track: AVAssetTrack) async throws -> CGImagePropertyOrientation? {
  let t = try await track.load(.preferredTransform)
  let a = Int(t.a.rounded()), b = Int(t.b.rounded()), c = Int(t.c.rounded()), d = Int(t.d.rounded())
  guard abs(t.a - CGFloat(a)) < 0.01, abs(t.b - CGFloat(b)) < 0.01,
        abs(t.c - CGFloat(c)) < 0.01, abs(t.d - CGFloat(d)) < 0.01 else { return nil }
  switch (a, b, c, d) {
  case (1, 0, 0, 1): return .up
  case (0, 1, -1, 0): return .right
  case (-1, 0, 0, -1): return .down
  case (0, -1, 1, 0): return .left
  default: return nil
  }
 }

 private static func encodeSequential(
  asset: AVAsset, track: AVAssetTrack, orientation: CGImagePropertyOrientation,
  recipe: GIFRecipe, activeCrop: CropRegion?, total: Double,
  fps: Double, ticks: Double, count: Int, output: URL,
  progress: (@Sendable(Int, Int) -> Void)?
 ) async throws -> Bool {
  guard let reader = try? AVAssetReader(asset: asset) else { return false }
  let lastTarget = recipe.start + Double(count - 1) / fps * recipe.speed
  let rangeStart = max(0, recipe.start - 0.5)
  let rangeEnd = min(total, lastTarget + 0.5)
  reader.timeRange = CMTimeRange(
   start: CMTime(seconds: rangeStart, preferredTimescale: 60000),
   end: CMTime(seconds: rangeEnd, preferredTimescale: 60000)
  )
  let outputSettings: [String: Any] = [
   kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
  ]
  let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
  trackOutput.alwaysCopiesSampleData = false
  guard reader.canAdd(trackOutput) else { return false }
  reader.add(trackOutput)
  guard reader.startReading() else { return false }
  defer { if reader.status == .reading { reader.cancelReading() } }

  var currentSample: (pts: Double, buffer: CVPixelBuffer)?
  var nextSample: (pts: Double, buffer: CVPixelBuffer)?
  func pullNext() -> (pts: Double, buffer: CVPixelBuffer)? {
   while let sample = trackOutput.copyNextSampleBuffer() {
    let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
    if pts.isFinite, let pb = CMSampleBufferGetImageBuffer(sample) {
     return (pts, pb)
    }
   }
   return nil
  }
  currentSample = pullNext()
  guard currentSample != nil else { return false }
  nextSample = pullNext()

  let stream = try StreamingGIFWriter(url: output, enableDeltaOptimization: true)
  var lastRenderedPTS: Double?
  var lastRenderedImage: CGImage?

  for i in 0..<count {
   try Task.checkCancellation()
   let target = recipe.start + Double(i) / fps * recipe.speed
   while let next = nextSample, next.pts <= target + 1e-6 {
    currentSample = next
    nextSample = pullNext()
   }
   guard let chosen = currentSample else { return false }
   let a = round(Double(i) * ticks / Double(count))
   let b = round(Double(i + 1) * ticks / Double(count))
   try autoreleasepool {
    let finalFrame: CGImage
    if let cachedPTS = lastRenderedPTS, abs(cachedPTS - chosen.pts) < 1e-7, let cached = lastRenderedImage {
     finalFrame = cached
    } else {
     let ci = CIImage(cvPixelBuffer: chosen.buffer).oriented(orientation)
     let extent = ci.extent
     let oriented = extent.origin == .zero ? ci : ci.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
     guard let baseImage = sharedCIContext.createCGImage(oriented, from: CGRect(origin: .zero, size: extent.size)) else {
      throw EngineError.cannotWrite("无法解码 GIF 画面")
     }
     let cropped: CGImage
     if let activeCrop {
      let region = activeCrop.pixelRect(in: CGSize(width: baseImage.width, height: baseImage.height))
      guard let cut = baseImage.cropping(to: region) else { throw EngineError.cannotWrite("无法裁切 GIF 画面") }
      cropped = try resized(cut, maxEdge: recipe.maxEdge)
     } else {
      cropped = try resized(baseImage, maxEdge: recipe.maxEdge)
     }
     finalFrame = recipe.watermark?.applying(to: cropped) ?? cropped
     lastRenderedPTS = chosen.pts
     lastRenderedImage = finalFrame
    }
    try stream.append(finalFrame, delay: Int(b - a))
   }
   progress?(i + 1, count)
  }
  if reader.status == .failed { return false }
  try stream.finish()
  return true
 }

 private static func resized(_ image:CGImage,maxEdge:Int) throws -> CGImage {
  guard maxEdge>0,max(image.width,image.height)>maxEdge else { return image }
  let scale=Double(maxEdge)/Double(max(image.width,image.height))
  let width=max(1,Int((Double(image.width)*scale).rounded())),height=max(1,Int((Double(image.height)*scale).rounded()))
  guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw EngineError.cannotWrite("无法缩放裁切画面") }
  context.interpolationQuality = .high
  context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
  guard let result=context.makeImage() else { throw EngineError.cannotWrite("无法读取裁切画面") }
  return result
 }
}

/// ImageIO performs quantization/LZW for each frame. This writer preserves those
/// compressed bytes, adding a local palette, explicit animation timing, and
/// optional inter-frame dirty-rectangle cropping for smaller files.
final class StreamingGIFWriter {
 private let file:FileHandle
 private let enableDeltaOptimization:Bool
 private var size:(Int,Int)?
 private var previousRGBA:[UInt8]?
 private var closed=false
 init(url:URL,enableDeltaOptimization:Bool = false) throws {
  guard FileManager.default.createFile(atPath:url.path,contents:nil) else { throw EngineError.cannotWrite("无法创建 GIF") }
  file=try FileHandle(forWritingTo:url)
  self.enableDeltaOptimization=enableDeltaOptimization
 }
 deinit { if !closed { try? file.close() } }
 func append(_ image:CGImage,delay:Int) throws {
  guard image.width>0,image.height>0,image.width<=65535,image.height<=65535 else { throw EngineError.cannotWrite("GIF 尺寸超出格式限制") }
  if let size { guard size.0==image.width,size.1==image.height else { throw EngineError.cannotWrite("GIF 帧尺寸不一致") } }
  else {
   size=(image.width,image.height)
   var header=Data("GIF89a".utf8)
   header.append(contentsOf:word(image.width)+word(image.height)+[0x70,0,0]) // no global palette
   header.append(contentsOf:[0x21,0xFF,0x0B]);header.append(Data("NETSCAPE2.0".utf8));header.append(contentsOf:[3,1,0,0,0])
   try file.write(contentsOf:header)
  }

  var frameToEncode = image
  var offsetX = 0
  var offsetY = 0
  if enableDeltaOptimization {
   if let currentRGBA = rasterizeRGBA(image) {
    if let prev = previousRGBA, prev.count == currentRGBA.count {
     let dirty = dirtyRect(previous: prev, current: currentRGBA, width: image.width, height: image.height)
     if let dirty {
      let fullArea = image.width * image.height
      let dirtyArea = Int(dirty.width) * Int(dirty.height)
      if dirtyArea * 4 < fullArea * 3, let cropped = image.cropping(to: dirty) {
       frameToEncode = cropped
       offsetX = Int(dirty.minX)
       offsetY = Int(dirty.minY)
      }
     } else if let tiny = image.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)) {
      // Identical consecutive frame: preserve frame count & timing with a 1×1 patch.
      frameToEncode = tiny
      offsetX = 0
      offsetY = 0
     }
    }
    previousRGBA = currentRGBA
   }
  }

  let encoded=NSMutableData()
  guard let destination=CGImageDestinationCreateWithData(encoded,UTType.gif.identifier as CFString,1,nil) else { throw EngineError.cannotWrite("无法创建 GIF 帧") }
  CGImageDestinationAddImage(destination,frameToEncode,nil)
  guard CGImageDestinationFinalize(destination) else { throw EngineError.cannotWrite("GIF 帧编码失败") }
  let frame=try Self.imageBlock(encoded as Data,left:offsetX,top:offsetY)
  let ticks=min(65535,max(2,delay))
  // Disposal 0x04 = Do Not Dispose (keep canvas for subsequent dirty-rect frames).
  // When delta optimization is disabled (e.g. estimator), retain disposal 0x08.
  let disposal:UInt8 = enableDeltaOptimization ? 0x04 : 0x08
  try file.write(contentsOf:Data([0x21,0xF9,4,disposal | frame.transparentFlag]+word(ticks)+[frame.transparentIndex,0]))
  try file.write(contentsOf:frame.data)
 }
 func finish() throws {
  guard size != nil,!closed else { throw EngineError.cannotWrite("GIF 没有画面") }
  try file.write(contentsOf:Data([0x3B]));try file.close();closed=true
 }
 private func word(_ value:Int)->[UInt8] { [UInt8(value & 255),UInt8((value>>8)&255)] }

 private func rasterizeRGBA(_ image: CGImage) -> [UInt8]? {
  let w = image.width, h = image.height
  let (count, overflow) = (w * 4).multipliedReportingOverflow(by: h)
  guard !overflow, count > 0, count <= 128 * 1024 * 1024 else { return nil }
  var buffer = [UInt8](repeating: 0, count: count)
  let ok = buffer.withUnsafeMutableBytes { ptr -> Bool in
   guard let base = ptr.baseAddress,
         let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
   ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
   return true
  }
  return ok ? buffer : nil
 }

 private func dirtyRect(previous: [UInt8], current: [UInt8], width: Int, height: Int) -> CGRect? {
  var minX = width, minY = height, maxX = -1, maxY = -1
  let threshold = 2
  previous.withUnsafeBufferPointer { prevPtr in
   current.withUnsafeBufferPointer { currPtr in
    guard let p = prevPtr.baseAddress, let c = currPtr.baseAddress else { return }
    for y in 0..<height {
     let row = y * width * 4
     for x in 0..<width {
      let idx = row + x * 4
      if abs(Int(p[idx]) - Int(c[idx])) > threshold ||
         abs(Int(p[idx + 1]) - Int(c[idx + 1])) > threshold ||
         abs(Int(p[idx + 2]) - Int(c[idx + 2])) > threshold {
       if x < minX { minX = x }
       if x > maxX { maxX = x }
       if y < minY { minY = y }
       if y > maxY { maxY = y }
      }
     }
    }
   }
  }
  guard maxX >= minX, maxY >= minY else { return nil }
  return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
 }

 static func imageBlock(_ data:Data,left:Int = 0,top:Int = 0) throws -> (data:Data,transparentFlag:UInt8,transparentIndex:UInt8) {
  let bytes=[UInt8](data)
  func invalid()->EngineError { .cannotWrite("系统返回了无效 GIF 帧") }
  guard bytes.count>=13,String(bytes:bytes[0..<3],encoding:.ascii)=="GIF" else { throw invalid() }
  var offset=13
  let globalBits=bytes[10]&7,globalCount=bytes[10]&0x80 == 0 ? 0 : 3*(1<<(Int(globalBits)+1))
  guard offset+globalCount<=bytes.count else { throw invalid() }
  let globalPalette=Array(bytes[offset..<offset+globalCount]);offset+=globalCount
  var transparentFlag:UInt8=0,transparentIndex:UInt8=0
  func skipBlocks(_ start:Int)throws->Int {
   var p=start
   while p<bytes.count { let n=Int(bytes[p]);p+=1;guard p+n<=bytes.count else { throw invalid() };p+=n;if n==0{return p} }
   throw invalid()
  }
  while offset<bytes.count {
   let marker=bytes[offset];offset+=1
   if marker==0x21 {
    guard offset<bytes.count else { throw invalid() };let label=bytes[offset];offset+=1
    if label==0xF9 {
     guard offset+6<=bytes.count,bytes[offset]==4 else { throw invalid() }
     transparentFlag=bytes[offset+1]&1;transparentIndex=bytes[offset+4]
    }
    offset=try skipBlocks(offset)
   } else if marker==0x2C {
    guard offset+9<=bytes.count else { throw invalid() }
    var descriptor=Array(bytes[offset..<offset+9]);offset+=9
    descriptor[0]=UInt8(left & 255); descriptor[1]=UInt8((left >> 8) & 255)
    descriptor[2]=UInt8(top & 255); descriptor[3]=UInt8((top >> 8) & 255)
    let localBits=descriptor[8]&7,hasLocal=descriptor[8]&0x80 != 0
    let localCount=hasLocal ? 3*(1<<(Int(localBits)+1)) : 0
    guard offset+localCount<bytes.count else { throw invalid() }
    let palette=hasLocal ? Array(bytes[offset..<offset+localCount]) : globalPalette
    guard !palette.isEmpty else { throw invalid() };offset+=localCount
    descriptor[8]=(descriptor[8]&0x60)|0x80|(hasLocal ? localBits : globalBits)
    let payloadStart=offset;offset+=1 // LZW minimum code size, then data sub-blocks
    let end=try skipBlocks(offset)
    var result=Data([0x2C]);result.append(contentsOf:descriptor);result.append(contentsOf:palette);result.append(contentsOf:bytes[payloadStart..<end])
    return (result,transparentFlag,transparentIndex)
   } else { throw invalid() }
  }
  throw invalid()
 }
}
