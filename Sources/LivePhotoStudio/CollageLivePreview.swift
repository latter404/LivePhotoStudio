import SwiftUI
import Photos

/// Lazily builds a short, temporary Live Photo pair for the collage preview.
/// The pair is kept outside the finished-results store and removed when the
/// preview is cancelled or the collage window disappears.
@MainActor @Observable
final class CollageLivePreviewLoader {
 var photo:PHLivePhoto?
 var loading=false
 var failed=false
 private var task:Task<Void,Never>?
 private var request:PHLivePhotoRequestID=PHLivePhotoRequestIDInvalid
 private var outputDirectory:URL?
 private var generation=UUID()

 static func previewMaxEdge(for maxEdge: Int) -> Int {
  maxEdge == 0 ? 1920 : min(max(maxEdge, 480), 1920)
 }

 func load(items:[FinishedItem],root:URL,options:CollageOptions) {
  guard !items.isEmpty else { return }
  cancel()
  loading=true;failed=false
  let token=generation
  // Keep preview work responsive on 4K/8K selections; "Original" (0) previews up to 1920px.
  var previewOptions=options
  previewOptions.maxEdge=Self.previewMaxEdge(for: options.maxEdge)
  previewOptions.duration=min(options.duration,3.0)
  let directory=LivePreparation.temporaryDirectory()
  outputDirectory=directory
  let movies=items.map{$0.movURL(in:root)}
  task=Task { [weak self] in
   do {
    let pair=try await LiveCollage.generate(inputs:movies,options:previewOptions,in:directory)
    try Task.checkCancellation()
    guard let self,self.generation == token else { return }
    let live=try await self.requestPhoto(image:pair.imageURL,movie:pair.movURL,token:token)
    guard self.generation == token else { return }
    self.photo=live;self.loading=false;self.failed=live == nil;self.request=PHLivePhotoRequestIDInvalid
   } catch is CancellationError {
    guard let self,self.generation == token else { return }
    self.loading=false;self.request=PHLivePhotoRequestIDInvalid
   } catch {
    guard let self,self.generation == token else { return }
    self.loading=false;self.failed=true;self.request=PHLivePhotoRequestIDInvalid
   }
  }
 }

 func cancel() {
  generation=UUID()
  task?.cancel();task=nil
  if request != PHLivePhotoRequestIDInvalid { PHLivePhoto.cancelRequest(withRequestID:request) }
  request=PHLivePhotoRequestIDInvalid
  photo=nil;loading=false;failed=false
  if let directory=outputDirectory { try? FileManager.default.removeItem(at:directory) }
  outputDirectory=nil
 }

 private func requestPhoto(image:URL,movie:URL,token:UUID) async throws -> PHLivePhoto? {
  try await withCheckedThrowingContinuation { continuation in
   var resumed = false
   let id = PHLivePhoto.request(withResourceFileURLs:[image,movie],placeholderImage:nil,targetSize:CGSize(width:1200,height:900),contentMode:.aspectFit) { photo,info in
    guard info[PHLivePhotoInfoIsDegradedKey] as? Bool != true else { return }
    guard !resumed else { return }
    resumed = true
    if info[PHLivePhotoInfoCancelledKey] as? Bool == true {
     continuation.resume(throwing: CancellationError())
    } else {
     continuation.resume(returning: photo)
    }
   }
   if self.generation == token {
    self.request = id
   } else {
    PHLivePhoto.cancelRequest(withRequestID: id)
   }
  }
 }
}

/// Shared interaction wrapper for the collage preview. The caller supplies
/// the normal static layout as `content`; the first click swaps in the native
/// PHLivePhoto view and starts playback. A corner button returns to tile editing.
struct CollageLivePreview<Content:View>:View {
 let items:[FinishedItem]
 let root:URL
 let options:CollageOptions
 @Bindable var loader:CollageLivePreviewLoader
 let content:Content
 @State private var play=0

 init(items:[FinishedItem],root:URL,options:CollageOptions,loader:CollageLivePreviewLoader,@ViewBuilder content:()->Content) {
  self.items=items;self.root=root;self.options=options;self.loader=loader;self.content=content()
 }

 private var invalidationKey: String {
  options.fingerprint + "|" + items.map(\.id.uuidString).joined(separator: ",")
 }

 var body:some View {
  ZStack(alignment:.topTrailing) {
   if let photo=loader.photo {
    LivePhotoPlayer(photo:photo,play:play)
     .frame(maxWidth:.infinity,maxHeight:.infinity)
     .contentShape(Rectangle())
     .onTapGesture { play += 1 }
    Button {
     loader.cancel()
    } label: {
     Label(L("返回排序"),systemImage:"arrow.uturn.backward")
      .font(.caption.weight(.medium))
      .padding(.horizontal,10).padding(.vertical,5)
      .background(.regularMaterial,in:Capsule())
    }
    .buttonStyle(.plain)
    .padding(10)
    .help(L("退出实况预览，返回拖动排序和声音选择"))
   } else {
    ZStack {
     content
     if loader.loading { ProgressView().padding(10).background(.regularMaterial,in:Circle()) }
     if loader.failed { Image(systemName:"exclamationmark.triangle").foregroundStyle(.secondary) }
    }
    .frame(maxWidth:.infinity,maxHeight:.infinity)
    .contentShape(Rectangle())
    .onTapGesture {
     guard !loader.loading else { return }
     loader.load(items:items,root:root,options:options);play += 1
    }
   }
  }
  .onChange(of: invalidationKey) { _,_ in loader.cancel() }
  .onDisappear { loader.cancel() }
 }
}

private extension CollageOptions {
 var fingerprint:String { "\(layout.rawValue)|\(maxEdge)|\(fps)|\(duration)|\(includeFirstAudio)|\(audioIndex)" }
}
