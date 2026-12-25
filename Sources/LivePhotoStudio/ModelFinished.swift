import AppKit
import Photos

extension Model {
 var selectedFinished:[FinishedItem] { finishedItems.filter { finishedSelection.contains($0.id) } }
 var unavailableFinishedIDs: Set<UUID> { Set(finishedItems.filter { !$0.isAvailable }.map(\.id)) }
 var finishedTotalBytes: Int64 { finishedItems.reduce(0) { $0 + $1.byteCount } }

 func loadFinished() async {
  guard !finishedLoading, !finishedLoaded else { return }
  finishedLoading=true
  defer { finishedLoading=false }
  do {
   finishedItems=try await finishedStore.load()
   // Existing results are available for browsing after launch, but selecting
   // them for delivery is an explicit action in this session. Newly processed
   // results still accumulate through processCurrent(); refresh keeps selections.
   finishedSelection.removeAll()
   sessionProcessedIDs.removeAll()
   finishedFocus=finishedItems.first?.id;finishedLoaded=true
   if await finishedStore.loadWarningCount > 0 { setFinishedStatus("部分处理结果无法读取，可在列表中移除。", isError: true) }
  } catch { setFinishedStatus(error.localizedDescription, isError: true) }
 }
 func refreshFinished() async {
  do {
   finishedItems=try await finishedStore.load()
   finishedSelection.formIntersection(Set(finishedItems.filter(\.isAvailable).map(\.id)))
   sessionProcessedIDs.formIntersection(Set(finishedItems.filter(\.isAvailable).map(\.id)))
   if !finishedItems.contains(where:{$0.id == finishedFocus}) { finishedFocus=finishedItems.first?.id }
  } catch { setFinishedStatus(error.localizedDescription, isError: true) }
 }
 func processCurrent() {
  guard !busy,finishedLoaded,let source=url,let recipe=currentPreparation() else { return }
  guard validateWatermarkForExport() else { return }
  // Freeze every option before starting work; later edits cannot alter a finished item.
  let isGIF=gifMode,begin=start,clipLength=length,title=source.lastPathComponent
  let outputEdge=gifCustom ? gifEdge : 0,outputFPS=gifCustom ? gifFPS : 0
  let turns=quarterTurns,mark=activeWatermark,crop=activeCrop,playbackSpeed=speed,gifRecipe=currentGIFRecipe
  busy=true;canCancel=true;seek(immediate: true);setStatus("正在处理…");setFinishedStatus("")
  let directory=LivePreparation.temporaryDirectory()
  activeTask=Task {
   defer { try? FileManager.default.removeItem(at:directory);busy=false;canCancel=false;activeTask=nil }
   do {
    let item:FinishedItem
    if isGIF {
     try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
     let file=directory.appendingPathComponent("Animation.gif")
     try await GIFExporter.run(input:source,output:file,start:begin,length:clipLength,maxEdge:outputEdge,fps:outputFPS,quarterTurns:turns,watermark:mark,crop:crop,speed:playbackSpeed) { done, total in
      if done == 1 || done == total || done % 5 == 0 {
       Task { @MainActor in self.setStatus("正在生成 GIF · \(done)/\(total) 帧") }
      }
     }
     try Task.checkCancellation()
     item=try await finishedStore.addGIF(file,title:title,start:begin,duration:max(0.02,(clipLength/playbackSpeed*100).rounded()/100),sourceDuration:clipLength)
     if let gifRecipe { lastGIFSize=(gifRecipe,item.byteCount) }
    } else {
     let pair=try await recipe.generate(in:directory)
     try Task.checkCancellation()
     item=try await finishedStore.addLive(pair,title:title,start:begin,duration:pair.clipDuration,sourceDuration:clipLength)
    }
    finishedItems.insert(item,at:0);finishedSelection.insert(item.id);sessionProcessedIDs.insert(item.id);finishedFocus=item.id
    setStatus("已完成处理");setFinishedStatus("")
    showSuccessToast(L("已添加到「已处理」"))
   } catch is CancellationError {
    setStatus("已取消");setFinishedStatus("已取消")
   } catch {
    setStatus(error.localizedDescription, isError: true);setFinishedStatus(error.localizedDescription, isError: true)
   }
  }
 }
 func checkedFinished(_ ids:Set<UUID>) async throws -> [FinishedItem] {
  let items=try await finishedStore.validate(ids:ids)
  guard !items.isEmpty,items.allSatisfy(\.isAvailable) else {
   for item in items where !item.isAvailable { if let index=finishedItems.firstIndex(where:{$0.id == item.id}) { finishedItems[index]=item } }
   sessionProcessedIDs.formIntersection(Set(finishedItems.filter(\.isAvailable).map(\.id)))
   throw EngineError.cannotRead("处理结果文件不存在或无法读取。")
  }
  return items
 }
 func completedFinished(_ ids:Set<UUID>,delete:Bool,message:String) async {
  let baseMessage=message.trimmingCharacters(in:.whitespacesAndNewlines)
  setStatus(baseMessage);setFinishedStatus(baseMessage)
  guard delete else { return }
  do {
   try await finishedStore.remove(ids:ids)
   await refreshFinished()
   let cleanupMessage=baseMessage.isEmpty ? "已移到废纸篓" : baseMessage+" · 已移到废纸篓"
   setStatus(cleanupMessage);setFinishedStatus(cleanupMessage)
  } catch {
   let cleanupMessage=baseMessage.isEmpty ? "处理结果清理未完成："+error.localizedDescription : baseMessage+" · 处理结果清理未完成："+error.localizedDescription
   setStatus(cleanupMessage, isError: true);setFinishedStatus(cleanupMessage, isError: true);await refreshFinished()
  }
 }
 func saveFinishedPhotos() {
  let ids=Set(selectedFinished.map(\.id));guard !busy,!ids.isEmpty else { return }
  let shouldDelete=FinishedPreferences.shared.deleteAfterPhotos
  busy=true;canCancel=true;seek(immediate: true);setStatus("正在添加处理结果到照片…");setFinishedStatus(status)
  activeTask=Task {
   defer { busy=false;canCancel=false;activeTask=nil }
   do {
    let items=try await checkedFinished(ids),root=finishedStore.root
    try Task.checkCancellation()
    let auth=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
    guard auth == .authorized || auth == .limited else { throw EngineError.cannotWrite("请在系统设置中允许添加照片。") }
    canCancel=false
    try await PHPhotoLibrary.shared().performChanges {
     for item in items {
      let request=PHAssetCreationRequest.forAsset()
      if item.kind == .livePhoto {
       request.addResource(with:.photo,fileURL:item.imageURL(in:root),options:nil)
       request.addResource(with:.pairedVideo,fileURL:item.movURL(in:root),options:nil)
      } else { request.addResource(with:.photo,fileURL:item.gifURL(in:root),options:nil) }
     }
    }
    await completedFinished(ids,delete:shouldDelete,message:"已添加 \(items.count) 项到照片")
   } catch is CancellationError {
    setStatus("已取消");setFinishedStatus("已取消")
   } catch {
    setStatus(error.localizedDescription, isError: true);setFinishedStatus(error.localizedDescription, isError: true)
   }
  }
 }
 func sendFinished() {
  let ids=Set(selectedFinished.map(\.id));guard !busy,!ids.isEmpty else { return }
  let shouldDelete=FinishedPreferences.shared.deleteAfterAirDrop
  busy=true;canCancel=true;seek(immediate: true);setStatus("正在准备批量隔空投送…");setFinishedStatus(status)
  activeTask=Task {
   defer { activeTask=nil }
   do {
    let items=try await checkedFinished(ids),root=finishedStore.root
    try Task.checkCancellation()
    let assets:[AirDropAsset]=items.map { item in
     if let pair=item.conversionResult(in:root) { return .livePhoto(pair) }
     return .file(item.gifURL(in:root))
    }
    canCancel=false
    try await airDrop.sendBatch(assets) { [weak self] message,completed in
     guard let self else { return }
     Task { @MainActor in
      await self.finishAirDrop(ids,windowClosed:completed,delete:shouldDelete,message:message)
     }
    }
    setStatus("请在隔空投送窗口选择接收设备");setFinishedStatus(status)
   } catch is CancellationError {
    setStatus("已取消隔空投送");setFinishedStatus("已取消隔空投送");busy=false;canCancel=false
   } catch {
    setStatus(error.localizedDescription, isError: true);setFinishedStatus(error.localizedDescription, isError: true);busy=false;canCancel=false
   }
  }
 }
 /// AirDrop can call didShareItems even when its chooser was cancelled.
 /// Never infer permission to remove persistent items from that callback alone.
 func finishAirDrop(_ ids:Set<UUID>,windowClosed:Bool,delete:Bool,message:String,
  confirm:@MainActor () async -> Bool = { await FilePanels.confirmAirDropCleanup() }) async {
  defer { busy=false;canCancel=false }
  let isErr = !windowClosed && !message.isEmpty && !message.contains("取消")
  setStatus(message, isError: isErr);setFinishedStatus(message, isError: isErr)
  guard windowClosed,delete,await confirm() else { return }
  await completedFinished(ids,delete:true,message:message)
 }
 func exportFinished() {
  let ids=Set(selectedFinished.map(\.id));guard !busy,!ids.isEmpty else { return }
  let shouldDelete=FinishedPreferences.shared.deleteAfterExport
  busy=true;canCancel=false;seek(immediate: true)
  activeTask=Task {
   defer { busy=false;canCancel=false;activeTask=nil }
   guard let destination=await FilePanels.selectExportDirectory() else { setStatus("");setFinishedStatus("");return }
   setStatus("正在导出处理结果…");setFinishedStatus(status);canCancel=true
   do {
    let items=try await checkedFinished(ids)
    try Task.checkCancellation()
    _=try await FinishedExport.publish(items,from:finishedStore.root,to:destination)
    await completedFinished(ids,delete:shouldDelete,message:"已导出 \(items.count) 项处理结果")
   } catch is CancellationError {
    setStatus("已取消导出");setFinishedStatus("已取消导出")
   } catch {
    setStatus(error.localizedDescription, isError: true);setFinishedStatus(error.localizedDescription, isError: true)
   }
  }
 }
 func removeFinished() {
  let ids=finishedSelection;guard !busy,!ids.isEmpty else { return }
  busy=true
  Task {
   defer { busy=false }
   do { try await finishedStore.remove(ids:ids);setFinishedStatus("已移到废纸篓") }
   catch { setFinishedStatus(error.localizedDescription, isError: true) }
   await refreshFinished()
  }
 }
 func removeUnavailableFinished() {
  let ids = unavailableFinishedIDs
  guard !busy, !ids.isEmpty else { return }
  busy = true
  Task {
   defer { busy = false }
   do {
    try await finishedStore.remove(ids: ids)
    setFinishedStatus("已清理不可用处理结果")
   } catch {
    setFinishedStatus(error.localizedDescription, isError: true)
   }
   await refreshFinished()
  }
 }
 func chooseFinishedLocation() {
  guard !busy else { return };busy=true
  Task {
   defer { busy=false }
   guard let chosen=await FilePanels.selectFinishedDirectory(current:finishedStore.root) else { return }
   let destination=(chosen.lastPathComponent == "Finished" && chosen.deletingLastPathComponent().lastPathComponent == "LivePhotoStudio" ? chosen : chosen.appendingPathComponent("LivePhotoStudio/Finished",isDirectory:true)).standardizedFileURL
   guard !FinishedStore.sameDirectory(destination,finishedStore.root) else { return }
   let previous=finishedStore,oldIDs=Set(finishedItems.map(\.id))
   setFinishedStatus("正在移动处理结果…")
   do {
    let items=try await previous.migrate(to:destination)
    FinishedPreferences.shared.setDirectory(destination)
    FinishedThumbnailCache.shared.removeAll()
    finishedStore=FinishedStore(root:destination);finishedItems=items;finishedLoaded=true
    finishedSelection.formIntersection(Set(items.filter(\.isAvailable).map(\.id)))
    sessionProcessedIDs.formIntersection(Set(items.filter(\.isAvailable).map(\.id)))
    setFinishedStatus("保存位置已更新")
    // New copies have been verified before preferences change. Old copies are recoverable.
    do { try await previous.remove(ids:oldIDs) }
    catch { setFinishedStatus("保存位置已更新，旧位置副本尚未清理。", isError: true) }
   } catch { setFinishedStatus(error.localizedDescription, isError: true) }
  }
 }
 func startGuide() {
  guard !busy else { return }
  seek(immediate: true);NSApp.keyWindow?.makeFirstResponder(nil)
  showFinished=false;showFinishedSettings=false
  Task { @MainActor in await Task.yield();guideStep=0 }
 }
 func finishGuide() { guideStep=nil;UserDefaults.standard.set(true,forKey:"guide.batch.v1") }
}

extension Model {
 var allFinishedSelected:Bool { !finishedItems.isEmpty && Set(finishedItems.map(\.id)).isSubset(of:finishedSelection) }
 func toggleAllFinished() {
  guard !busy else {return}
  finishedSelection=allFinishedSelected ? [] : Set(finishedItems.map(\.id))
 }
 var canCollage:Bool { (2...9).contains(selectedFinished.count) && selectedFinished.allSatisfy{$0.kind == .livePhoto && $0.isAvailable && !$0.isCollage} }
 func createCollage(ids:[UUID],options:CollageOptions) async throws {
  guard !busy,Set(ids).count==ids.count,(2...9).contains(ids.count) else {throw EngineError.cannotWrite(L("请选择 2–9 张实况照片"))}
  busy=true;seek(immediate: true);setFinishedStatus(L("正在生成实况拼图…"))
  let temporary=LivePreparation.temporaryDirectory()
  defer {busy=false;try? FileManager.default.removeItem(at:temporary)}
  do {
   let validated=try await checkedFinished(Set(ids))
   let items=try ids.map { id -> FinishedItem in
    guard let item=validated.first(where:{$0.id==id}),item.kind == .livePhoto else {throw EngineError.cannotRead(L("拼图仅支持实况照片"))};return item
   }
   let pair=try await LiveCollage.generate(inputs:items.map{$0.movURL(in:finishedStore.root)},options:options,in:temporary)
   try Task.checkCancellation()
   let item=try await finishedStore.addLive(pair,title:L("实况拼图"),start:0,duration:pair.clipDuration,sourceDuration:pair.clipDuration,isCollage:true)
   finishedItems.insert(item,at:0);finishedSelection=[item.id];sessionProcessedIDs.insert(item.id);finishedFocus=item.id
   setFinishedStatus(L("拼图已生成，原实况已保留。"));setStatus("已完成处理")
  } catch {
   let isCancel = error is CancellationError
   setFinishedStatus(isCancel ? L("已取消拼图") : error.localizedDescription, isError: !isCancel)
   throw error
  }
 }
}
