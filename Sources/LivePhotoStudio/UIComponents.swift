import AppKit
import SwiftUI

/// Centralized layout metrics so every same-level row, control, and capsule button
/// across the entire app obeys strict, consistent height and spacing constraints.
enum UIStyle {
    enum Inspector {
        static let panelWidth: CGFloat = 380
        static let cardPadding: CGFloat = 12
        static let cardCornerRadius: CGFloat = 12
        static let cardSpacing: CGFloat = 10
        static let rowSpacing: CGFloat = 8
        static let rowHeight: CGFloat = 26
        static let controlBezelHeight: CGFloat = 24
        /// Harmonious width for compound/dual controls (Crop, Rotate, Cover, Format, Quality).
        static let compoundControlWidth: CGFloat = 152
        /// Harmonious width for compact single-value dropdowns (Speed, Codec, Cover Format).
        static let compactMenuWidth: CGFloat = 116
        static let inlineGap: CGFloat = 8
        static let controlCornerRadius: CGFloat = 6
        static let labelIconWidth: CGFloat = 16
        static let headingIconWidth: CGFloat = 18
    }

    enum ActionBar {
        /// Single unified height for ALL high-weight capsule action buttons across the entire app.
        static let capsuleHeight: CGFloat = 32
        static let buttonSpacing: CGFloat = 8
        static let primaryRowSpacing: CGFloat = 8
        static let sheetPadding: CGFloat = 20
        /// Equal width for left-side utility capsules in FinishedView (Select All / Export / Delete).
        static let finishedUtilityWidth: CGFloat = 88
        /// Equal width for right-side delivery capsules in FinishedView (Collage / Photos / AirDrop).
        static let finishedDeliveryWidth: CGFloat = 126
    }
}

/// Native macOS `NSSegmentedControl` with `.fillEqually` distribution and fixed `.regular`
/// control size so every segmented control across the app shares identical height and exact width.
struct EqualSegmentedControl<Value: Hashable>: NSViewRepresentable {
    struct Option {
        let title: String
        let value: Value
    }

    @Binding var selection: Value
    let options: [Option]
    var accessibilityLabelText: String = ""

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: options.map(\.title),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        control.controlSize = .regular
        control.segmentDistribution = .fillEqually
        control.segmentStyle = .automatic
        control.font = .systemFont(ofSize: NSFont.systemFontSize)
        if !accessibilityLabelText.isEmpty {
            control.setAccessibilityLabel(accessibilityLabelText)
        }
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if control.segmentCount != options.count {
            control.segmentCount = options.count
        }
        for (idx, opt) in options.enumerated() {
            if control.label(forSegment: idx) != opt.title {
                control.setLabel(opt.title, forSegment: idx)
            }
        }
        if let selectedIndex = options.firstIndex(where: { $0.value == selection }),
           control.selectedSegment != selectedIndex {
            control.selectedSegment = selectedIndex
        }
        if !accessibilityLabelText.isEmpty {
            control.setAccessibilityLabel(accessibilityLabelText)
        }
    }

    final class Coordinator: NSObject {
        var parent: EqualSegmentedControl
        init(_ parent: EqualSegmentedControl) { self.parent = parent }
        @objc func changed(_ sender: NSSegmentedControl) {
            let idx = sender.selectedSegment
            guard idx >= 0, idx < parent.options.count else { return }
            parent.selection = parent.options[idx].value
        }
    }
}

/// Shared sheet close button with consistent hover feedback and size across all modal sheets.
struct SheetCloseButton: View {
    let label: String
    let disabled: Bool
    let action: () -> Void
    @State private var hovering = false

    init(label: String = "关闭", disabled: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.disabled = disabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(hovering && !disabled ? .primary : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(hovering && !disabled ? 0.10 : 0.001))
                )
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(L(label))
        .help(L(label))
        .keyboardShortcut(.cancelAction)
        .disabled(disabled)
    }
}

/// Applies a native macOS cursor while the pointer hovers over a control (e.g. resize handles).
struct HoverCursorModifier: ViewModifier {
    let cursor: NSCursor
    let enabled: Bool
    @State private var active = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                let shouldPush = inside && enabled
                if shouldPush && !active {
                    cursor.push()
                    active = true
                } else if !shouldPush && active {
                    NSCursor.pop()
                    active = false
                }
            }
            .onChange(of: enabled) { _, isEnabled in
                if !isEnabled && active {
                    NSCursor.pop()
                    active = false
                }
            }
            .onDisappear {
                if active {
                    NSCursor.pop()
                    active = false
                }
            }
    }
}

extension View {
    func hoverCursor(_ cursor: NSCursor, enabled: Bool = true) -> some View {
        modifier(HoverCursorModifier(cursor: cursor, enabled: enabled))
    }
}
