import AppKit
import CoreAudio

/// What is remembered about an app, by bundle identifier.
struct AppSettings: Codable, Equatable {
    var name: String
    var path: String
    var volume: Float = 1
    var muted = false
    var pinned = false

    var isDefault: Bool { volume == 1 && !muted && !pinned }
}

struct AppItem: Identifiable, Equatable {
    let id: String
    var settings: AppSettings
    var playing: Bool
}

/// Pinned apps first, each group by name so rows don't jump around while apps start and stop playing.
func listed(_ apps: [String: AppSettings], recent: Set<String>, playing: Set<String>) -> [AppItem] {
    apps.filter { $0.value.pinned || recent.contains($0.key) }
        .map { AppItem(id: $0.key, settings: $0.value, playing: playing.contains($0.key)) }
        .sorted {
            if $0.settings.pinned != $1.settings.pinned { return $0.settings.pinned }
            let order = $0.settings.name.localizedStandardCompare($1.settings.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
}

/// Apps inside another app's bundle, like browser helpers, belong to the outer one.
func outermostApp(_ path: String) -> String? {
    let parts = path.components(separatedBy: "/")
    guard let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
    return parts[...index].joined(separator: "/")
}

@MainActor
final class Mixer: ObservableObject {
    @Published private(set) var apps: [AppItem] = []
    @Published private(set) var permission = Permission.current
    @Published private(set) var problem: String?
    let output = Endpoint(.output), input = Endpoint(.input), effects = Endpoint(.effects)

    private struct Owner { let id, name, path: String }

    private var settings: [String: AppSettings]
    private var owners: [AudioObjectID: Owner] = [:]
    private var playing: Set<AudioObjectID> = []
    /// Unpinned apps stay listed until they quit once they have played something.
    private var recent: Set<String> = []
    private var listListener: Listener?
    private var launchObserver: NSObjectProtocol?
    private var processListeners: [AudioObjectID: Listener] = [:]
    private var saving, rechecking: DispatchWorkItem?
    private lazy var engine = Engine { [weak self] in self?.problem = $0 }

    init() {
        let data = UserDefaults.standard.data(forKey: "apps")
        settings = data.flatMap { try? JSONDecoder().decode([String: AppSettings].self, from: $0) } ?? [:]
        listListener = Listener(.system, Property(kAudioHardwarePropertyProcessObjectList)) { [weak self] in self?.refreshProcesses() }
        // A process can show up in Core Audio before macOS knows which app it is.
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshProcesses() } }
        output.deviceChanged = { [weak self] in self?.apply() }
        refreshProcesses()
    }

    // MARK: Changing apps

    func setVolume(_ id: String, _ volume: Float) {
        change(id) {
            $0.volume = volume
            if volume > 0 { $0.muted = false }
        }
    }

    func toggleMute(_ id: String) { change(id) { $0.muted.toggle() } }
    func togglePin(_ id: String) { change(id) { $0.pinned.toggle() } }

    /// Pins an app that hasn't played anything yet.
    func add(_ url: URL) {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return }
        if settings[id] == nil { settings[id] = AppSettings(name: Self.name(of: url), path: url.path) }
        change(id) { $0.pinned = true }
    }

    /// Open apps that aren't in the list.
    var candidates: [(name: String, url: URL)] {
        NSWorkspace.shared.runningApplications
            .filter { app in
                app.activationPolicy == .regular && app.processIdentifier != getpid()
                    && !apps.contains { $0.id == app.bundleIdentifier }
            }
            .compactMap { app in app.bundleURL.map { (Self.name(of: $0), $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func change(_ id: String, _ edit: (inout AppSettings) -> Void) {
        guard var app = settings[id] else { return }
        edit(&app)
        settings[id] = app
        if gain(volume: app.volume, muted: app.muted) != 1, permission == .unknown { requestPermission() }
        apply()
        save()
    }

    // MARK: Permission

    func requestPermission() {
        Permission.request { [weak self] in self?.refresh() }
    }

    /// Catches what macOS doesn't announce, when the list is opened.
    func refresh() {
        permission = Permission.current
        [output, input, effects].forEach { $0.refreshLevel() }
        apply()
    }

    func quit() {
        saving?.perform()
        engine.stop()
    }

    // MARK: Processes

    private func refreshProcesses() {
        let processes = Set(AudioObjectID.system.values(Property(kAudioHardwarePropertyProcessObjectList)))
        owners = owners.filter { processes.contains($0.key) }
        processListeners = processListeners.filter { processes.contains($0.key) }
        for process in processes where processListeners[process] == nil {
            guard let owner = Self.owner(of: process) else { continue }
            owners[process] = owner
            processListeners[process] = Listener(process, Property(kAudioProcessPropertyIsRunning)) { [weak self] in
                self?.refreshPlaying()
            }
        }
        refreshPlaying()
    }

    /// macOS only announces when a process starts or stops using audio at all. An app that is already using
    /// the microphone can start playing unannounced, so this looks again while anything is in use.
    private func recheck() {
        rechecking?.cancel()
        rechecking = nil
        guard owners.keys.contains(where: { $0.value(Property(kAudioProcessPropertyIsRunning), as: UInt32.self) == 1 }) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if processesPlaying() != playing { refreshPlaying() } else { recheck() }
        }
        rechecking = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func processesPlaying() -> Set<AudioObjectID> {
        Set(owners.keys.filter { $0.value(Property(kAudioProcessPropertyIsRunningOutput), as: UInt32.self) == 1 })
    }

    private func refreshPlaying() {
        defer { recheck() }
        playing = processesPlaying()
        for process in playing {
            guard let owner = owners[process] else { continue }
            recent.insert(owner.id)
            var app = settings[owner.id] ?? AppSettings(name: owner.name, path: owner.path)
            app.name = owner.name
            app.path = owner.path
            settings[owner.id] = app
        }
        recent.formIntersection(owners.values.map(\.id))
        apply()
    }

    private func apply() {
        let playingApps = Set(playing.compactMap { owners[$0]?.id })
        let list = listed(settings, recent: recent, playing: playingApps)
        if list != apps { apps = list }

        guard permission == .granted else { return engine.apply([:], output: nil) }
        var plans: [String: Plan] = [:]
        for (process, owner) in owners.sorted(by: { $0.key < $1.key }) {
            guard let app = settings[owner.id] else { continue }
            plans[owner.id, default: Plan(processes: [], gain: gain(volume: app.volume, muted: app.muted),
                                          playing: playingApps.contains(owner.id))].processes.append(process)
        }
        engine.apply(plans, output: output.device.string(Property(kAudioDevicePropertyDeviceUID)))
    }

    private func save() {
        saving?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let kept = settings.filter { !$0.value.isDefault }
            if let data = try? JSONEncoder().encode(kept) { UserDefaults.standard.set(data, forKey: "apps") }
            saving = nil
        }
        saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private static func name(of url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private static let responsible: (@convention(c) (pid_t) -> pid_t)? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
            .map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }

    /// The app a process makes sound for. Browsers and Electron apps play from a helper, and Safari from a
    /// system service, but macOS knows which app is responsible for each.
    private static func owner(of process: AudioObjectID) -> Owner? {
        guard let pid = process.value(Property(kAudioProcessPropertyPID), as: pid_t.self), pid != getpid() else { return nil }
        let parent = responsible?(pid) ?? pid
        guard let app = NSRunningApplication(processIdentifier: parent > 0 ? parent : pid), var url = app.bundleURL,
              app.processIdentifier != getpid(), !url.path.hasPrefix("/System/Library/") else { return nil }
        // Simulator is inside Xcode but is an app of its own.
        if app.activationPolicy != .regular, let outer = outermostApp(url.path) { url = URL(fileURLWithPath: outer) }
        guard url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return Owner(id: id, name: name(of: url), path: url.path)
    }
}
