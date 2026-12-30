import AppKit
import CoreAudio

/// Browsers play sound from helper processes. This gives the app that owns a helper.
/// It is a private macOS function: no public function does this for Safari.
@_silgen_name("responsibility_get_pid_responsible_for_pid")
private func responsiblePID(_ pid: pid_t) -> pid_t

/// One app whose sound we capture. It stays valid when the app closes and opens again.
package struct AudioApp: Hashable, Sendable {
    package let name: String
    package let bundleID: String

    /// The app does not have to be open.
    package init(name: String, bundleID: String) {
        self.name = name
        self.bundleID = bundleID
    }

    /// The open apps that have a Dock icon, without this app.
    package static func openApps() -> [AudioApp] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }
        let found = apps.compactMap { app in
            app.bundleIdentifier.map { AudioApp(name: app.localizedName ?? $0, bundleID: $0) }
        }
        return Set(found).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// `query`: a full name, a bundle ID, or a part of a name.
    package init(matching query: String) throws {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0.bundleIdentifier != nil }
        let exact = apps.filter {
            [$0.localizedName, $0.bundleIdentifier].contains { $0?.caseInsensitiveCompare(query) == .orderedSame }
        }
        let found = exact.isEmpty
            ? apps.filter { $0.activationPolicy == .regular && $0.localizedName?.localizedCaseInsensitiveContains(query) == true }
            : exact
        let names = Set(found.compactMap(\.localizedName)).sorted()
        guard let app = found.first, let bundleID = app.bundleIdentifier else {
            let open = Set(apps.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)).sorted()
            throw AppError("The app \"\(query)\" is not open. Open apps: \(open.joined(separator: ", "))")
        }
        guard Set(found.compactMap(\.bundleIdentifier)).count == 1 else {
            throw AppError("More than one app matches \"\(query)\": \(names.joined(separator: ", "))")
        }
        name = app.localizedName ?? bundleID
        self.bundleID = bundleID
    }

    /// The Core Audio objects of the app and its helpers.
    func audioProcesses() -> Set<AudioObjectID> {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        return Set(Self.allProcesses().filter { object in
            guard let pid = Self.pid(of: object) else { return false }
            return pids.contains(pid) || pids.contains(responsiblePID(pid))
        })
    }

    private static func allProcesses() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = globalAddress(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func pid(of object: AudioObjectID) -> pid_t? {
        var address = globalAddress(kAudioProcessPropertyPID)
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &pid) == noErr ? pid : nil
    }
}

func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}
