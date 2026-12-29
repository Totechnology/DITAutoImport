import Foundation
import AppKit
import ServiceManagement
import DITCore

struct ActiveStatusSnapshot {
    var mountedDevices: [String] = []
    var unrecognizedDevices: [String] = []
    var usbHint: String?
    var activeJobDescription: String?
    var progressDetail: String?
}

final class StatusMenuController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    var snapshotProvider: (() -> ActiveStatusSnapshot)?
    var onOpenMainWindow: (() -> Void)?
    var remoteMenuBuilder: ((NSMenu) -> Void)?

    override init() {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "externaldrive.badge.checkmark", accessibilityDescription: "DIT 自动导入") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "DIT"
            }
        }
        menu.delegate = self
        statusItem.menu = menu
    }

    func updateIconTitle(isRunning: Bool) {
        DispatchQueue.main.async {
            if isRunning {
                self.statusItem.button?.title = " 导入中"
            } else {
                self.statusItem.button?.title = ""
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let snap = snapshotProvider?() ?? ActiveStatusSnapshot()

        let openMain = NSMenuItem(title: "打开主界面", action: #selector(openMainWindowTapped), keyEquivalent: "o")
        openMain.target = self
        menu.addItem(openMain)
        menu.addItem(NSMenuItem.separator())

        let devTitle = NSMenuItem(title: "当前检测设备", action: nil, keyEquivalent: "")
        devTitle.isEnabled = false
        menu.addItem(devTitle)
        if snap.mountedDevices.isEmpty {
            let none = NSMenuItem(title: "  无已识别相机卡", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            for d in snap.mountedDevices {
                let item = NSMenuItem(title: "  \(d)", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
        }

        for u in snap.unrecognizedDevices {
            let item = NSMenuItem(title: "  发现未识别设备：\(u)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        if let hint = snap.usbHint {
            let item = NSMenuItem(title: "  ⚠ \(hint)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        let taskTitle = NSMenuItem(title: "当前任务进度", action: nil, keyEquivalent: "")
        taskTitle.isEnabled = false
        menu.addItem(taskTitle)
        if let jobDesc = snap.activeJobDescription {
            let jItem = NSMenuItem(title: "  \(jobDesc)", action: nil, keyEquivalent: "")
            jItem.isEnabled = false
            menu.addItem(jItem)
            if let prog = snap.progressDetail {
                let pItem = NSMenuItem(title: "  \(prog)", action: nil, keyEquivalent: "")
                pItem.isEnabled = false
                menu.addItem(pItem)
            }
        } else {
            let idle = NSMenuItem(title: "  空闲", action: nil, keyEquivalent: "")
            idle.isEnabled = false
            menu.addItem(idle)
        }

        menu.addItem(NSMenuItem.separator())

        let histTitle = NSMenuItem(title: "最近 10 条任务记录", action: nil, keyEquivalent: "")
        histTitle.isEnabled = false
        menu.addItem(histTitle)

        let recent = HistoryStore.shared.recent()
        if recent.isEmpty {
            let empty = NSMenuItem(title: "  暂无历史记录", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let df = DateFormatter()
            df.dateFormat = "MM-dd HH:mm"
            for entry in recent {
                let line = "  [\(df.string(from: entry.timestamp))] \(entry.deviceName) · \(entry.note) · \(entry.resultText)"
                let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
        }

        menu.addItem(NSMenuItem.separator())

        if let remoteMenuBuilder {
            remoteMenuBuilder(menu)
            menu.addItem(NSMenuItem.separator())
        }

        let loginItem = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(loginItem)

        let openLogs = NSMenuItem(title: "打开日志目录", action: #selector(openLogsFolder), keyEquivalent: "l")
        openLogs.target = self
        menu.addItem(openLogs)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func openMainWindowTapped() {
        onOpenMainWindow?()
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            // Silently ignore if running outside /Applications without approval
        }
    }

    @objc private func openLogsFolder() {
        let dir = RunLog.defaultLogsDir()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
