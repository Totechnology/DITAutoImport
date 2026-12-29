import Foundation
import AppKit
import Network
@preconcurrency import Dispatch
import DITCore

/// Standalone LAN remote control bridge for external switcher apps (Android / iOS / web).
///
/// Design constraints:
/// - Purely additive: talks to `LiveStudio` only through its existing public/internal API
///   (`handle`, `setFollow`, `muteTrack`, `soloTrack`, `mix` properties, etc.) on the main actor.
/// - Disabled by default. Enabled only via the status-bar menu or explicit user preference.
/// - PIN required on every status/command call (`/api/ping` is unauthenticated for discovery).
/// - Never exposes internet-facing ports; do NOT forward this port via frp / router NAT.
@MainActor
final class LiveRemoteControlServer: NSObject {
    static let shared = LiveRemoteControlServer()
    nonisolated static let defaultPort: UInt16 = 47832

    private let enabledKey = "liveRemoteEnabled"
    private let pinKey = "liveRemotePIN"

    private weak var studio: LiveStudio?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "io.github.ditautoimport.live-remote", qos: .userInitiated)
    private(set) var isRunning = false
    private(set) var lastError: String?

    private override init() {
        super.init()
    }

    nonisolated var pin: String {
        if let envPin = ProcessInfo.processInfo.environment["DIT_REMOTE_PIN"], envPin.count >= 4 {
            return envPin
        }
        let defaults = UserDefaults.standard
        let existing = defaults.string(forKey: pinKey) ?? ""
        if existing.count == 6 { return existing }
        let fresh = String(format: "%06d", Int.random(in: 0...999_999))
        defaults.set(fresh, forKey: pinKey)
        return fresh
    }

    var isEnabledPreference: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    nonisolated var activePort: UInt16 {
        if let env = ProcessInfo.processInfo.environment["DIT_REMOTE_PORT"], let p = UInt16(env), p > 0 {
            return p
        }
        return Self.defaultPort
    }

    /// Called once from AppDelegate after the live studio exists.
    func attach(studio: LiveStudio) {
        self.studio = studio
        restoreSavedStateIfNeeded()
    }

    private func restoreSavedStateIfNeeded() {
        if isEnabledPreference || ProcessInfo.processInfo.environment["DIT_REMOTE_AUTOSTART"] == "1" {
            start()
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        if enabled {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let portNum = activePort
        guard let nwPort = NWEndpoint.Port(rawValue: portNum) else {
            lastError = "端口无效"
            return
        }
        do {
            let l = try NWListener(using: params, on: nwPort)
            l.service = NWListener.Service(name: "DIT-Remote", type: "_ditremote._tcp")
            listener = l
            lastError = nil
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.lastError = nil
                    case .failed(let err):
                        self.isRunning = false
                        self.lastError = err.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                guard let self else { conn.cancel(); return }
                self.queue.async {
                    self.serveConnection(conn)
                }
            }
            l.start(queue: queue)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    func regeneratePIN() {
        let fresh = String(format: "%06d", Int.random(in: 0...999_999))
        UserDefaults.standard.set(fresh, forKey: pinKey)
    }

    // MARK: - Menu integration (called from StatusMenu via closure)

    func populateMenu(_ menu: NSMenu) {
        let header = NSMenuItem(title: "局域网遥控（手机导播台）", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let toggle = NSMenuItem(title: "开启局域网遥控（仅限同一 Wi-Fi）", action: #selector(toggleRemote(_:)), keyEquivalent: "")
        toggle.target = self
        toggle.state = isRunning || isEnabledPreference ? .on : .off
        menu.addItem(toggle)

        if isRunning {
            let ip = Self.primaryLANIPAddress() ?? "本机 IP 未知"
            let addr = "地址：http://\(ip):\(activePort)（点击复制）"
            let addrItem = NSMenuItem(title: addr, action: #selector(copyAddress(_:)), keyEquivalent: "")
            addrItem.target = self
            menu.addItem(addrItem)

            let pinItem = NSMenuItem(title: "PIN 码：\(pin)（点击复制）", action: #selector(copyPIN(_:)), keyEquivalent: "")
            pinItem.target = self
            menu.addItem(pinItem)

            let regen = NSMenuItem(title: "重新生成 PIN 码", action: #selector(regeneratePINMenu(_:)), keyEquivalent: "")
            regen.target = self
            menu.addItem(regen)
        } else if let err = lastError {
            let errItem = NSMenuItem(title: "启动失败：\(err)", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
        } else {
            let hint = NSMenuItem(title: "默认关闭，开启后请保持 Mac 与手机同 Wi-Fi", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }

        let warn = NSMenuItem(title: "安全提示：请勿通过 frp/端口映射暴露到公网", action: nil, keyEquivalent: "")
        warn.isEnabled = false
        menu.addItem(warn)
    }

    @objc private func toggleRemote(_ sender: NSMenuItem) {
        setEnabled(!(isRunning || isEnabledPreference))
    }

    @objc private func copyAddress(_ sender: NSMenuItem) {
        let ip = Self.primaryLANIPAddress() ?? ""
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("http://\(ip):\(activePort)", forType: .string)
    }

    @objc private func copyPIN(_ sender: NSMenuItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pin, forType: .string)
    }

    @objc private func regeneratePINMenu(_ sender: NSMenuItem) {
        regeneratePIN()
    }

    nonisolated static func primaryLANIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: ifaddr, next: { $0?.pointee.ifa_next }) {
            guard let interface = ptr, let addrPtr = interface.pointee.ifa_addr else { continue }
            if Int32(addrPtr.pointee.sa_family) != AF_INET { continue }
            let flags = Int32(interface.pointee.ifa_flags)
            if (flags & IFF_UP) == 0 || (flags & IFF_LOOPBACK) != 0 { continue }
            let name = String(cString: interface.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let saLen = socklen_t(addrPtr.pointee.sa_len)
            if getnameinfo(addrPtr, saLen, &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                let candidate = String(cString: hostname)
                if name == "en0" { return candidate }
                if address == nil { address = candidate }
            }
        }
        return address
    }

    // MARK: - Minimal HTTP/1.1 server (runs entirely on `queue`, hops to MainActor for studio)

    private nonisolated struct Request {
        let method: String
        let path: String
        let queryToken: String?
        let headerToken: String?
        let body: Data
    }

    private nonisolated func serveConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        let timeout = DispatchWorkItem { conn.cancel() }
        queue.asyncAfter(deadline: .now() + 8, execute: timeout)
        readLoop(conn, buffer: Data(), timeout: timeout)
    }

    private nonisolated func readLoop(_ conn: NWConnection, buffer: Data, timeout: DispatchWorkItem) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if error != nil || data == nil || data!.isEmpty {
                timeout.cancel()
                conn.cancel()
                return
            }
            var next = buffer
            next.append(data!)
            guard next.count < 1_048_576 else { conn.cancel(); return }
            let headerSep = Data([13, 10, 13, 10])
            guard let range = next.range(of: headerSep) else {
                self.readLoop(conn, buffer: next, timeout: timeout)
                return
            }
            let headerData = next.subdata(in: 0..<range.lowerBound)
            guard let headerString = String(data: headerData, encoding: .utf8) else {
                self.respond(conn, status: 400, body: Data("Bad Request".utf8), timeout: timeout)
                return
            }
            var lines = headerString.components(separatedBy: "\r\n")
            let requestLine = lines.isEmpty ? "" : lines.removeFirst()
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.respond(conn, status: 400, body: Data("Bad Request".utf8), timeout: timeout)
                return
            }
            var contentLength = 0
            var headerToken: String?
            for line in lines {
                let kv = line.split(separator: ":", maxSplits: 1)
                guard kv.count == 2 else { continue }
                let key = kv[0].trimmingCharacters(in: .whitespaces).lowercased()
                let value = kv[1].trimmingCharacters(in: .whitespaces)
                if key == "content-length" { contentLength = Int(value) ?? 0 }
                if key == "x-dit-token" { headerToken = value }
            }
            let bodyStart = range.upperBound
            let expected = bodyStart + min(contentLength, 1_000_000)
            if next.count < expected {
                self.readLoop(conn, buffer: next, timeout: timeout)
                return
            }
            let body = next.subdata(in: bodyStart..<expected)
            let fullTarget = String(parts[1])
            let pathPart: String
            var queryToken: String?
            if let q = fullTarget.firstIndex(of: "?") {
                pathPart = String(fullTarget[..<q])
                let queryStr = String(fullTarget[fullTarget.index(after: q)...])
                for pair in queryStr.split(separator: "&") {
                    let kv = pair.split(separator: "=", maxSplits: 1)
                    if kv.count == 2 && kv[0] == "token" {
                        queryToken = String(kv[1]).removingPercentEncoding
                    }
                }
            } else {
                pathPart = fullTarget
            }
            let req = Request(
                method: String(parts[0]).uppercased(),
                path: pathPart,
                queryToken: queryToken,
                headerToken: headerToken,
                body: body
            )
            self.dispatchRequest(conn, req: req, timeout: timeout)
        }
    }

    private nonisolated func respond(_ conn: NWConnection, status: Int, body: Data, extraHeaders: [String] = [], timeout: DispatchWorkItem? = nil) {
        timeout?.cancel()
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        default: reason = "Bad Request"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: application/json; charset=utf-8\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Access-Control-Allow-Headers: Content-Type, X-DIT-Token\r\n"
        head += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        for h in extraHeaders { head += "\(h)\r\n" }
        head += "\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private nonisolated func dispatchRequest(_ conn: NWConnection, req: Request, timeout: DispatchWorkItem) {
        if req.method == "OPTIONS" {
            respond(conn, status: 200, body: Data("{}".utf8), timeout: timeout)
            return
        }
        if req.path == "/api/ping" || req.path == "/" {
            let info: [String: Any] = [
                "ok": true,
                "app": "DITAutoImport",
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.6.1",
                "port": activePort,
                "host": Host.current().localizedName ?? "Mac"
            ]
            respond(conn, status: 200, body: jsonData(info), timeout: timeout)
            return
        }

        let suppliedToken = req.headerToken ?? req.queryToken ?? ""
        guard !suppliedToken.isEmpty, suppliedToken == pin else {
            respond(conn, status: 401, body: jsonData(["ok": false, "error": "PIN 错误或未提供"]), timeout: timeout)
            return
        }

        let bodyJSON: [String: Any]
        if req.method == "POST" && !req.body.isEmpty {
            bodyJSON = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
        } else {
            bodyJSON = [:]
        }

        if req.path != "/api/status" && req.path != "/api/command" {
            respond(conn, status: 404, body: jsonData(["ok": false, "error": "路径不存在"]), timeout: timeout)
            return
        }

        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var payload = Data()
        nonisolated(unsafe) var httpStatus = 200
        let isCommand = (req.path == "/api/command" && req.method == "POST")
        if req.path == "/api/command" && req.method != "POST" {
            httpStatus = 405
            payload = jsonData(["ok": false, "error": "请使用 POST"])
        } else {
            Task { @MainActor in
                payload = self.executeOnMain(isCommand: isCommand, command: bodyJSON)
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 4)
        }
        respond(conn, status: httpStatus, body: payload, timeout: timeout)
    }

    private nonisolated func jsonData(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{\"ok\":false}".utf8)
    }

    private func finite(_ v: Double) -> Double { v.isFinite ? v : 0 }

    private func executeOnMain(isCommand: Bool, command: [String: Any]) -> Data {
        guard let studio else {
            return jsonData(["ok": false, "error": "直播引擎未就绪"])
        }
        if isCommand {
            applyCommand(command, studio: studio)
        }
        var result = snapshot(studio)
        result["ok"] = true
        return jsonData(result)
    }

    private func applyCommand(_ cmd: [String: Any], studio: LiveStudio) {
        let type = cmd["cmd"] as? String ?? ""
        switch type {
        case "key":
            if let keyStr = cmd["key"] as? String, let key = LiveKey(keyStr) {
                studio.handle(key)
            }
        case "mute":
            let track = cmd["track"] as? Int ?? -1
            let on = cmd["on"] as? Bool ?? false
            if (0...3).contains(track), track < studio.mix.strips.count {
                if !studio.mix.isRemoved(.builtIn(track)), studio.mix.strips[track].mute != on {
                    studio.muteTrack(track)
                }
            } else if track == 4 {
                studio.mix.desk.musicMute = on
            }
        case "solo":
            let track = cmd["track"] as? Int ?? -1
            let on = cmd["on"] as? Bool ?? false
            if (0...3).contains(track), track < studio.mix.strips.count,
               !studio.mix.isRemoved(.builtIn(track)), studio.mix.strips[track].solo != on {
                studio.soloTrack(track)
            }
        case "level":
            let track = cmd["track"] as? Int ?? -1
            let db = min(12, max(-60, cmd["db"] as? Double ?? 0))
            if (0...3).contains(track), track < studio.mix.strips.count,
               !studio.mix.isRemoved(.builtIn(track)) {
                studio.mix.strips[track].level = db
            }
        case "master":
            let db = min(12, max(-60, cmd["db"] as? Double ?? -3))
            studio.mix.master = db
        case "afv":
            let on = cmd["on"] as? Bool ?? true
            if studio.mix.desk.follow != on { studio.setFollow(on) }
        case "body":
            studio.handle(.body)
        case "record":
            let on = cmd["on"] as? Bool ?? false
            if on, !studio.recording, !studio.finishing {
                studio.startRecord()
            } else if !on, studio.recording {
                studio.stopRecord()
            }
        case "window":
            let index = cmd["index"] as? Int ?? 4
            let on = cmd["on"] as? Bool ?? false
            if index == 4 || index == 5, studio.outputs.contains(index) != on {
                studio.toggleWindow(index)
            }
        case "camera":
            let slot = cmd["slot"] as? Int ?? -1
            let on = cmd["on"] as? Bool ?? false
            guard (0...3).contains(slot) else { break }
            if on, !studio.running(slot), studio.assigned(slot) {
                studio.start(slot)
            } else if !on, studio.running(slot) {
                studio.stop(slot)
            }
        default:
            break
        }
    }

    private func snapshot(_ studio: LiveStudio) -> [String: Any] {
        let scene = studio.scene
        let layoutTag: String
        switch scene.layout {
        case .single: layoutTag = "single"
        case .inset: layoutTag = "inset"
        case .mosaic: layoutTag = "mosaic"
        }
        let meters = studio.meters.values.tracks.prefix(5).map { Double($0).isFinite ? Double($0) : 0 }
        let masterMeter = studio.meters.values.stereo.prefix(2).map { Double($0).isFinite ? Double($0) : 0 }
        var slotRunning: [Bool] = []
        var slotNames: [String] = []
        for i in 0..<4 {
            slotRunning.append(studio.running(i))
            slotNames.append(studio.name(i))
        }
        let stripLevels = studio.mix.strips.prefix(4).map { finite($0.level) }
        let stripMute = studio.mix.strips.prefix(4).map { $0.mute }
        let stripSolo = studio.mix.strips.prefix(4).map { $0.solo }
        let stripRemoved = (0..<4).map { studio.mix.isRemoved(.builtIn($0)) }
        return [
            "app": "DITAutoImport",
            "version": AppState.version,
            "primary": scene.primary,
            "inset": scene.inset,
            "layout": layoutTag,
            "layoutLabel": scene.layout.rawValue,
            "vertical": scene.vertical,
            "afv": studio.mix.desk.follow,
            "locked": studio.locked,
            "recording": studio.recording,
            "finishing": studio.finishing,
            "programReady": studio.programReady,
            "programFps": finite(studio.telemetry.programFPS),
            "fourth": studio.fourth,
            "outputs": studio.outputs.sorted(),
            "slotRunning": slotRunning,
            "slotNames": slotNames,
            "stripMute": stripMute,
            "stripSolo": stripSolo,
            "stripRemoved": stripRemoved,
            "stripLevels": stripLevels,
            "master": finite(studio.mix.master),
            "musicMute": studio.mix.desk.musicMute,
            "meters": meters,
            "masterMeter": masterMeter,
            "notice": studio.notice
        ]
    }
}
