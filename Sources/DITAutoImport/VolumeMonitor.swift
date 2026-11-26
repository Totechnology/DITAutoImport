import Foundation
import AppKit
import DITCore

struct MountedVolumeInfo: Equatable {
    let url: URL
    let name: String
    let uuid: String
    let capacityBytes: Int64
}

final class VolumeMonitor {
    var onNewVolume: ((MountedVolumeInfo) -> Void)?
    var onUnmountedVolume: ((String) -> Void)?

    private var timer: Timer?
    private var knownMountedPaths: Set<String> = []
    private var handledPaths: Set<String> = []
    private var mountObservers: [NSObjectProtocol] = []

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        let mountObs = nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pollVolumes()
        }
        let unmountObs = nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] note in
            if let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL {
                self?.handleUnmount(path: url.path)
            }
            self?.pollVolumes()
        }
        mountObservers = [mountObs, unmountObs]

        // Initial evaluation of already-mounted volumes
        pollVolumes()

        timer = Timer.scheduledTimer(withTimeInterval: DITConfig.volumePollIntervalSeconds, repeats: true) { [weak self] _ in
            self?.pollVolumes()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let nc = NSWorkspace.shared.notificationCenter
        for obs in mountObservers {
            nc.removeObserver(obs)
        }
        mountObservers.removeAll()
    }

    func activeRemovableVolumes() -> [MountedVolumeInfo] {
        currentRemovableVolumes()
    }

    private func handleUnmount(path: String) {
        knownMountedPaths.remove(path)
        handledPaths.remove(path)
        onUnmountedVolume?(path)
    }

    @objc private func pollVolumes() {
        let current = currentRemovableVolumes()
        let currentPaths = Set(current.map(\.url.path))

        // Detect unmounted
        let removed = knownMountedPaths.subtracting(currentPaths)
        for path in removed {
            handleUnmount(path: path)
        }

        knownMountedPaths = currentPaths

        for vol in current {
            let path = vol.url.path
            if !handledPaths.contains(path) {
                handledPaths.insert(path)
                onNewVolume?(vol)
            }
        }
    }

    private func currentRemovableVolumes() -> [MountedVolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeIsLocalKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsRootFileSystemKey,
            .volumeNameKey,
            .volumeUUIDStringKey,
            .volumeTotalCapacityKey
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return []
        }

        var result: [MountedVolumeInfo] = []
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let isLocal = vals.volumeIsLocal ?? false
            let isRoot = vals.volumeIsRootFileSystem ?? false
            let isRemovable = vals.volumeIsRemovable ?? false
            let isEjectable = vals.volumeIsEjectable ?? false

            guard isLocal && !isRoot && (isRemovable || isEjectable) else { continue }

            let name = vals.volumeName ?? url.lastPathComponent
            let uuid = vals.volumeUUIDString ?? url.path
            let cap = Int64(vals.volumeTotalCapacity ?? 0)
            result.append(MountedVolumeInfo(url: url, name: name, uuid: uuid, capacityBytes: cap))
        }
        return result
    }
}
