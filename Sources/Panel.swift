import SwiftUI
import UniformTypeIdentifiers

let pink = Color(red: 1, green: 0.36, blue: 0.62)

struct Panel: View {
    @ObservedObject var mixer: Mixer
    /// Nil in the window itself.
    var openWindow: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MySound").font(.headline)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    if let openWindow { Button("Open Window", action: openWindow) }
                    Button("Sound Settings…") { open("x-apple.systempreferences:com.apple.Sound-Settings.extension") }
                    Divider()
                    Button("Quit MySound") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.secondary)
                .accessibilityLabel("More")
            }

            if mixer.permission != .granted {
                Notice(icon: "lock", text: "Allow System Audio Recording so MySound can change the volume of apps. Nothing is saved.",
                       action: mixer.permission == .unknown ? "Allow" : "Open") {
                    if mixer.permission == .unknown { mixer.requestPermission() } else {
                        open("x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")
                    }
                }
            }
            if let problem = mixer.problem { Notice(icon: "exclamationmark.triangle", text: problem) }

            VStack(spacing: 0) {
                EndpointRow(endpoint: mixer.output)
                Divider().padding(.leading, 44)
                EndpointRow(endpoint: mixer.input)
                Divider().padding(.leading, 44)
                EndpointRow(endpoint: mixer.effects)
            }
            .card()

            HStack {
                Text("Apps").font(.subheadline.weight(.semibold))
                Spacer()
                AddMenu(mixer: mixer)
            }
            if mixer.apps.isEmpty {
                Text("Apps show up here when they play something. Add one to pin it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
            } else if mixer.apps.count > 8 {
                ScrollView { rows }.frame(height: 8.5 * AppRow.height).card()
            } else {
                rows.card()
            }
        }
        .padding(14)
        .frame(width: 400)
        .onAppear { mixer.refresh() }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(mixer.apps) { app in
                if app.id != mixer.apps.first?.id { Divider().padding(.leading, 44) }
                AppRow(mixer: mixer, app: app)
            }
        }
    }

    private var status: String {
        let names = mixer.apps.filter(\.playing).map(\.settings.name)
        return switch names.count {
        case 0: "Nothing is playing"
        case 1, 2: "\(names.joined(separator: " and ")) playing"
        default: "\(names.count) apps playing"
        }
    }

    private func open(_ link: String) { NSWorkspace.shared.open(URL(string: link)!) }
}

private struct EndpointRow: View {
    @ObservedObject var endpoint: Endpoint

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).frame(width: 24).foregroundStyle(pink)
            VStack(alignment: .leading, spacing: 1) {
                Text(endpoint.title).lineLimit(1)
                Menu {
                    ForEach(endpoint.devices) { device in
                        Toggle(device.name, isOn: Binding(get: { device.id == endpoint.device }, set: { _ in endpoint.select(device.id) }))
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(name).lineLimit(1)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .font(.caption).foregroundStyle(.secondary).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel("\(endpoint.title) device").accessibilityValue(name)
            }
            .frame(width: 136, alignment: .leading)
            if endpoint.volume != nil || endpoint.canMute {
                MuteButton(name: endpoint.title, muted: endpoint.muted, microphone: endpoint.kind == .input) { endpoint.toggleMute() }
            }
            if let volume = endpoint.volume {
                Fader(name: endpoint.title, value: volume, muted: endpoint.muted) { endpoint.setVolume($0) }
            } else {
                Text("No volume control").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private var name: String { endpoint.devices.first { $0.id == endpoint.device }?.name ?? "No device" }

    private var icon: String {
        switch endpoint.kind {
        case .output: "hifispeaker.fill"
        case .input: "mic.fill"
        case .effects: "bell.fill"
        }
    }
}

private struct AppRow: View {
    static let height: CGFloat = 41
    let mixer: Mixer
    let app: AppItem
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.settings.path)).resizable().frame(width: 24, height: 24)
            HStack(spacing: 4) {
                Text(app.settings.name).lineLimit(1).truncationMode(.tail).help(app.settings.name)
                Spacer(minLength: 0)
                Button { mixer.togglePin(app.id) } label: {
                    Image(systemName: app.settings.pinned ? "pin.fill" : "pin").font(.system(size: 11))
                        .foregroundStyle(app.settings.pinned ? pink : .secondary)
                        .frame(width: 18, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain).opacity(app.settings.pinned || hovering ? 1 : 0.35)
                .help(app.settings.pinned ? "Unpin" : "Pin to the top")
                .accessibilityLabel(app.settings.pinned ? "Unpin \(app.settings.name)" : "Pin \(app.settings.name)")
            }
            .frame(width: 136)
            MuteButton(name: app.settings.name, muted: app.settings.muted) { mixer.toggleMute(app.id) }
            Fader(name: app.settings.name, value: app.settings.volume, muted: app.settings.muted) { mixer.setVolume(app.id, $0) }
        }
        .padding(.horizontal, 10).frame(height: Self.height)
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}

private struct MuteButton: View {
    let name: String
    let muted: Bool
    var microphone = false
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: microphone ? (muted ? "mic.slash.fill" : "mic.fill") : (muted ? "speaker.slash.fill" : "speaker.wave.2.fill"))
                .font(.system(size: 12)).foregroundStyle(muted ? pink : .secondary)
                .frame(width: 22, height: 22).contentShape(.rect)
        }
        .buttonStyle(.plain).help(muted ? "Unmute" : "Mute")
        .accessibilityLabel(muted ? "Unmute \(name)" : "Mute \(name)")
    }
}

/// The system slider turns gray while another app is active, so this one is drawn by hand.
private struct Fader: View {
    let name: String
    let value: Float
    let muted: Bool
    let change: (Float) -> Void
    private let knob: CGFloat = 16

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { area in
                let range = area.size.width - knob
                let x = range * CGFloat(min(1, max(0, value)))
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.14)).frame(height: 5)
                    Capsule().fill(muted ? Color.secondary.opacity(0.5) : pink).frame(width: x + knob / 2, height: 5)
                    Circle().fill(.white).shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
                        .frame(width: knob, height: knob).offset(x: x)
                }
                .frame(maxHeight: .infinity).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    // Whole percents, so 0 and 100 are easy to hit.
                    let new = Float(min(1, max(0, (drag.location.x - knob / 2) / range)))
                    change((new * 100).rounded() / 100)
                })
            }
            .frame(height: 22)
            Text("\(Int((value * 100).rounded()))%").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { Double(value) }, set: { change(Float($0)) }), in: 0...1, step: 0.05) { Text("\(name) volume") }
        }
    }
}

private struct AddMenu: View {
    let mixer: Mixer

    var body: some View {
        Menu {
            ForEach(mixer.candidates, id: \.url) { app in
                Button { mixer.add(app.url) } label: {
                    Image(nsImage: small(NSWorkspace.shared.icon(forFile: app.url.path)))
                    Text(app.name)
                }
            }
            Divider()
            Button("Choose…", action: choose)
        } label: {
            Label("Add App", systemImage: "plus").font(.caption)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.secondary)
    }

    private func small(_ icon: NSImage) -> NSImage {
        let copy = icon.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        NSApp.activate()
        if panel.runModal() == .OK { panel.urls.forEach(mixer.add) }
    }
}

private struct Notice: View {
    let icon, text: String
    var action: String?
    var run: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action { Button(action, action: run).controlSize(.small) }
        }
        .font(.callout).padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(pink.opacity(0.16), in: .rect(cornerRadius: 10))
    }
}

private extension View {
    func card() -> some View {
        background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12)).clipShape(.rect(cornerRadius: 12))
    }
}
