import AppKit
import SwiftUI

/// Native AppKit `NSPopUpButton` for playback speed so clicking, keyboard navigation,
/// bezel rendering, and typography match `CropPresetMenu` and system pickers 100%.
struct PlaybackSpeedMenu: NSViewRepresentable {
    @Binding var selection: Double
    var enabled: Bool
    var language: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.cell = CenteredPopUpButtonCell(textCell: "", pullsDown: false)
        button.controlSize = .regular
        button.font = .systemFont(ofSize: NSFont.systemFontSize)
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        button.setAccessibilityLabel(L("播放速度"))
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.menuKey != language {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for speed in MediaTiming.speeds {
                let title = speed == 1 ? L("正常 · 1×") : String(format: "%g×", speed)
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.representedObject = speed
                menu.addItem(item)
            }
            button.menu = menu
            context.coordinator.menuKey = language
        }
        if let match = button.itemArray.first(where: { ($0.representedObject as? Double) == selection }) {
            button.select(match)
        }
        button.isEnabled = enabled
        button.setAccessibilityLabel(L("播放速度"))
    }

    final class Coordinator: NSObject {
        var parent: PlaybackSpeedMenu
        var menuKey = ""
        init(_ parent: PlaybackSpeedMenu) { self.parent = parent }
        @objc func choose(_ sender: NSPopUpButton) {
            guard let speed = sender.selectedItem?.representedObject as? Double else { return }
            parent.selection = speed
        }
    }
}

/// `NSPopUpButtonCell` subclass that centers the selected title inside the button's
/// text area (left of the chevron) while keeping dropdown menu items natively left-aligned.
private final class CenteredPopUpButtonCell: NSPopUpButtonCell {
    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        let centered = NSMutableAttributedString(attributedString: title)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        centered.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: centered.length))
        let usableWidth = max(frame.width, controlView.bounds.width - 30)
        let centeredFrame = NSRect(x: 8, y: frame.origin.y, width: usableWidth, height: frame.height)
        return super.drawTitle(centered, withFrame: centeredFrame, in: controlView)
    }
}
