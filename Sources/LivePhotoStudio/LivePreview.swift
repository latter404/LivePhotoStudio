import SwiftUI
import Photos
import PhotosUI

struct LivePhotoPlayer: NSViewRepresentable {
    let photo: PHLivePhoto
    let play: Int
    class Coordinator { var play = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.livePhoto = photo
        return view
    }
    func updateNSView(_ view: PHLivePhotoView, context: Context) {
        if view.livePhoto !== photo { view.livePhoto = photo }
        if context.coordinator.play != play {
            context.coordinator.play = play
            view.startPlayback(with: .full)
        }
    }
}
