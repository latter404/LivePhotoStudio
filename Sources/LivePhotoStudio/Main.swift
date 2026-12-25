import SwiftUI
import AVKit
import Photos
import UniformTypeIdentifiers
import Observation

@MainActor @Observable final class Model {
 static let shared = Model()
 var url: URL?
 var player = AVPlayer()
 var duration = 3.0
 var start = 0.0
 var length = 3.0
 private(set) var durationWasCustomized = false
 var cover = 1.5
 var quarterTurns = 0
 var speed = 1.0
 var outputDuration:Double { length / speed }
 var watermarkEnabled = false
 var watermark = Watermark()
 init() {
  let defaults=UserDefaults.standard
  watermark.text=defaults.string(forKey:"watermark.text") ?? ""
  if let path=defaults.string(forKey:"watermark.imagePath"), !path.isEmpty { watermark.imagePath=path }
  watermark.imageMode=defaults.bool(forKey:"watermark.imageMode")
  if defaults.object(forKey:"watermark.scale") != nil { watermark.scale=min(0.10,max(0.02,defaults.double(forKey:"watermark.scale"))) }
  if defaults.object(forKey:"watermark.opacity") != nil { watermark.opacity=min(1,max(0.15,defaults.double(forKey:"watermark.opacity"))) }
  watermark.position=min(5,max(0,defaults.integer(forKey:"watermark.position")))
  if let value=defaults.object(forKey:"watermark.freeX") as? Double, value.isFinite { watermark.freeX=min(1,max(0,value)) }
  if let value=defaults.object(forKey:"watermark.freeY") as? Double, value.isFinite { watermark.freeY=min(1,max(0,value)) }
  if watermark.imageMode, let imgURL = watermark.imageURL, watermark.imageAvailable {
   Watermark.preloadImage(at: imgURL)
  }
 }
 var watermarkPercent:Double {
  get { watermark.scale*100 }
  set { if newValue.isFinite { watermark.scale=(min(10,max(2,newValue))*10).rounded()/1000 } }
 }
 var watermarkOpacityPercent:Double {
  get { watermark.opacity*100 }
  set { if newValue.isFinite { watermark.opacity=min(100,max(15,newValue))/100 } }
 }
 func watermarkChanged() { invalidateCropResult() }
 func chooseWatermarkImage() {
  Task { @MainActor in
   guard let url=await FilePanels.selectWatermarkImage() else { return }
   let normalized = url.standardizedFileURL
   Watermark.preloadImage(at: normalized)
   watermark.imagePath=normalized.path;watermark.imageMode=true
   watermarkChanged();rememberWatermark()
  }
 }
 func removeWatermarkImage() {
  watermark.imagePath=nil;watermark.imageMode=false;watermarkChanged();rememberWatermark()
 }
 func rememberWatermark() {
  let defaults=UserDefaults.standard
  defaults.set(watermark.text,forKey:"watermark.text");defaults.set(watermark.scale,forKey:"watermark.scale")
  defaults.set(watermark.imagePath,forKey:"watermark.imagePath");defaults.set(watermark.imageMode,forKey:"watermark.imageMode")
  defaults.set(watermark.position,forKey:"watermark.position");defaults.set(watermark.opacity,forKey:"watermark.opacity")
  defaults.set(watermark.freeX,forKey:"watermark.freeX");defaults.set(watermark.freeY,forKey:"watermark.freeY")
 }
 var sourceDisplaySize = CGSize(width:16,height:9)
 var sourceFPS: Double = 30
 var sourceIsHDR = false
 var activeWatermark: Watermark? { watermarkEnabled && watermark.active ? watermark : nil }
 var orientedDisplaySize: CGSize { quarterTurns % 2 == 0 ? sourceDisplaySize : CGSize(width:sourceDisplaySize.height,height:sourceDisplaySize.width) }
 var cropPreset:CropPreset = .original
 var cropRegion:CropRegion = .full
 var cropEditing=false
 var activeCrop:CropRegion? { cropPreset != .off && !cropRegion.isFull ? cropRegion : nil }
 var displayCropRect:CGRect {
  var rect=activeCrop?.pixelRect(in:orientedDisplaySize) ?? CGRect(origin:.zero,size:orientedDisplaySize)
  if activeCrop != nil && !gifMode { rect.size=CGSize(width:max(2,floor(rect.width/2)*2),height:max(2,floor(rect.height/2)*2)) }
  return rect
 }
 var outputDisplaySize:CGSize { displayCropRect.size }
 func setCropPreset(_ preset:CropPreset) {
  guard !busy else { return }
  let wasFull=cropRegion.isFull
  cropPreset=preset == .off ? .original : preset
  if preset == .off || preset == .original { cropRegion = .full;cropEditing=false }
  else if preset == .free {
   if wasFull { cropRegion=CropRegion(rect:CGRect(x:0.1,y:0.1,width:0.8,height:0.8)) }
   cropEditing=true
  } else {
   cropRegion=preset.fittedRegion(in:orientedDisplaySize,center:CGPoint(x:cropRegion.rect.midX,y:cropRegion.rect.midY));cropEditing=true
  }
  invalidateCropResult()
 }
 func invalidateCropResult() { result=nil;gifResult=nil }

 var gifMode = false
 var gifCustom = false
 var gifEdge = 0
 var gifFPS = 0
 var gifResult: URL?
 var lastGIFSize:(recipe:GIFRecipe,bytes:Int64)?
 var currentGIFRecipe:GIFRecipe? {
  guard let url else { return nil }
  return GIFRecipe(input:url,start:start,length:length,maxEdge:gifCustom ? gifEdge : 0,fps:gifCustom ? gifFPS : 0,quarterTurns:quarterTurns,watermark:activeWatermark,crop:activeCrop,speed:speed)
 }
 var custom = false
 var edge = 0
 var fps = 0
 var hevc = true
 var useHEIC = false
 var customCoverURL: URL? = nil
 var customCoverImage: NSImage? = nil
 var previewingCustomCover = false
 var hasCustomCover: Bool { customCoverURL != nil }
 var mute = false
 var busy = false
 var canCancel = false
 @ObservationIgnored var activeTask: Task<Void, Never>?
 var status = "所有处理都在本机完成"
 var statusIsError = false
 var successToast: (message: String, revealURLs: [URL])? = nil
 @ObservationIgnored private var toastTask: Task<Void, Never>?
 var info = ""
 var thumbnails: [NSImage] = []
 var thumbnailStart=0.0
 var thumbnailSpan=3.0
 @ObservationIgnored private var thumbnailTask:Task<Void,Never>?
 @ObservationIgnored private let thumbnailLoader = ThumbnailLoader()
 var result: ConversionResult?
 let airDrop=LivePhotoAirDrop()
 var finishedStore = FinishedStore(root:FinishedPreferences.shared.directoryURL)
 var finishedItems: [FinishedItem] = []
 var finishedSelection = Set<UUID>()
 var sessionProcessedIDs = Set<UUID>()
 var sessionProcessedCount: Int { sessionProcessedIDs.count }
 var finishedFocus: UUID?
 var showFinished = false
 var showFinishedSettings = false
 var guideStep:Int?
 var guideOffered=false
 var finishedLoaded = false
 var finishedLoading = false
 var finishedStatus = ""
 var finishedStatusIsError = false

 func setStatus(_ message: String, isError: Bool = false) {
  status = message
  statusIsError = isError
 }

 func setFinishedStatus(_ message: String, isError: Bool = false) {
  finishedStatus = message
  finishedStatusIsError = isError
 }

 func cancelCurrentTask() {
  guard canCancel, let task = activeTask else { return }
  task.cancel()
 }

 func showSuccessToast(_ message: String, revealURLs: [URL] = []) {
  toastTask?.cancel()
  successToast = (message, revealURLs)
  toastTask = Task { [weak self] in
   try? await Task.sleep(nanoseconds: 2_800_000_000)
   guard !Task.isCancelled else { return }
   self?.successToast = nil
  }
 }

 func chooseCustomCover() {
  guard !busy else { return }
  Task { @MainActor in
   guard let chosen = await FilePanels.selectCoverImage() else { return }
   setCustomCover(chosen)
  }
 }

 func setCustomCover(_ url: URL) {
  let normalized = url.standardizedFileURL
  guard FileManager.default.isReadableFile(atPath: normalized.path),
        let preview = CustomCoverStill.loadPreviewImage(from: normalized) else {
   setStatus(L("无法读取自定义封面图片，请选择有效的 JPG、HEIC 或 PNG 图片"), isError: true)
   return
  }
  customCoverURL = normalized
  customCoverImage = preview
  previewingCustomCover = false
  invalidateCropResult()
 }

 func clearCustomCover() {
  customCoverURL = nil
  customCoverImage = nil
  previewingCustomCover = false
  invalidateCropResult()
 }

 func validateWatermarkForExport() -> Bool {
  guard !(watermarkEnabled && watermark.imageMode && !watermark.imageAvailable) else {
   setStatus(L("图片水印文件不可用，请重新选择图片"), isError: true)
   return false
  }
  if !gifMode, let coverURL = customCoverURL, !FileManager.default.isReadableFile(atPath: coverURL.path) {
   setStatus(L("自定义封面图片不可用，请重新选择图片"), isError: true)
   return false
  }
  return true
 }

 func currentPreparation()->LivePreparation? {
  guard let url else { return nil }
  return LivePreparation(input:url,start:start,length:length,cover:cover,custom:custom,edge:edge,fps:fps,hevc:hevc,mute:mute,turns:quarterTurns,watermark:activeWatermark,crop:activeCrop,speed:speed,useHEIC:useHEIC,customCoverURL:gifMode ? nil : customCoverURL)
 }

 var timelineSpan = 0.0
 var visibleStart = 0.0
 var visibleDuration: Double { timelineSpan == 0 ? duration : min(timelineSpan,duration) }
 func browseTimeline(to value:Double) {
  guard !busy,value.isFinite else { return }
  let offset=min(max(0,start-visibleStart),max(0,visibleDuration-length))
  visibleStart=min(max(0,value),max(0,duration-visibleDuration))
  start=min(max(0,visibleStart+offset),max(0,duration-length))
  seek()
 }
 func centerTimeline() { visibleStart = min(max(0,start + length/2 - visibleDuration/2),max(0,duration-visibleDuration)) }
 func handle(_ u: URL) { guard !busy else { return }; if u.isFileURL { load(u) } else if ["livephotostudio","livephotostudio-test"].contains(u.scheme ?? ""), let path=URLComponents(url:u,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="path"})?.value { gifMode=false;load(URL(fileURLWithPath:path)) } }
 var previewing = false
 var playheadTime: Double? = nil
 @ObservationIgnored private var boundaryObserver: Any?
 @ObservationIgnored private var periodicObserver: Any?
 @ObservationIgnored private var seekInFlight = false
 @ObservationIgnored private var pendingSeekTime: Double?

 func choose() {
  guard !busy else { return };busy=true
  ExportDiagnostics.begin("open")
  Task {
   let selected=await FilePanels.selectVideo()
   busy=false
   if let selected { load(selected) }
  }
 }

 static func validDisplaySize(_ size:CGSize)->Bool {
  size.width.isFinite && size.height.isFinite && size.width >= 1 && size.height >= 1 && size.width <= 65536 && size.height <= 65536
 }
 func load(_ u: URL) {
  guard !busy else { return }; busy = true; statusIsError = false
  Task {
   do {
    let a = AVURLAsset(url: u)
    let d = try await a.load(.duration).seconds
    guard d.isFinite, d > 0, let t = try await a.loadTracks(withMediaType: .video).first else { throw EngineError.noVideoTrack }
    let rawSize = try await t.load(.naturalSize); let transform = try await t.load(.preferredTransform); let bounds=CGRect(origin:.zero,size:rawSize).applying(transform); let size=CGSize(width:abs(bounds.width),height:abs(bounds.height)); let rate = try await t.load(.nominalFrameRate)
    let profile = await Transcode.detectColorProfile(for: t)
    guard Self.validDisplaySize(size) else { throw EngineError.cannotRead("视频尺寸或方向信息无效。") }
    sourceDisplaySize = size; sourceFPS = rate > 0 && rate.isFinite ? Double(rate) : 30; sourceIsHDR = profile.isHDR
    quarterTurns = 0; speed = 1; durationWasCustomized = false; lastGIFSize = nil; cropPreset = .original; cropRegion = .full; cropEditing=false; customCoverURL = nil; customCoverImage = nil; previewingCustomCover = false; url = u; duration = d; timelineSpan = d > 10 ? 10 : 0; visibleStart = 0; start = 0; length = min(3, d); cover = length / 2; result = nil; gifResult = nil
    player.replaceCurrentItem(with: AVPlayerItem(asset: a)); seek(immediate: true)
    let hdrTag = profile.isHDR ? " · HDR" : ""
    info = "\(Int(size.width)) × \(Int(size.height)) · \(String(format: "%.2f", rate)) fps\(hdrTag) · \(String(format: "%.1f", d)) 秒"
    setStatus("拖动蓝色选区定位片段，拖动白色标记选择封面")
    thumbnails=[];refreshThumbnails()
   } catch { setStatus(error.localizedDescription, isError: true) }
   busy = false
  }
 }
 func refreshThumbnails() {
  thumbnailTask?.cancel()
  guard let url else { return }
  let begin=visibleStart,span=visibleDuration,turns=quarterTurns
  thumbnailTask=Task {
   do {
    try await Task.sleep(nanoseconds:120_000_000)
    let images=try await thumbnailLoader.load(url:url,start:begin,span:span,quarterTurns:turns)
    try Task.checkCancellation()
    guard self.url == url, self.visibleStart == begin, self.visibleDuration == span, self.quarterTurns == turns else { return }
    thumbnails=images;thumbnailStart=begin;thumbnailSpan=span
   } catch { /* Cancelled or unavailable thumbnails do not block editing. */ }
  }
 }
 func rotate(_ delta: Int) {
  guard let url, !busy else { return }
  seek(immediate: true); busy = true
  let next = (quarterTurns + delta + 4) % 4
  Task {
   do {
    let asset = try await Rotation.asset(url:url,turns:next)
    player.replaceCurrentItem(with:AVPlayerItem(asset:asset))
    if cropPreset != .off {
     cropRegion=cropRegion.rotated(clockwise:delta)
     if abs(delta) % 2 == 1 { switch cropPreset {
     case .landscape43:cropPreset = .portrait34
     case .portrait34:cropPreset = .landscape43
     case .landscape32:cropPreset = .portrait23
     case .portrait23:cropPreset = .landscape32
     case .landscape169:cropPreset = .portrait916
     case .portrait916:cropPreset = .landscape169
     default:break
     } }
    }
    quarterTurns = next; result = nil; gifResult = nil; seek(immediate: true); refreshThumbnails()
    setStatus(activeCrop != nil ? "方向已更新 · 保留当前裁切范围" : activeWatermark != nil ? "方向已更新 · 文字水印将高质量重新编码" : next == 0 ? "已恢复原始方向 · 视频原画质" : "已旋转 \(next * 90)° · 原画质导出不重新编码、不加黑边")
   } catch { setStatus(error.localizedDescription, isError: true) }
   busy = false
  }
 }
 private var previewGeneration = UUID()
 private var playbackEndObserver:NSObjectProtocol?
 private func stopPreviewObservers() {
  if let boundaryObserver { player.removeTimeObserver(boundaryObserver);self.boundaryObserver=nil }
  if let periodicObserver { player.removeTimeObserver(periodicObserver);self.periodicObserver=nil }
  if let playbackEndObserver { NotificationCenter.default.removeObserver(playbackEndObserver);self.playbackEndObserver=nil }
 }
 func togglePreview() {
  guard url != nil,!busy else { return }
  if previewing {
   previewGeneration=UUID()
   previewing=false
   stopPreviewObservers()
   player.currentItem?.forwardPlaybackEndTime = .invalid
   player.pause()
   let current = player.currentTime().seconds
   playheadTime = current.isFinite ? current : nil
   return
  }
  let current=player.currentTime().seconds
  let resume=current.isFinite && current >= start && current < start + length - 1.0/60000 ? current : start
  preview(from:resume)
 }
 func preview() {
  guard url != nil,!busy else { return }
  if previewing { seek(immediate: true);return }
  preview(from:start)
 }
 private func preview(from position:Double) {
  guard url != nil,!busy else { return }
  stopPreviewObservers()
  let generation=UUID();previewGeneration=generation
  previewing=true
  playheadTime=position
  player.isMuted=gifMode || mute
  player.currentItem?.audioTimePitchAlgorithm = .spectral
  player.currentItem?.forwardPlaybackEndTime=CMTime(seconds:start+length,preferredTimescale:60000)
  playbackEndObserver=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:player.currentItem,queue:.main) { [weak self] _ in
   Task { @MainActor in guard let self,self.previewGeneration == generation else { return };self.seek(immediate: true) }
  }
  boundaryObserver=player.addBoundaryTimeObserver(forTimes:[NSValue(time:CMTime(seconds:start+length,preferredTimescale:60000))],queue:.main) { [weak self] in
   Task { @MainActor in guard let self,self.previewGeneration == generation else { return };self.seek(immediate: true) }
  }
  periodicObserver=player.addPeriodicTimeObserver(forInterval:CMTime(seconds:1.0/30.0,preferredTimescale:600),queue:.main) { [weak self] time in
   Task { @MainActor in
    guard let self, self.previewing, self.previewGeneration == generation else { return }
    let s = time.seconds
    if s.isFinite { self.playheadTime = min(max(self.start, s), self.start + self.length) }
   }
  }
  player.seek(to:CMTime(seconds:position,preferredTimescale:60000),toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] finished in
   Task { @MainActor in
    guard let self,finished,self.previewing,self.previewGeneration == generation else { return }
    self.player.playImmediately(atRate:Float(self.speed))
   }
  }
 }
 func seek(to position:Double? = nil, immediate: Bool = false) {
  previewGeneration=UUID();previewing=false;playheadTime=nil
  stopPreviewObservers()
  player.pause()
  player.currentItem?.forwardPlaybackEndTime = .invalid
  let time=max(0,min(position ?? start+cover,max(0,duration-1.0/60000)))
  if immediate || !seekInFlight {
   performSeek(to: time)
  } else {
   // Coalesce high-frequency scrub drags so 4K/8K seeks never queue up.
   pendingSeekTime = time
  }
 }
 private func performSeek(to time: Double) {
  seekInFlight = true
  pendingSeekTime = nil
  player.seek(to:CMTime(seconds:time,preferredTimescale:60000),toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] _ in
   Task { @MainActor in
    guard let self else { return }
    if let next = self.pendingSeekTime {
     self.performSeek(to: next)
    } else {
     self.seekInFlight = false
    }
   }
  }
 }
 func nudgeCover(by delta: Double) {
  guard url != nil, !busy, delta.isFinite else { return }
  cover = min(max(0, cover + delta), max(0, length - 1.0/60000))
  seek()
 }
 func trimStart(to position:Double) {
  guard !busy,position.isFinite else { return }
  durationWasCustomized = true
  let end=start+length,absoluteCover=start+cover
  start=min(max(0,position),end-min(0.2,duration));length=end-start
  cover=min(max(0,absoluteCover-start),max(0,length-1.0/60000))
  seek(to:start)
 }
 func trimEnd(to position:Double) {
  guard !busy,position.isFinite else { return }
  durationWasCustomized = true
  length=min(duration-start,max(min(0.2,duration),position-start))
  cover=min(cover,max(0,length-1.0/60000))
  seek(to:start+length-1.0/60000)
 }
 func setSpeed(_ value:Double) {
  guard !busy,MediaTiming.speeds.contains(value) else { return }
  speed=value
  if !durationWasCustomized { resetOutputDuration() }
  else { seek(immediate: true);invalidateCropResult() }
 }
 func resetOutputDuration() {
  guard !busy else { return }
  durationWasCustomized=false
  length=min(3*speed,duration)
  start=min(start,max(0,duration-length));cover=length/2
  if length > visibleDuration { timelineSpan=[10.0,30.0,60.0].first(where:{$0 >= length}) ?? 0 }
  centerTimeline();seek(immediate: true);invalidateCropResult()
 }
 func export() {
  guard !busy else { return }
  if gifMode { exportGIF();return }
  guard validateWatermarkForExport() else { return }
  ExportDiagnostics.begin("live")
  guard let url,let recipe=currentPreparation() else { ExportDiagnostics.record("live.noInput");return }
  ExportDiagnostics.record("live.settings.ready")
  busy=true;canCancel=false
  activeTask=Task {
   defer { busy=false;canCancel=false;activeTask=nil }
   guard let root=await FilePanels.selectExportDirectory() else { setStatus("");return }
   ExportDiagnostics.record("live.playback.stop")
   seek(immediate: true)
   result=nil;setStatus("正在生成实况照片…");canCancel=true
   let dir=LivePreparation.temporaryDirectory()
   defer { try? FileManager.default.removeItem(at:dir) }
   let name=String(url.deletingPathExtension().lastPathComponent.prefix(60))+"-实况-"+String(UUID().uuidString.prefix(8))
   do {
    ExportDiagnostics.record("live.generate")
    let r=try await recipe.generate(in:dir)
    try Task.checkCancellation()
    ExportDiagnostics.record("live.publish")
    let published = try ExportFiles.publish(r,into:root,name:name)
    result=published
    setStatus("已导出 · \(String(format:"%.2f",r.clipDuration)) 秒 · "+(r.videoWasCopied ? "视频未经重新编码" : "已按设置重新编码"))
    showSuccessToast(L("已导出实况照片"), revealURLs: [published.imageURL, published.movURL])
    ExportDiagnostics.record("live.completed")
   } catch is CancellationError {
    setStatus("已取消导出")
   } catch {
    setStatus(error.localizedDescription, isError: true)
    ExportDiagnostics.record("live.failed domain=\((error as NSError).domain) code=\((error as NSError).code)")
   }
  }
 }
 func exportGIF() {
  guard !busy,let url else { return }
  guard validateWatermarkForExport() else { return }
  let begin=start,duration=length,edge=gifCustom ? gifEdge : 0,rate=gifCustom ? gifFPS : 0,turns=quarterTurns,mark=activeWatermark,crop=activeCrop,playbackSpeed=speed
  ExportDiagnostics.begin("gif");busy=true;canCancel=false
  activeTask=Task {
   defer { busy=false;canCancel=false;activeTask=nil }
   guard let target=await FilePanels.selectGIFDestination(name:url.deletingPathExtension().lastPathComponent+".gif") else { setStatus("");return }
   ExportDiagnostics.record("gif.playback.stop")
   seek(immediate: true)
   gifResult=nil;result=nil;setStatus("正在生成 GIF…");canCancel=true
   do {
    ExportDiagnostics.record("gif.generate")
    try await GIFExporter.run(input:url,output:target,start:begin,length:duration,maxEdge:edge,fps:rate,quarterTurns:turns,watermark:mark,crop:crop,speed:playbackSpeed) { done,total in
     if done == 1 || done == total || done % 5 == 0 {
      Task { @MainActor in self.setStatus("正在生成 GIF · \(done)/\(total) 帧") }
     }
    }
    gifResult=target;setStatus("GIF 已导出 · \(String(format:"%.2f",duration/playbackSpeed)) 秒");showSuccessToast(L("GIF 已导出"), revealURLs: [target]);ExportDiagnostics.record("gif.completed")
   } catch is CancellationError {
    setStatus("已取消导出")
   } catch {
    setStatus(error.localizedDescription, isError: true)
    ExportDiagnostics.record("gif.failed domain=\((error as NSError).domain) code=\((error as NSError).code)")
   }
  }
 }
 func sendAirDrop() {
  if gifMode { sendGIF();return }
  guard !busy,let recipe=currentPreparation() else { return }
  guard validateWatermarkForExport() else { return }
  busy=true;canCancel=true;seek(immediate: true);setStatus("正在生成当前选区并准备隔空投送…")
  let dir=LivePreparation.temporaryDirectory()
  activeTask=Task {
   defer { try? FileManager.default.removeItem(at:dir);activeTask=nil }
   do {
    let pair=try await recipe.generate(in:dir)
    try Task.checkCancellation()
    canCancel=false
    try await airDrop.send(pair) { [weak self] message in
     let isErr = !message.isEmpty && !message.contains("取消")
     self?.setStatus(message, isError: isErr);self?.busy=false
    }
    setStatus("请在隔空投送窗口选择你的 iPhone")
   } catch is CancellationError {
    setStatus("已取消隔空投送");busy=false;canCancel=false
   } catch {
    setStatus(error.localizedDescription, isError: true);busy=false;canCancel=false
   }
  }
 }
 func savePhotos() {
  if gifMode { saveGIFPhotos();return }
  guard !busy,let recipe=currentPreparation() else { return }
  guard validateWatermarkForExport() else { return }
  busy=true;canCancel=true;seek(immediate: true);setStatus("正在准备添加当前选区到照片…")
  let dir=LivePreparation.temporaryDirectory()
  activeTask=Task {
   defer { try? FileManager.default.removeItem(at:dir);busy=false;canCancel=false;activeTask=nil }
   let auth=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
   guard auth == .authorized || auth == .limited else { setStatus("请在系统设置中允许添加照片。", isError: true);return }
   do {
    let pair=try await recipe.generate(in:dir)
    try Task.checkCancellation()
    canCancel=false
    try await PHPhotoLibrary.shared().performChanges {
     let request=PHAssetCreationRequest.forAsset()
     request.addResource(with:.photo,fileURL:pair.imageURL,options:nil)
     request.addResource(with:.pairedVideo,fileURL:pair.movURL,options:nil)
    }
    setStatus("当前选区已添加到「照片」")
    showSuccessToast(L("已添加到「照片」"))
   } catch is CancellationError {
    setStatus("已取消导出")
   } catch {
    setStatus(error.localizedDescription, isError: true)
   }
  }
 }

 func generateGIF(in directory:URL) async throws -> URL {
  guard let url else { throw EngineError.noVideoTrack }
  try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
  let output=directory.appendingPathComponent(url.deletingPathExtension().lastPathComponent+".gif")
  try await GIFExporter.run(input:url,output:output,start:start,length:length,maxEdge:gifCustom ? gifEdge : 0,fps:gifCustom ? gifFPS : 0,quarterTurns:quarterTurns,watermark:activeWatermark,crop:activeCrop,speed:speed) { done, total in
   if done == 1 || done == total || done % 5 == 0 {
    Task { @MainActor in self.setStatus("正在生成 GIF · \(done)/\(total) 帧") }
   }
  }
  return output
 }
 func sendGIF() {
  guard !busy,url != nil else { return }
  guard validateWatermarkForExport() else { return }
  busy=true;canCancel=true;seek(immediate: true);setStatus("正在准备 GIF 隔空投送…")
  let dir=LivePreparation.temporaryDirectory()
  activeTask=Task {
   defer { try? FileManager.default.removeItem(at:dir);activeTask=nil }
   do {
    let file=try await generateGIF(in:dir)
    try Task.checkCancellation()
    canCancel=false
    try airDrop.sendFile(file) { [weak self] message in
     let isErr = !message.isEmpty && !message.contains("取消")
     self?.setStatus(message, isError: isErr);self?.busy=false
    }
    setStatus("请在隔空投送窗口选择接收设备")
   } catch is CancellationError {
    setStatus("已取消隔空投送");busy=false;canCancel=false
   } catch {
    setStatus(error.localizedDescription, isError: true);busy=false;canCancel=false
   }
  }
 }
 func saveGIFPhotos() {
  guard !busy,url != nil else { return }
  guard validateWatermarkForExport() else { return }
  busy=true;canCancel=true;seek(immediate: true);setStatus("正在添加 GIF 到照片…")
  let dir=LivePreparation.temporaryDirectory()
  activeTask=Task {
   defer { try? FileManager.default.removeItem(at:dir);busy=false;canCancel=false;activeTask=nil }
   let auth=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
   guard auth == .authorized || auth == .limited else { setStatus("请在系统设置中允许添加照片。", isError: true);return }
   do {
    let file=try await generateGIF(in:dir)
    try Task.checkCancellation()
    canCancel=false
    try await PHPhotoLibrary.shared().performChanges {
     let request=PHAssetCreationRequest.forAsset()
     request.addResource(with:.photo,fileURL:file,options:nil)
    }
    setStatus("GIF 已添加到「照片」")
   } catch is CancellationError {
    setStatus("已取消导出")
   } catch {
    setStatus(error.localizedDescription, isError: true)
   }
  }
 }
}

final class Delegate: NSObject, NSApplicationDelegate {
 private var keyMonitor: Any?
 func applicationDidFinishLaunching(_ notification:Notification) {
  ExportDiagnostics.install()
  AppPreferences.shared.applyAppearance()
  AppMenuController.shared.pruneMenus()
  keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
   Self.handleEditorKey(event) ? nil : event
  }
 }
 func applicationDidBecomeActive(_ notification:Notification) { AppMenuController.shared.pruneMenus() }
 func application(_ application: NSApplication, open urls: [URL]) { if let u = urls.first { Task { @MainActor in Model.shared.handle(u); NSApp.activate(ignoringOtherApps: true) } } }
 func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

 @MainActor private static func handleEditorKey(_ event: NSEvent) -> Bool {
  let model = Model.shared
  guard model.url != nil, !model.busy, model.guideStep == nil,
        !model.showFinished, !model.showFinishedSettings,
        let keyWindow = NSApp.keyWindow,
        keyWindow.identifier?.rawValue == "main",
        keyWindow.attachedSheet == nil else { return false }
  if let responder = keyWindow.firstResponder,
     responder is NSTextView || responder is NSTextField { return false }
  let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
  switch event.keyCode {
  case 49 where modifiers.isEmpty: // Space
   model.togglePreview()
   return true
  case 123 where modifiers.isEmpty || modifiers == .shift: // Left arrow
   let step = modifiers.contains(.shift) ? 0.5 : (1.0 / max(1, min(60, model.sourceFPS)))
   model.nudgeCover(by: -step)
   return true
  case 124 where modifiers.isEmpty || modifiers == .shift: // Right arrow
   let step = modifiers.contains(.shift) ? 0.5 : (1.0 / max(1, min(60, model.sourceFPS)))
   model.nudgeCover(by: step)
   return true
  default:
   return false
  }
 }
}

@main struct LivePhotoStudioApp: App {
 @NSApplicationDelegateAdaptor(Delegate.self) var delegate
 var body: some Scene {
  Window(L("实况工坊"), id:"main") {
   ContentView(model: Model.shared).id(AppPreferences.shared.language.rawValue)
    .environment(\.locale, AppPreferences.shared.locale)
  }.defaultSize(width:1180,height:780).windowResizability(.contentMinSize).commands { AppCommands() }
 }
}

struct ContentView: View {
 @Bindable var model: Model
 @State private var videoDropTargeted=false
 var body: some View {
  HStack(spacing:0) {
   VStack(alignment:.leading,spacing:16) {
    if model.url != nil { editor }
    else {
     WelcomeView(model:model,dropTargeted:videoDropTargeted)
    }
   }.padding(.leading,20).padding(.vertical,20).frame(maxWidth:.infinity,maxHeight:.infinity).guideTarget(.importVideo)
   rightPanel
  }.background(Color.primary.opacity(0.045)).background(Color(nsColor:.windowBackgroundColor))
   // Keep the inspector and delivery actions in a single, stable layout. The
   // window cannot be shrunk into a state where controls overlap or compress.
   .frame(minWidth:1180,minHeight:740)
   .accessibilityHidden(model.guideStep != nil)
   .task {
    await model.loadFinished()
    if !model.guideOffered { model.guideOffered=true;if !UserDefaults.standard.bool(forKey:"guide.batch.v1") { model.startGuide() } }
   }
   .overlayPreferenceValue(GuideTargetPreferenceKey.self) { anchors in
    if model.guideStep != nil { GuideOverlay(model:model,anchors:anchors) }
   }
   .sheet(isPresented:$model.showFinished) { FinishedView(model:model) }
   .sheet(isPresented:$model.showFinishedSettings) { FinishedSettingsView(model:model) }
   .onOpenURL { model.handle($0) }
   .onChange(of:model.mute) { _,_ in model.player.isMuted=model.gifMode || model.mute }
   .onChange(of:model.gifMode) { _,_ in model.player.isMuted=model.gifMode || model.mute }
   .onChange(of:model.cropRegion) { _,_ in model.invalidateCropResult() }
   .onChange(of:model.visibleStart) { _,_ in model.refreshThumbnails() }
   .onChange(of:model.timelineSpan) { _,_ in model.refreshThumbnails() }
   .onChange(of:model.watermarkEnabled) { _,_ in model.watermarkChanged();model.rememberWatermark() }
   .onChange(of:model.watermark.text) { _,_ in model.watermarkChanged();model.rememberWatermark() }
   .onChange(of:model.watermark.imageMode) { _,_ in model.watermarkChanged();model.rememberWatermark() }
   .onChange(of:model.watermark.imagePath) { _,_ in model.watermarkChanged();model.rememberWatermark() }
   .onChange(of:model.watermark.position) { _,position in if position == 5 { model.cropEditing=false };model.watermarkChanged();model.rememberWatermark() }
   .onChange(of:model.watermark.scale) { _,_ in model.watermarkChanged();model.rememberWatermark() }
   .onChange(of:model.watermark.opacity) { _,_ in model.watermarkChanged();model.rememberWatermark() }
   .onDrop(of:[.fileURL],isTargeted:$videoDropTargeted) { providers in guard !model.busy,let p=providers.first else { return false }; _=p.loadObject(ofClass:URL.self) { u,_ in if let u { Task { @MainActor in model.load(u) } } }; return true }
 }
 var rightPanel:some View {
  VStack(spacing:0) {
   ScrollView(.vertical) {
    settings
     .padding(.horizontal,20)
     .padding(.top,12)
     .padding(.bottom,10)
   }
   .scrollBounceBehavior(.basedOnSize)
   .scrollIndicators(.automatic)
   .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
   actions.padding(.horizontal,20).padding(.top,8).padding(.bottom,12)
  }
  .frame(width:380)
  .frame(maxHeight:.infinity,alignment:.bottom)
 }
 var actions:some View { FinishedActions(model:model) }

 var editor: some View {
  VStack(spacing:12) {
   CropVideoCanvas(model:model).frame(maxWidth:.infinity,maxHeight:.infinity).background(.black).clipShape(RoundedRectangle(cornerRadius:10))

   HStack(spacing:8) {
    Text(model.url?.lastPathComponent ?? "").font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle).help(model.url?.lastPathComponent ?? "")
    Button(L("更换")) { model.choose() }
     .buttonStyle(.bordered)
     .controlSize(.mini)
     .disabled(model.busy)
     .accessibilityLabel(L("更换视频"))
     .help(L("更换视频 (⌘O)"))
    Spacer(minLength:0)
    Text(L(model.info)).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
   }

   Timeline(model:model).frame(height:model.visibleDuration < model.duration ? 92 : 64).disabled(model.busy)
   HStack(spacing:8) {
    timelineRange
     .fixedSize(horizontal:true,vertical:false)
    Spacer(minLength:8)
    timelineSelectionInfo
     .fixedSize(horizontal:true,vertical:false)
    timelineActions
     .fixedSize(horizontal:true,vertical:false)
   }.frame(maxWidth:.infinity,alignment:.leading).disabled(model.busy)
  }
 }
 var timelineRange:some View {
  Picker(L("显示范围"),selection:$model.timelineSpan) { Text(L("全片")).tag(0.0); Text(L("10 秒")).tag(10.0); Text(L("30 秒")).tag(30.0); Text(L("60 秒")).tag(60.0) }.labelsHidden().frame(width:82).help(L("时间轴显示范围")).onChange(of:model.timelineSpan) { _,_ in model.centerTimeline() }
 }
 var timelineSelectionInfo:some View {
  let end=model.start+model.length
  let rangeValue=String(format:"起点 %.2f 秒，终点 %.2f 秒，长度 %.2f 秒",model.start,end,model.length)
  return Label { HStack(spacing:4) { Text(L("选区")); Text("\(model.start,specifier:"%.2f")–\(end,specifier:"%.2f") s").monospacedDigit(); Text("·").foregroundStyle(.secondary); Text(L("时长")); Text("\(model.length,specifier:"%.2f") s").monospacedDigit() } } icon: { Image(systemName:"clock") }.font(.caption).accessibilityLabel(L("选区时间范围")).accessibilityValue(L(rangeValue))
 }
 var timelineActions:some View {
  Button(L("重置为 3 秒"),systemImage:"arrow.counterclockwise") { model.resetOutputDuration() }.controlSize(.small).help(L("将输出时长恢复为 3 秒；素材不足时使用可用长度。拖动选区两端可自定时长。"))
 }
 var settings: some View { EditorInspector(model:model) }
}

struct Timeline: View {
 @Bindable var model: Model
 @State private var moveDragStart: Double?
 @State private var leftTrimOrigin: Double?
 @State private var rightTrimStartLength: Double?
 @State private var coverDragStart: Double?
 private enum DragIndicator {
  case left(Double), right(Double), move(Double), cover(Double)
  var seconds: Double {
   switch self {
   case .left(let t), .right(let t), .move(let t), .cover(let t): return t
   }
  }
 }
 @State private var activeDrag: DragIndicator?
 var body: some View {
  GeometryReader { g in
   let w=g.size.width, span=model.visibleDuration, origin=model.visibleStart
   let x=w*(model.start-origin)/span, selectedWidth=w*model.length/span
   let coverDisabled = model.hasCustomCover && !model.gifMode
   VStack(spacing:8) {
    ZStack(alignment:.leading) {
     HStack(spacing:0) { ForEach(Array(model.thumbnails.enumerated()),id:\.offset) { _,img in Image(nsImage:img).resizable().scaledToFill().frame(width:w*model.thumbnailSpan/span/CGFloat(max(1,model.thumbnails.count)),height:54).clipped() } }.frame(width:w*model.thumbnailSpan/span,alignment:.leading).offset(x:w*(model.thumbnailStart-origin)/span).frame(width:w,height:54,alignment:.leading).clipped()
     Color.black.opacity(0.35).frame(width:w,height:54).allowsHitTesting(false)
     RoundedRectangle(cornerRadius:5).fill(Color.accentColor.opacity(0.14)).overlay(RoundedRectangle(cornerRadius:5).stroke(Color.accentColor,lineWidth:3)).frame(width:max(3,selectedWidth),height:58).offset(x:x)
      .hoverCursor(.openHand, enabled: !model.busy)
      .gesture(DragGesture().onChanged { v in if moveDragStart==nil { moveDragStart=model.start }; model.start=min(max(0,(moveDragStart ?? 0)+v.translation.width/w*span),model.duration-model.length); activeDrag = .move(model.start); model.seek() }.onEnded { _ in moveDragStart=nil; activeDrag=nil; model.centerTimeline() })
     handle.frame(width:10,height:58).offset(x:x-5)
      .hoverCursor(.resizeLeftRight, enabled: !model.busy)
      .gesture(DragGesture().onChanged { v in if leftTrimOrigin==nil { leftTrimOrigin=model.start }; model.trimStart(to:(leftTrimOrigin ?? 0)+v.translation.width/w*span); activeDrag = .left(model.start) }.onEnded { _ in leftTrimOrigin=nil; activeDrag=nil })
     handle.frame(width:10,height:58).offset(x:x+selectedWidth-5)
      .hoverCursor(.resizeLeftRight, enabled: !model.busy)
      .gesture(DragGesture().onChanged { v in if rightTrimStartLength==nil { rightTrimStartLength=model.length }; model.trimEnd(to:model.start+(rightTrimStartLength ?? 0)+v.translation.width/w*span); activeDrag = .right(model.start+model.length) }.onEnded { _ in rightTrimStartLength=nil; activeDrag=nil })
     if let playhead = model.playheadTime, playhead.isFinite {
      Rectangle()
       .fill(Color.yellow)
       .frame(width:2,height:58)
       .shadow(color:.black.opacity(0.6),radius:1)
       .offset(x:w*(playhead-origin)/span-1)
       .allowsHitTesting(false)
     }
     Rectangle().fill(.white).frame(width:3,height:64).overlay(Image(systemName:"diamond.fill").font(.system(size:9)).foregroundStyle(.white).offset(y:-29)).frame(width:14).contentShape(Rectangle()).offset(x:w*(model.start+model.cover-origin)/span-7)
      .opacity(coverDisabled ? 0.28 : 1)
      .help(L(coverDisabled ? "已启用外部封面图片" : "拖动调整实况封面帧"))
      .hoverCursor(.openHand, enabled: !model.busy && !coverDisabled)
      .gesture(DragGesture().onChanged { v in guard !coverDisabled else { return }; if coverDragStart==nil { coverDragStart=model.cover };model.cover=min(max(0,(coverDragStart ?? 0)+v.translation.width/w*span),max(0,model.length-1.0/60000)); activeDrag = .cover(model.start+model.cover); model.seek() }.onEnded { _ in coverDragStart=nil; activeDrag=nil })
    }.frame(width:w,height:64).clipped()
    .overlay(alignment:.topLeading) {
     if let drag = activeDrag {
      let anchorX = min(max(32, w * (drag.seconds - origin) / span), max(32, w - 32))
      Text(String(format: "%.2f s", drag.seconds))
       .font(.caption2.weight(.semibold).monospacedDigit())
       .foregroundStyle(.white)
       .padding(.horizontal, 7)
       .padding(.vertical, 3)
       .background(.black.opacity(0.78), in: Capsule())
       .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.5))
       .offset(x: anchorX - 28, y: -26)
       .allowsHitTesting(false)
     }
    }
    if model.visibleDuration < model.duration {
     TimelineNavigator(model:model).frame(height:20).disabled(model.busy)
    }
   }
  }.accessibilityElement(children:.ignore).accessibilityLabel(L("视频选区")).accessibilityValue(L("起点 \(model.start) 秒，长度 \(model.length) 秒")).accessibilityAdjustableAction { direction in switch direction { case .increment:model.start=min(model.duration-model.length,model.start+0.1);case .decrement:model.start=max(0,model.start-0.1);@unknown default:break };model.centerTimeline();model.seek() }
 }
 var handle:some View { RoundedRectangle(cornerRadius:3).fill(.blue).overlay(Capsule().fill(.white).frame(width:2,height:18)) }
}

struct TimelineNavigator: View {
 @Bindable var model: Model
 private let handleRadius:CGFloat=6
 var body: some View {
  let maxStart=max(0,model.duration-model.visibleDuration)
  let visibleEnd=model.visibleStart+model.visibleDuration
  let rangeText=String(format:"%.1f–%.1f s",model.visibleStart,visibleEnd)
  let rangeValue=String(format:"可视范围 %.1f–%.1f 秒",model.visibleStart,visibleEnd)
  HStack(spacing:10) {
   GeometryReader { g in
    let trackWidth=max(1,g.size.width)
    let fraction=maxStart > 0 ? min(max(model.visibleStart/maxStart,0),1) : 0
    let thumbX=min(max(handleRadius,trackWidth*fraction),max(handleRadius,trackWidth-handleRadius))
    ZStack(alignment:.leading) {
     Capsule().fill(Color.secondary.opacity(0.22)).frame(width:trackWidth,height:4)
     Capsule().fill(Color.accentColor.opacity(0.7)).frame(width:max(4,trackWidth*fraction),height:4)
     Circle().fill(Color.accentColor).frame(width:handleRadius*2,height:handleRadius*2).shadow(color:.black.opacity(0.18),radius:2,y:1).offset(x:thumbX-handleRadius)
    }
    .frame(maxWidth:.infinity,maxHeight:.infinity)
    .contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance:0).onChanged { value in
     let position=min(max(value.location.x,0),trackWidth)
     model.browseTimeline(to:position/trackWidth*maxStart)
    })
   }
   Text(rangeText)
    .font(.caption2.monospacedDigit())
    .foregroundStyle(.secondary)
    .fixedSize()
  }
  .accessibilityElement(children:.ignore)
  .accessibilityLabel(L("时间定位"))
  .accessibilityValue(L(rangeValue))
  .accessibilityAdjustableAction { direction in
   let step=max(0.1,min(model.visibleDuration/2,maxStart/20))
   switch direction {
   case .increment:model.browseTimeline(to:min(maxStart,model.visibleStart+step))
   case .decrement:model.browseTimeline(to:max(0,model.visibleStart-step))
   @unknown default:break
   }
  }
 }
}

struct NativePlayer: NSViewRepresentable {
 let player:AVPlayer
 func makeNSView(context:Context)->AVPlayerView { let v=AVPlayerView();v.player=player;v.controlsStyle = .none;v.videoGravity = .resizeAspect;return v }
 func updateNSView(_ view:AVPlayerView,context:Context) { if view.player !== player { view.player=player } }
}
