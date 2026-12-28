import AppKit
import AudioToolbox
import CoreAudioKit
import SwiftUI
import DITCore

/// Hosts native Audio Unit plugin editor UIs (AUv3 / Cocoa AUv2 such as FabFilter, iZotope RX 11,
/// Accentize, Valhalla, Waves) in floating macOS panels, with an automatic AUParameterTree fallback.
@MainActor
final class PluginWindowManager: NSObject, NSWindowDelegate {
    static let shared = PluginWindowManager()

    private struct HostedPanel {
        let panel: NSPanel
        let slotID: UUID
        let onClose: () -> Void
    }

    private var openPanels: [UUID: HostedPanel] = [:]

    func open(
        slotID: UUID,
        title: String,
        audioUnit: AUAudioUnit,
        bypassed: Binding<Bool>,
        onClose: @escaping () -> Void
    ) {
        if let existing = openPanels[slotID] {
            existing.panel.makeKeyAndOrderFront(nil)
            return
        }

        audioUnit.requestViewController { [weak self] viewController in
            Task { @MainActor in
                guard let self else { return }
                let contentVC: NSViewController
                if let vc = viewController {
                    contentVC = vc
                } else {
                    contentVC = NSHostingController(rootView: GenericAUParameterView(
                        title: title,
                        audioUnit: audioUnit,
                        bypassed: bypassed
                    ))
                }

                let preferred = contentVC.preferredContentSize
                let initialSize = NSSize(
                    width: max(380, preferred.width > 10 ? preferred.width : 520),
                    height: max(240, preferred.height > 10 ? preferred.height : 360)
                )

                let panel = NSPanel(
                    contentRect: NSRect(origin: .zero, size: initialSize),
                    styleMask: [.titled, .closable, .resizable, .utilityWindow],
                    backing: .buffered,
                    defer: false
                )
                panel.title = title
                panel.isFloatingPanel = true
                panel.becomesKeyOnlyIfNeeded = false
                panel.isReleasedWhenClosed = false
                panel.contentViewController = contentVC
                panel.delegate = self
                panel.center()
                panel.makeKeyAndOrderFront(nil)

                self.openPanels[slotID] = HostedPanel(panel: panel, slotID: slotID, onClose: onClose)
            }
        }
    }

    func close(slotID: UUID) {
        guard let hosted = openPanels.removeValue(forKey: slotID) else { return }
        hosted.panel.orderOut(nil)
        hosted.onClose()
    }

    func closeAll() {
        let all = Array(openPanels.values)
        openPanels.removeAll()
        for hosted in all {
            hosted.panel.orderOut(nil)
            hosted.onClose()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow,
              let match = openPanels.first(where: { $0.value.panel === win }) else { return }
        let hosted = openPanels.removeValue(forKey: match.key)
        hosted?.onClose()
    }
}

/// Native SwiftUI parameter view fallback for Audio Units without a custom Cocoa/AUv3 view
/// (for example Apple's built-in AUDynamicsProcessor or AUNBandEQ).
private struct GenericAUParameterView: View {
    let title: String
    let audioUnit: AUAudioUnit
    @Binding var bypassed: Bool
    @State private var values: [AUParameterAddress: Float] = [:]

    private var params: [AUParameter] {
        audioUnit.parameterTree?.allParameters ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Toggle("旁通", isOn: $bypassed).toggleStyle(.switch).controlSize(.small)
            }
            Divider()
            if params.isEmpty {
                Text("此插件未提供可调参数列表。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(params, id: \.address) { p in
                            HStack(spacing: 8) {
                                Text(p.displayName)
                                    .font(.system(size: 11.5))
                                    .frame(width: 140, alignment: .leading)
                                    .lineLimit(1)
                                Slider(
                                    value: Binding(
                                        get: { Double(values[p.address] ?? p.value) },
                                        set: { v in
                                            let f = Float(v)
                                            values[p.address] = f
                                            p.value = f
                                        }
                                    ),
                                    in: Double(p.minValue)...Double(max(p.minValue + 0.001, p.maxValue))
                                )
                                Text(p.string(fromValue: nil) + (p.unitName.map { " \($0)" } ?? ""))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .frame(width: 78, alignment: .trailing)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(14)
        .frame(minWidth: 420, minHeight: 280)
        .onAppear {
            var map: [AUParameterAddress: Float] = [:]
            for p in params { map[p.address] = p.value }
            values = map
        }
    }
}
