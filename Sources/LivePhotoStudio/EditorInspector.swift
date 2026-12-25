import SwiftUI

/// All editing and output controls live together; the preview stays unobstructed.
struct EditorInspector: View {
    @Bindable var model: Model
    private let M = UIStyle.Inspector.self
    @State private var estimate: GIFSizeEstimate?
    @State private var estimatedRecipe: GIFRecipe?
    @State private var estimateFailed = false
    @State private var coverDropTargeted = false
    private var estimateRecipe: GIFRecipe? { model.gifMode && !model.busy ? model.currentGIFRecipe : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: M.cardSpacing) {
            settingsGroup {
                picture
                Divider().padding(.vertical, 2)
                switches
            }
            settingsGroup {
                output
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(model.busy)
        .task(id: estimateRecipe) {
            estimate = nil; estimatedRecipe = nil; estimateFailed = false
            guard let recipe = estimateRecipe, model.lastGIFSize?.recipe != recipe else { return }
            do {
                try await Task.sleep(for: .milliseconds(900))
                let result = try await GIFSizeEstimator.shared.estimate(recipe)
                try Task.checkCancellation()
                estimate = result; estimatedRecipe = recipe
            } catch {
                if !Task.isCancelled { estimateFailed = true }
            }
        }
    }

    private var picture: some View {
        let halfWidth = (M.compoundControlWidth - M.inlineGap) / 2
        let cropMenuWidth = M.compoundControlWidth - M.inlineGap - M.rowHeight
        return VStack(alignment: .leading, spacing: M.rowSpacing) {
            HStack {
                heading("编辑设置", symbol: "slider.horizontal.3")
                Spacer()
                if model.quarterTurns != 0 {
                    Text("\(model.quarterTurns * 90)°").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            inspectorRow("裁切", symbol: "crop") {
                HStack(spacing: M.inlineGap) {
                    CropPresetMenu(
                        selection: Binding(get: { model.cropPreset }, set: { model.setCropPreset($0) }),
                        sourceSize: model.orientedDisplaySize,
                        enabled: !model.busy && model.url != nil,
                        language: AppPreferences.shared.language.rawValue
                    )
                    .frame(width: cropMenuWidth, height: M.rowHeight)
                    .help(L("裁切会重新生成视频；HEVC 自动保留完整 HDR（含封面）。"))

                    Button { model.cropEditing.toggle() } label: {
                        Image(systemName: model.cropEditing ? "checkmark" : "crop")
                            .font(.system(size: 13.5))
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.bordered).controlSize(.regular)
                    .frame(width: M.rowHeight, height: M.rowHeight)
                    .tint(model.cropEditing ? .accentColor : nil)
                    .accessibilityLabel(L(model.cropEditing ? "完成裁切" : "调整选框"))
                    .help(L(model.cropEditing ? "完成裁切" : "调整选框"))
                }
            }

            inspectorRow("旋转", symbol: "rotate.right") {
                HStack(spacing: M.inlineGap) {
                    Button { model.rotate(-1) } label: {
                        Label("90°", systemImage: "rotate.left")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.regular)
                    .frame(width: halfWidth, height: M.rowHeight)
                    .accessibilityLabel(L("向左旋转 90°")).help(L("向左旋转 90° · 不加黑边"))

                    Button { model.rotate(1) } label: {
                        Label("90°", systemImage: "rotate.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.regular)
                    .frame(width: halfWidth, height: M.rowHeight)
                    .accessibilityLabel(L("向右旋转 90°")).help(L("向右旋转 90° · 不加黑边"))
                }
            }

            inspectorRow("速度", symbol: "speedometer") {
                PlaybackSpeedMenu(
                    selection: Binding(get: { model.speed }, set: { model.setSpeed($0) }),
                    enabled: !model.busy && model.url != nil,
                    language: AppPreferences.shared.language.rawValue
                )
                .frame(width: M.compactMenuWidth, height: M.rowHeight)
            }

            inspectorRow("输出时长", symbol: "clock") {
                Text(String(format: "%.2f s", model.outputDuration))
                    .monospacedDigit()
                    .frame(width: M.compactMenuWidth, alignment: .trailing)
            }
            .help(L("默认输出不超过 3 秒。拖动时间轴选区两端可自定时长；自定后切换速度会保留原视频选区。"))

            if model.speed != 1 && !model.gifMode {
                Text(L(model.sourceIsHDR && (!model.custom || model.hevc)
                       ? "变速会高质量重新编码；HEVC 自动保留 HDR，声音保持音调。"
                       : "变速会高质量重新编码；HDR 转为 SDR，声音保持音调。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if !model.gifMode {
                customCoverRow
            }
        }
        .disabled(model.url == nil)
    }

    private var customCoverRow: some View {
        let coverButtonWidth = M.compoundControlWidth - M.inlineGap - M.rowHeight
        return inspectorRow("封面", symbol: "photo.badge.plus") {
            Group {
                if let coverURL = model.customCoverURL {
                    HStack(spacing: M.inlineGap) {
                        Button {
                            model.chooseCustomCover()
                        } label: {
                            HStack(spacing: 5) {
                                if let thumb = model.customCoverImage {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 16, height: 16)
                                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                }
                                Text(coverURL.lastPathComponent)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).controlSize(.regular)
                        .frame(width: coverButtonWidth, height: M.rowHeight)
                        .help(coverURL.lastPathComponent)

                        Button {
                            model.clearCustomCover()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.bordered).controlSize(.regular)
                        .frame(width: M.rowHeight, height: M.rowHeight)
                        .accessibilityLabel(L("恢复视频帧封面"))
                        .help(L("恢复使用视频帧作为封面"))
                    }
                } else {
                    Button {
                        model.chooseCustomCover()
                    } label: {
                        Text(L("默认视频帧 · 选图"))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.regular)
                    .frame(width: M.compoundControlWidth, height: M.rowHeight)
                    .help(L("可选外部 JPG / HEIC / PNG 作为实况静止封面，也可直接拖入图片"))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: M.controlCornerRadius)
                    .strokeBorder(coverDropTargeted ? Color.accentColor : Color.clear, lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
            .onDrop(of: [.fileURL], isTargeted: $coverDropTargeted) { providers in
                guard !model.busy, let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in model.setCustomCover(url) }
                }
                return true
            }
        }
    }

    private var switches: some View {
        VStack(alignment: .leading, spacing: M.rowSpacing) {
            if !model.gifMode {
                inspectorRow("静音", symbol: "speaker.slash") {
                    Toggle(L("静音"), isOn: $model.mute)
                        .labelsHidden().toggleStyle(.switch).tint(.accentColor).controlSize(.mini)
                }
            }
            inspectorRow("水印", symbol: "signature") {
                Toggle(L("水印"), isOn: $model.watermarkEnabled)
                    .labelsHidden().toggleStyle(.switch).tint(.accentColor).controlSize(.mini)
                    .help(L("添加水印会重新生成视频；HEVC 自动保留完整 HDR（含封面）。"))
            }

            if model.watermarkEnabled {
                Picker(L("水印类型"), selection: $model.watermark.imageMode) {
                    Text(L("文字")).tag(false)
                    Text(L("图片")).tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity)
                .frame(height: M.rowHeight)

                if model.watermark.imageMode {
                    HStack(spacing: M.inlineGap) {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                        Text(model.watermark.displayName.isEmpty ? L("未选择图片") : model.watermark.displayName)
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        Button(L("选择图片")) { model.chooseWatermarkImage() }
                        if model.watermark.imagePath != nil {
                            Button(L("移除"), role: .destructive) { model.removeWatermarkImage() }
                        }
                    }
                    .frame(minHeight: M.rowHeight)
                    if model.watermark.imagePath != nil && !model.watermark.imageAvailable {
                        Text(L("图片水印文件不可用，请重新选择图片"))
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    TextField(L("输入水印文字"), text: $model.watermark.text)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: model.watermark.text) { _, value in
                            if value.count > 120 { model.watermark.text = String(value.prefix(120)) }
                        }
                }
                inspectorRow("位置", symbol: "viewfinder") {
                    Picker(L("位置"), selection: $model.watermark.position) {
                        Text(L("右下")).tag(0); Text(L("左下")).tag(1); Text(L("右上")).tag(2)
                        Text(L("左上")).tag(3); Text(L("居中")).tag(4)
                        Text(UIStrings.isEnglish ? "Free" : "自由").tag(5)
                    }
                    .labelsHidden()
                    .frame(width: M.compactMenuWidth, height: M.rowHeight, alignment: .trailing)
                }
                watermarkSlider("大小", symbol: "ruler", value: $model.watermarkPercent,
                    range: 2...10, decimals: 1, accessibility: "水印大小百分比")
                watermarkSlider("透明度", symbol: "circle.lefthalf.filled", value: $model.watermarkOpacityPercent,
                    range: 15...100, decimals: 0, accessibility: "水印透明度百分比")
                Text(L("添加水印会重新生成视频；HEVC 自动保留 HDR，H.264 与 GIF 输出为 SDR。"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var output: some View {
        VStack(alignment: .leading, spacing: M.rowSpacing) {
            heading("输出设置", symbol: "square.and.arrow.up")
            inspectorRow("格式", symbol: "photo.stack") {
                EqualSegmentedControl(
                    selection: $model.gifMode,
                    options: [
                        .init(title: L("实况照片"), value: false),
                        .init(title: L("GIF 动图"), value: true),
                    ],
                    accessibilityLabelText: L("导出格式")
                )
                .frame(width: M.compoundControlWidth, height: M.controlBezelHeight)
            }
            if model.gifMode {
                inspectorRow("模式", symbol: "slider.horizontal.3") {
                    EqualSegmentedControl(
                        selection: $model.gifCustom,
                        options: [
                            .init(title: L("原始尺寸"), value: false),
                            .init(title: L("自定义"), value: true),
                        ],
                        accessibilityLabelText: L("导出模式")
                    )
                    .frame(width: M.compoundControlWidth, height: M.controlBezelHeight)
                }
                if model.gifCustom {
                    optionSlider("分辨率", selection: $model.gifEdge, values: [480,720,1080,1920,0], labels: ["480p","720p","1080p","2K","原始"])
                    optionSlider("帧率", selection: $model.gifFPS, values: [10,15,20,25,30,50,0], labels: ["10","15","20","25","30","50","原始"])
                }
                Text(L("256 色 · 无声音 · 最高 50 fps")).font(.caption).foregroundStyle(.secondary)
                inspectorRow(model.lastGIFSize?.recipe == model.currentGIFRecipe ? "实际大小" : "预估大小", symbol: "doc") {
                    Text(gifSizeText).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: M.compactMenuWidth, alignment: .trailing)
                }
                .help(L("GIF 最多 256 色、没有声音，帧率上限为 50 fps。处理前按采样预估体积，处理后显示实际大小。"))
            } else {
                inspectorRow("画质", symbol: "sparkles") {
                    EqualSegmentedControl(
                        selection: $model.custom,
                        options: [
                            .init(title: L(model.activeWatermark == nil && model.activeCrop == nil && model.speed == 1 ? "原画质" : "原始尺寸"), value: false),
                            .init(title: L("自定义"), value: true),
                        ],
                        accessibilityLabelText: L("导出模式")
                    )
                    .frame(width: M.compoundControlWidth, height: M.controlBezelHeight)
                    .help(L("默认保留原视频。添加水印、裁切或修改参数时会重新生成视频；HEVC 自动保留完整 HDR（含封面）。"))
                }
                if model.custom {
                    optionSlider("分辨率", selection: $model.edge, values: [854,1280,1920,2560,3840,7680,0], labels: ["480p","720p","1080p","2K","4K","8K","原始"])
                    optionSlider("帧率", selection: $model.fps, values: [24,25,30,50,60,0], labels: ["24","25","30","50","60","原始"])
                    inspectorRow("编码", symbol: "film") {
                        Picker(L("编码"), selection: $model.hevc) {
                            Text("HEVC").tag(true); Text("H.264").tag(false)
                        }
                        .labelsHidden()
                        .frame(width: M.compactMenuWidth, height: M.rowHeight, alignment: .trailing)
                    }
                    inspectorRow("封面格式", symbol: "photo") {
                        Picker(L("封面格式"), selection: $model.useHEIC) {
                            Text("JPEG").tag(false); Text("HEIC").tag(true)
                        }
                        .labelsHidden()
                        .frame(width: M.compactMenuWidth, height: M.rowHeight, alignment: .trailing)
                    }
                    .help(L("JPEG 兼容性最好；HEIC 体积更小且支持更广色域。"))
                }
            }
        }
    }

    private var gifSizeText: String {
        guard let recipe = model.currentGIFRecipe else { return "—" }
        if let actual = model.lastGIFSize, actual.recipe == recipe {
            return ByteCountFormatter.string(fromByteCount: actual.bytes, countStyle: .file)
        }
        if let estimate, estimatedRecipe == recipe {
            return "≈ " + ByteCountFormatter.string(fromByteCount: estimate.bytes, countStyle: .file)
        }
        return L(estimateFailed ? "暂无法估算" : model.busy ? "—" : "估算中…")
    }

    private func inspectorRow<Control: View>(
        _ title: String,
        symbol: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: M.inlineGap) {
            fieldLabel(title, symbol: symbol)
            Spacer(minLength: 0)
            control()
        }
        .frame(maxWidth: .infinity, minHeight: M.rowHeight, alignment: .leading)
    }

    private func watermarkSlider(_ title: String, symbol: String, value: Binding<Double>,
                                 range: ClosedRange<Double>, decimals: Int, accessibility: String) -> some View {
        HStack(spacing: M.inlineGap) {
            fieldLabel(title, symbol: symbol).frame(width: 76, alignment: .leading)
            Slider(value: value, in: range).accessibilityLabel(L(accessibility))
            HStack(spacing: 4) {
                TextField(L(title), value: value, format: .number.precision(.fractionLength(decimals)))
                    .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
                    .frame(width: 44).accessibilityLabel(L(accessibility))
                Text("%").foregroundStyle(.secondary)
            }.frame(width: 60, alignment: .trailing)
        }
        .frame(minHeight: M.rowHeight)
    }

    private func fieldLabel(_ title: String, symbol: String) -> some View {
        Label { Text(L(title)).fixedSize() } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: M.labelIconWidth)
        }
    }

    private func heading(_ title: String, symbol: String) -> some View {
        Label {
            Text(L(title))
        } icon: {
            Image(systemName: symbol).frame(width: M.headingIconWidth)
        }
        .font(.title2.weight(.semibold))
        .foregroundStyle(.primary)
        .accessibilityAddTraits(.isHeader)
    }

    private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: M.rowSpacing, content: content)
            .padding(M.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: M.cardCornerRadius))
    }

    private func optionSlider(_ title: String, selection: Binding<Int>, values: [Int], labels: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                fieldLabel(title, symbol: title == "帧率" ? "film" : "arrow.up.left.and.arrow.down.right")
                Spacer()
                Text(L(labels[values.firstIndex(of: selection.wrappedValue) ?? values.count - 1]) + (title == "帧率" && selection.wrappedValue != 0 ? " fps" : ""))
                    .font(.subheadline.weight(.medium)).monospacedDigit()
            }
            Slider(value: Binding(get: {
                Double(values.firstIndex(of: selection.wrappedValue) ?? values.count - 1)
            }, set: {
                selection.wrappedValue = values[min(values.count - 1, max(0, Int($0.rounded())))]
            }), in: 0...Double(values.count - 1), step: 1).accessibilityLabel(L(title))
            GeometryReader { geometry in
                ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                    Text(L(label)).font(.system(size: 10)).foregroundStyle(.secondary)
                        .position(x: 9 + (geometry.size.width - 18) * Double(index) / Double(labels.count - 1), y: 6)
                }
            }.frame(height: 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
