import AppKit
import Carbon.HIToolbox
import SwiftUI

struct BarView: View {
    @ObservedObject var agent: Agent
    var hide: () -> Void
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !agent.trusted {
                Text("SpaceDive needs your permission").font(.headline)
                Text("Turn on SpaceDive in the Accessibility list. This lets it read the screen and click for you.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                    Button("Open Settings", action: App.askForPermission).buttonStyle(.borderedProminent)
                }
            } else if let what = agent.approval {
                Text("Allow this? \(what)").fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Don't allow") { agent.decide(false) }
                    Button("Allow") { agent.decide(true) }.buttonStyle(.borderedProminent)
                }
            } else if agent.running {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(agent.status).lineLimit(2)
                    Spacer()
                    Button("Stop") { agent.stop() }.help("Or press Escape twice")
                }
            } else {
                if !agent.status.isEmpty {
                    Text(agent.status).foregroundStyle(.secondary).textSelection(.enabled)
                        .lineLimit(8).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    TextField(agent.listening ? "Listening…" : "What should I do?", text: $agent.draft)
                        .textFieldStyle(.plain).font(.title3).focused($typing)
                        .onSubmit { agent.submit() }
                        .onExitCommand { agent.listening ? agent.stopListening() : hide() }
                        .onAppear { typing = true }
                    Button { agent.listening ? agent.submit() : agent.listen() } label: {
                        Image(systemName: agent.listening ? "mic.fill" : "mic").font(.title3)
                            .foregroundStyle(agent.listening ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(agent.listening ? "Finish speaking" : "Speak")
                    .help("Speak (Option-Shift-Space)")
                    Button { NSApp.terminate(nil) } label: {
                        Image(systemName: "power").font(.title3).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Quit SpaceDive")
                    .help("Quit SpaceDive (Command-Q)")
                }
            }
        }
        .padding(16)
        .frame(width: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.12)))
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

/// Floats over everything and takes typing without taking focus away from the app being controlled.
final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init(_ view: some View) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 320),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: view)
    }

    func show() {
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.screens[0]).visibleFrame
        setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.minY + 20))
        makeKeyAndOrderFront(nil)
    }
}

/// The ring drawn around whatever is about to be clicked or is being pointed at.
final class Ring: NSWindow {
    private struct Mark: View {
        let size: CGSize, note: String
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 8).stroke(.orange, lineWidth: 3)
                    .frame(width: size.width, height: size.height)
                if !note.isEmpty {
                    Text(note).foregroundStyle(.black).padding(8)
                        .background(.orange, in: RoundedRectangle(cornerRadius: 8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    /// `rect` uses Accessibility coordinates, with the origin at the top left of the main screen.
    func mark(_ rect: CGRect?, _ note: String) {
        guard let rect, rect.width > 0, let main = NSScreen.screens.first else { return orderOut(nil) }
        let r = rect.insetBy(dx: -4, dy: -4)
        let noteHeight: CGFloat = note.isEmpty ? 0 : 120
        let size = NSSize(width: max(r.width, note.isEmpty ? 0 : 300) + 6, height: r.height + noteHeight + 6)
        setFrame(NSRect(x: r.minX - 3, y: main.frame.height - r.minY + 3 - size.height, width: size.width, height: size.height), display: false)
        contentView = NSHostingView(rootView: Mark(size: r.size, note: note))
        orderFrontRegardless()
    }
}

@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let agent = Agent()
    private let ring = Ring()
    private lazy var bar: BarPanel = BarPanel(BarView(agent: agent, hide: { [weak self] in self?.bar.orderOut(nil) }))
    private let menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var hotKey: EventHotKeyRef?
    private var lastEscape = Date.distantPast

    func applicationDidFinishLaunching(_: Notification) {
        menuItem.button?.image = NSImage(systemSymbolName: "cursorarrow.rays", accessibilityDescription: "SpaceDive")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open SpaceDive (⌥⇧Space)", action: #selector(toggle), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menuItem.menu = menu

        agent.hideBar = { [weak self] in $0 ? self?.bar.orderOut(nil) : self?.bar.show() }
        agent.highlight = { [weak self] in self?.ring.mark($0, $1) }
        registerHotKey()
        bar.show()
        waitForPermission()
    }

    #if DEV
    /// --run "task" [file]: do one task, log each step and quit.
    private func runFromCommandLine() {
        let args = CommandLine.arguments
        guard args.count > 2, args[1] == "--run" else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        args[2].isEmpty ? agent.listen() : agent.run(args[2])
        Task {
            var last = ""
            while agent.running || agent.listening {
                let now = agent.listening ? "heard: \(agent.draft)" : agent.approval.map { "ASKING: \($0)" } ?? agent.status
                if now != last { print(now); last = now }
                try? await Task.sleep(for: .milliseconds(50))
            }
            print("RESULT: \(agent.status)")
            NSApp.terminate(nil)
        }
    }
    #endif

    /// The first call adds SpaceDive to the Accessibility list, so the user only has to flip its switch.
    static func askForPermission() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Key monitoring only works if it starts after permission is granted, so it waits too.
    private func waitForPermission() {
        Task {
            while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(1)) }
            agent.trusted = true
            watchUser()
            bar.show()
            #if DEV
            runFromCommandLine()
            #endif
        }
    }

    func applicationWillTerminate(_: Notification) { agent.brain.stop() }

    /// One shortcut for everything: open the bar, then speak, then run, then stop.
    @objc func toggle() {
        ring.orderOut(nil)
        if agent.running { agent.stop() }
        else if agent.listening { agent.submit() }
        else if bar.isVisible, bar.isKeyWindow { agent.listen() }
        else { bar.show() }
    }

    private func watchUser() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
        NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] e in
            if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == Input.tag { return }
            MainActor.assumeIsolated {
                self?.agent.userDidInput()
                if e.type == .leftMouseDown, self?.agent.running == false { self?.ring.orderOut(nil) }
                if e.type == .keyDown { self?.escape(e) }
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                self?.escape(e)
                if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "q" { NSApp.terminate(nil) }
            }
            return e
        }
    }

    private func escape(_ e: NSEvent) {
        guard e.keyCode == 53 else { return }
        if Date().timeIntervalSince(lastEscape) < 0.6 { agent.stop(); ring.orderOut(nil) }
        lastEscape = Date()
    }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            MainActor.assumeIsolated { Unmanaged<App>.fromOpaque(me!).takeUnretainedValue().toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey | shiftKey), EventHotKeyID(signature: 0x5344_4956, id: 1),
                            GetApplicationEventTarget(), 0, &hotKey)
    }
}
