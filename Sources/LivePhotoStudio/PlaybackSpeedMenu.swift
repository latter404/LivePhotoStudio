import SwiftUI

/// A menu with an explicit background so its visible right edge aligns with
/// the other controls in the inspector, without SwiftUI reordering the HStack
/// or drawing a duplicate trailing menu indicator.
struct PlaybackSpeedMenu: View {
    @Binding var selection: Double
    var enabled: Bool
    var language: String
    // Match the visible bezel height of the regular bordered controls. The
    // surrounding SwiftUI frame is 28pt, while AppKit draws the bezel at 24pt.
    private let controlHeight: CGFloat = 24

    private var title: String {
        selection == 1 ? L("正常 · 1×") : String(format: "%g×", selection)
    }

    var body: some View {
        ZStack {
            HStack(spacing: 6) {
                Text(title).monospacedDigit()
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)

            Menu {
                ForEach(MediaTiming.speeds, id: \.self) { speed in
                    Button {
                        selection = speed
                    } label: {
                        Text(speed == 1 ? L("正常 · 1×") : String(format: "%g×", speed))
                    }
                }
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .allowsHitTesting(enabled)
            .id(language)
            .accessibilityLabel(L("播放速度"))
            .accessibilityValue(title)
        }
        .foregroundStyle(enabled ? Color.primary : Color.secondary)
        .frame(width: 116, height: controlHeight)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .controlColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
        )
        .opacity(enabled ? 1 : 0.55)
    }
}
