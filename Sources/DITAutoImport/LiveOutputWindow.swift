import AppKit
import QuartzCore
import DITCore

/// 无边框「纯净输出」窗口：把已经做完色彩还原（CST）的画面按信号原始宽高比整幅铺满，
/// 没有任何 UI 装饰。OBS / 抖音直播伴侣 直接用「窗口采集」抓这个窗口即可，
/// 相当于把本 app 当成一台带调色监看能力的采集源。
@MainActor
final class LiveOutputWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let hostView = LiveOutputHostView()
    private(set) var isOpen = false
    var onClosed: (() -> Void)?
    var contentHostView: NSView { hostView }

    let windowTitle: String
    init(title: String = "DIT · Program") {
        windowTitle = title
        super.init()
    }

    func open(geometry: LiveVideoGeometry) {
        let win = window ?? makeWindow()
        window = win
        resize(win, to: geometry)
        hostView.setHidden(false)
        if !win.isVisible {
            win.center()
            win.orderFront(nil)
            NSApp.mainWindow?.orderFront(nil)
        }
        isOpen = true
    }

    func close() {
        hostView.setHidden(true)
        window?.orderOut(nil)
        isOpen = false
    }

    func attach(layer: CALayer?) {
        hostView.attach(outputLayer: layer)
    }

    func update(geometry: LiveVideoGeometry) {
        guard let win = window, win.isVisible else { return }
        resize(win, to: geometry)
    }

    private func makeWindow() -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.title = windowTitle
        win.isReleasedWhenClosed = false
        win.backgroundColor = .black
        win.hasShadow = false
        win.isMovableByWindowBackground = true
        win.ignoresMouseEvents = false
        // Keep window capturable by macOS 抖音直播伴侣 / OBS even when DIT is in background
        win.sharingType = .readOnly
        win.canHide = false
        win.hidesOnDeactivate = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.contentView = hostView
        win.delegate = self
        return win
    }

    /// Keeps the window content box at exact 1:1 physical pixels (e.g. 1920x1080 -> 960x540 pt on 2x display)
    /// so macOS 抖音直播伴侣 / OBS captures exact 1080p frames with zero secondary scaling.
    private func resize(_ win: NSWindow, to geometry: LiveVideoGeometry) {
        currentGeometry = geometry
        let scale = win.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        var w = (CGFloat(geometry.pixelWidth) / scale).rounded()
        var h = (CGFloat(geometry.pixelHeight) / scale).rounded()

        // Clamp only if the 1:1 pixel window exceeds screen visible bounds (e.g. 1080x1920 on smaller laptop screens)
        if let visible = (win.screen ?? NSScreen.main)?.visibleFrame {
            let maxW = visible.width * 0.96
            let maxH = visible.height * 0.96
            if w > maxW || h > maxH {
                let ratio = min(maxW / max(1, w), maxH / max(1, h))
                w = max(180, (w * ratio).rounded())
                h = max(180, (h * ratio).rounded())
            }
        }

        // The IOSurface retains its native pixel dimensions, even on a scaled display.
        hostView.setBackingScale(scale)

        let current = win.contentView?.bounds.size ?? .zero
        if abs(current.width - w) > 1 || abs(current.height - h) > 1 {
            var frame = win.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            frame.size = NSSize(width: w, height: h)
            frame.origin = CGPoint(x: center.x - w / 2, y: center.y - h / 2)
            win.setFrame(frame, display: true)
        }
        hostView.syncSublayerLayout()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        if let geometry = currentGeometry, let window { resize(window, to: geometry) }
    }

    private var currentGeometry: LiveVideoGeometry?

    func windowWillClose(_ notification: Notification) {
        let wasOpen = isOpen
        isOpen = false
        if wasOpen { onClosed?() }
    }
}

private final class LiveOutputHostView: NSView {
    private var outputLayer: CALayer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    func attach(outputLayer newLayer: CALayer?) {
        if outputLayer !== newLayer {
            if outputLayer?.superlayer === layer {
                outputLayer?.removeFromSuperlayer()
            }
            outputLayer = newLayer
        }
        syncSublayerLayout()
    }

    func setBackingScale(_ backingScale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outputLayer?.contentsScale = backingScale
        CATransaction.commit()
    }

    func setHidden(_ hidden: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outputLayer?.isHidden = hidden
        CATransaction.commit()
    }

    func syncSublayerLayout() {
        if !wantsLayer { wantsLayer = true }
        layer?.backgroundColor = NSColor.black.cgColor
        if let sub = outputLayer, let root = layer {
            if sub.superlayer !== root {
                sub.removeFromSuperlayer()
                sub.contentsGravity = .resizeAspect
                root.addSublayer(sub)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sub.frame = bounds
            CATransaction.commit()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncSublayerLayout()
    }

    override func layout() {
        super.layout()
        syncSublayerLayout()
    }
}
