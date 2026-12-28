import CoreAudio
import CoreFoundation
import Darwin
import Foundation

/// Manages the bundled macOS AudioServerPlugIn virtual loopback audio driver ("DIT 的声音采集").
public enum LiveAudioDriverManager {
    public static let driverBundleName = "DITAudioCapture.driver"
    public static let ditAudioCaptureUID = "io.github.ditautoimport.audio.capture"
    public static let ditAudioCaptureName = "DIT 的声音采集"
    public static let installedDriverPath = "/Library/Audio/Plug-Ins/HAL/DITAudioCapture.driver"

    public static var isInstalledOnDisk: Bool {
        FileManager.default.fileExists(atPath: installedDriverPath)
    }

    public static func isLoaded(in devices: [LiveAudioDevice]) -> Bool {
        devices.contains {
            $0.id == ditAudioCaptureUID || $0.name == ditAudioCaptureName
        }
    }

    /// Finds the bundled `DITAudioCapture.driver` inside the `.app` bundle or development build directory.
    public static func bundledDriverURL() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("AudioDriver/\(driverBundleName)"))
            candidates.append(res.appendingPathComponent(driverBundleName))
        }
        let execDir = Bundle.main.bundleURL.deletingLastPathComponent()
        candidates.append(execDir.appendingPathComponent(driverBundleName))
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("build/\(driverBundleName)"))
        for url in candidates where fm.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    /// Installs `DITAudioCapture.driver` into `/Library/Audio/Plug-Ins/HAL` via standard macOS admin prompt
    /// and restarts `coreaudiod`. Must be called on a background queue (blocks until user finishes auth).
    public static func install() -> Result<String, Error> {
        guard let src = bundledDriverURL() else {
            return .failure(DriverError.bundleNotFound)
        }
        let srcEsc = shellSingleQuote(src.path)
        let dstEsc = shellSingleQuote(installedDriverPath)
        let cmd = """
        rm -rf \(dstEsc) && cp -R \(srcEsc) \(dstEsc) && chown -R root:wheel \(dstEsc) && chmod -R a+rX \(dstEsc) && (xattr -dr com.apple.quarantine \(dstEsc) 2>/dev/null || true) && (launchctl kickstart -kp system/com.apple.audio.coreaudiod 2>/dev/null || killall coreaudiod 2>/dev/null || true)
        """
        switch runAdminShell(cmd) {
        case .failure(let err):
            return .failure(err)
        case .success:
            Thread.sleep(forTimeInterval: 1.8)
            let devices = LiveAudioDevice.devices()
            if isLoaded(in: devices) {
                return .success("已安装并加载「\(ditAudioCaptureName)」，可直接用于抖音直播伴侣输入")
            }
            return .success("驱动已写入系统目录；若列表暂未出现「\(ditAudioCaptureName)」，请稍候刷新或重启 Mac（若 macOS 安全策略拦截自签名 HAL 驱动，可继续使用 Pro Tools Audio Bridge 2-A）")
        }
    }

    /// Uninstalls `DITAudioCapture.driver` from `/Library/Audio/Plug-Ins/HAL` via standard macOS admin prompt.
    public static func uninstall() -> Result<String, Error> {
        guard isInstalledOnDisk else {
            return .success("系统未安装「\(ditAudioCaptureName)」驱动")
        }
        let dstEsc = shellSingleQuote(installedDriverPath)
        let cmd = """
        rm -rf \(dstEsc) && (launchctl kickstart -kp system/com.apple.audio.coreaudiod 2>/dev/null || killall coreaudiod 2>/dev/null || true)
        """
        switch runAdminShell(cmd) {
        case .failure(let err):
            return .failure(err)
        case .success:
            Thread.sleep(forTimeInterval: 1.5)
            return .success("已卸载「\(ditAudioCaptureName)」驱动")
        }
    }

    private static func shellSingleQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func runAdminShell(_ shellCommand: String) -> Result<Void, Error> {
        let escapedForAppleScript = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                return .success(())
            }
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if errText.contains("-128") || errText.localizedCaseInsensitiveContains("cancel") {
                return .failure(DriverError.userCancelled)
            }
            return .failure(DriverError.commandFailed(errText.isEmpty ? "退出码 \(proc.terminationStatus)" : errText))
        } catch {
            return .failure(error)
        }
    }

    public enum DriverError: LocalizedError {
        case bundleNotFound
        case userCancelled
        case commandFailed(String)

        public var errorDescription: String? {
            switch self {
            case .bundleNotFound:
                return "应用包内未找到 DITAudioCapture.driver，请重新打包或从 DMG 安装脚本安装。"
            case .userCancelled:
                return "已取消管理员授权。"
            case .commandFailed(let detail):
                return "驱动操作失败：\(detail)"
            }
        }
    }
}
