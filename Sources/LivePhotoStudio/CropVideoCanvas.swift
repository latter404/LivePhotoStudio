import SwiftUI

/// Same oriented source and top-left crop coordinates as file export. Editing
/// shows the entire source; completion fits only the selected picture.
struct CropVideoCanvas: View {
    @Bindable var model: Model
    @State private var watermarkDragOrigin: CGPoint?
    @State private var hoveringPreview = false

    private var showingCustomCover: Bool {
        !model.cropEditing && !model.gifMode && model.previewingCustomCover && model.customCoverImage != nil
    }

    var body: some View {
        GeometryReader { geometry in
            let source = model.orientedDisplaySize
            let full = CGRect(origin: .zero, size: source)
            let crop = model.displayCropRect
            let editing = model.cropEditing && model.cropPreset != .off
            let visible = editing ? full : crop
            let scale = min(geometry.size.width / visible.width, geometry.size.height / visible.height)

            ZStack {
                if showingCustomCover, let coverImage = model.customCoverImage {
                    Image(nsImage: coverImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxWidth: geometry.size.width, maxHeight: geometry.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.previewingCustomCover = false
                            model.togglePreview()
                        }
                } else {
                    ZStack(alignment: .topLeading) {
                        NativePlayer(player: model.player)
                            .frame(width: source.width * scale, height: source.height * scale)
                            .offset(x: -visible.minX * scale, y: -visible.minY * scale)

                        if !editing {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { model.togglePreview() }
                        }

                        if let mark = model.activeWatermark {
                            let size = CGSize(width: crop.width * scale, height: crop.height * scale)
                            if let (stamp, rect) = mark.stamp(in: size) {
                                let draggable = mark.position == 5 && !model.busy && !editing
                                Image(decorative: stamp, scale: 1).resizable()
                                    .frame(width: rect.width, height: rect.height).opacity(mark.opacity)
                                    .contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("watermarkCanvas"))
                                        .onChanged { value in
                                            guard draggable else { return }
                                            if watermarkDragOrigin == nil {
                                                watermarkDragOrigin = CGPoint(
                                                    x: Watermark.freeCoordinate(mark.freeX),
                                                    y: Watermark.freeCoordinate(mark.freeY)
                                                )
                                            }
                                            guard let origin = watermarkDragOrigin else { return }
                                            var initial = mark; initial.freeX = origin.x; initial.freeY = origin.y
                                            let next = initial.freePosition(translatedBy: value.translation, canvasSize: size, stampSize: rect.size)
                                            model.watermark.freeX = next.x; model.watermark.freeY = next.y
                                        }
                                        .onEnded { _ in
                                            if watermarkDragOrigin != nil { model.watermarkChanged(); model.rememberWatermark() }
                                            watermarkDragOrigin = nil
                                        })
                                    .position(x: (crop.minX - visible.minX) * scale + rect.midX, y: (crop.minY - visible.minY) * scale + size.height - rect.midY)
                                    .allowsHitTesting(draggable)
                            }
                        }

                        if editing {
                            CropOverlay(
                                region: Binding(get: { model.cropRegion }, set: { if !model.busy { model.cropRegion = $0 } }),
                                sourceSize: source,
                                aspect: model.cropPreset.aspect(in: source)
                            )
                            .frame(width: source.width * scale, height: source.height * scale)
                            .disabled(model.busy).allowsHitTesting(!model.busy)
                        }
                    }
                    .coordinateSpace(name: "watermarkCanvas")
                    .frame(width: visible.width * scale, height: visible.height * scale, alignment: .topLeading)
                    .clipped()
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onHover { hoveringPreview = $0 }
            .overlay(alignment: .bottomLeading) {
                let showPill = !editing && model.url != nil && (hoveringPreview || model.previewing || showingCustomCover || (model.hasCustomCover && !model.gifMode))
                if showPill {
                    canvasPill
                        .padding(12)
                        .transition(.opacity)
                        .animation(.easeOut(duration: 0.16), value: showPill)
                }
            }
        }
        .onChange(of: model.watermark.position) { _, _ in watermarkDragOrigin = nil }
        .onChange(of: model.cropEditing) { _, isEditing in
            watermarkDragOrigin = nil
            if isEditing { model.previewingCustomCover = false }
        }
        .onChange(of: model.previewing) { _, isPlaying in
            if isPlaying { model.previewingCustomCover = false }
        }
    }

    private var canvasPill: some View {
        HStack(spacing: 8) {
            Button {
                model.previewingCustomCover = false
                model.togglePreview()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: model.previewing ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L(model.previewing ? "播放选区" : "预览"))
                        .font(.caption.weight(.medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .disabled(model.busy)
            .help(L("播放或暂停当前选区 (空格)"))

            if !model.gifMode, model.customCoverImage != nil {
                Rectangle()
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 1, height: 12)
                Button {
                    if !model.previewingCustomCover {
                        model.seek(immediate: true)
                    }
                    model.previewingCustomCover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showingCustomCover ? "film" : "photo")
                            .font(.system(size: 11, weight: .medium))
                        Text(L(showingCustomCover ? "返回视频" : "查看封面"))
                            .font(.caption.weight(.medium))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(showingCustomCover ? Color.accentColor : .white)
                .disabled(model.busy)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.58), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.75))
    }
}
