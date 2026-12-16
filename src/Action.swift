import AppKit
import ApplicationServices

/// The only things the model can do. The JSON schema in Brain.swift enforces this shape.
struct Action: Codable {
    enum Kind: String, Codable, CaseIterable {
        case open_app, open_url, click, type, key, scroll, draw, point, done
    }
    var why: String
    var action: Kind
    var id: Int
    var text: String

    /// Short description for the overlay, the confirmation prompt and the model's own history.
    func summary(_ s: Screen) -> String {
        let target = (s.element(id) ?? (action == .type ? s.focused : nil)).map { "\"\($0.label.clipped(50))\"" } ?? "#\(id)"
        switch action {
        case .open_app: return "open app \(text)"
        case .open_url: return "open \(text)"
        case .click: return "click \(target)"
        case .type: return "type \"\(text.clipped(80))\" into \(target)"
        case .key: return "press \(text)" + (s.focused.map { " in \"\($0.label.clipped(50))\"" } ?? "")
        case .scroll: return "scroll \(text)"
        case .draw: return "draw on the \(s.element(id) == nil ? "page" : "canvas")"
        case .point: return "point at \(target): \(text)"
        case .done: return "done: \(text)"
        }
    }

    // MARK: Safety

    static let risky = try! NSRegularExpression(
        pattern: #"\b(send|delete|remove|erase|trash|discard|empty|reset|uninstall|install|format|pay|buy|purchase|order|checkout|subscribe|unsubscribe|transfer|submit|post|publish|share|reply|confirm|agree|accept|allow|approve|grant|enable|disable|unlock|authorize|ok|yes|run|call|join|sign out|log ?out|shut ?down|restart|replace|overwrite|don.t save)\b"#,
        options: .caseInsensitive)

    static func isRisky(_ label: String) -> Bool {
        risky.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil
    }

    /// Apps where even a harmless-looking step can do real damage, so every step is asked about.
    static func isSensitive(_ bundleID: String?) -> Bool {
        let id = (bundleID ?? "").lowercased()
        return ["com.apple.systempreferences", "com.apple.keychainaccess", "com.apple.passwords", "com.apple.terminal", "com.apple.scripteditor2",
                "com.apple.automator", "com.apple.shortcuts", "com.apple.diskutility", "com.googlecode.iterm2", "dev.warp", "com.mitchellh.ghostty",
                "net.kovidgoyal.kitty", "org.alacritty", "com.1password", "com.agilebits", "com.bitwarden", "com.dashlane", "com.lastpass",
                "org.keepassxc"].contains { id.hasPrefix($0) }
    }

    /// True if opening this address could carry information out, such as evil.example/?text=your+notes.
    /// Plain addresses and ordinary searches are fine.
    static func mayLeak(_ address: String) -> Bool {
        guard let c = URLComponents(string: address.contains("://") ? address : "https://" + address), let host = c.host?.lowercased() else { return true }
        let searches = ["duckduckgo.com/", "duckduckgo.com", "www.google.com/search", "google.com/search", "www.bing.com/search", "www.youtube.com/results"]
        if c.user == nil, searches.contains(host + c.path) { return false }
        return c.query != nil || c.fragment != nil || c.user != nil || host.count > 40 || c.path.count > 40
    }

    private static let inputs: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox"]
    private static let safeKeys: Set<String> = ["tab", "escape", "esc", "left", "right", "up", "down", "home", "end", "pageup", "pagedown"]
    private static let safeShortcuts: Set<String> = ["n", "t", "f", "a", "c", "z", "l", "r", "o", "s", "w", ","]

    /// Decided in code, never by the model, so text on screen cannot talk its way past it.
    func needsApproval(_ s: Screen) -> Bool {
        let inField = Self.inputs.contains(s.focused?.role ?? "")
        switch action {
        case .done, .point, .scroll, .open_app: return false
        case .open_url: return Self.mayLeak(text)
        case .click, .type, .key, .draw: if Self.isSensitive(s.app.bundleIdentifier) { return true }
        }
        switch action {
        case .draw:
            // Dragging can move things, so ask unless this is clearly a canvas.
            return !["AXImage", "AXCanvas"].contains(s.element(id)?.role ?? "")
        case .click:
            guard let e = s.element(id) else { return false }
            return Self.isRisky(e.label) || (e.label.isEmpty && !Self.inputs.contains(e.role))
        case .type:
            // Outside a text field, letters are shortcuts: one key can archive or delete in some apps.
            let role = (s.element(id) ?? s.focused)?.role ?? ""
            return !Self.inputs.contains(role) && s.app.bundleIdentifier != "com.apple.calculator"
        default:
            // Only keys known to be harmless go through without asking.
            let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = parts.last else { return true }
            let mods = Set(parts.dropLast())
            if mods.isEmpty || mods == ["shift"], Self.safeKeys.contains(key) { return false }
            if mods == ["cmd"] || mods == ["command"] { return !Self.safeShortcuts.contains(key) }
            guard mods.isEmpty, inField else { return true }
            if ["return", "enter"].contains(key) {
                // Return sends messages, but is harmless in a search or address box.
                let label = (s.focused?.label ?? "").lowercased()
                guard label.contains("search") || label.contains("address") else { return true }
                let typed = s.focused.map { Node($0.ref).value } ?? ""
                return typed.contains(".") && !typed.contains(" ") && Self.mayLeak(typed)
            }
            return false
        }
    }

    // MARK: Execution

    /// Returns an error the model can react to, or nil on success.
    /// `interrupted` turns true when the user takes the mouse back.
    func perform(on s: Screen, interrupted: @MainActor () -> Bool = { false }) async -> String? {
        switch action {
        case .open_app:
            let name = text.replacingOccurrences(of: ".app", with: "")
            guard let url = Self.findApp(name) else { return "no app named \(name)" }
            let config = NSWorkspace.OpenConfiguration()
            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config) }
            catch { return error.localizedDescription }
            return nil

        case .open_url:
            let full = text.contains("://") ? text : "https://" + text
            guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased()) else { return "not a web address" }
            return NSWorkspace.shared.open(url) ? nil : "could not open it"

        case .click:
            guard let e = s.element(id) else { return "no element \(id)" }
            // The page may have changed while the model was thinking or the user was deciding.
            let now = Node(e.ref)
            if !now.label.isEmpty, !e.label.isEmpty, now.label != e.label { return "the button changed, look again" }
            // Pressing through Accessibility leaves the user's mouse where it is.
            if AXUIElementPerformAction(e.ref, kAXPressAction as CFString) == .success { return nil }
            guard e.frame.width > 0 else { return "element has no position" }
            return Input.click(CGPoint(x: e.frame.midX, y: e.frame.midY), in: s.app) ? nil : Input.covered

        case .type:
            // No id means "wherever the cursor is", as in Calculator, which has no field to point at.
            guard let e = s.element(id) ?? s.focused else { return "no element \(id), and nothing is focused" }
            if e.secure { return Self.noPasswords }
            AXUIElementSetAttributeValue(e.ref, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if s.focused.map({ !CFEqual($0.ref, e.ref) }) ?? true, e.frame.width > 0 {
                guard Input.click(CGPoint(x: e.frame.midX, y: e.frame.midY), in: s.app) else { return Input.covered }
            }
            try? await Task.sleep(for: .milliseconds(120))
            // Focus may have landed somewhere else, so check where the keys will really go.
            let root = AXUIElementCreateApplication(s.app.processIdentifier)
            if let now: AXUIElement = attr(root, kAXFocusedUIElementAttribute), Node(now).secure { return Self.noPasswords }
            await Input.type(text, pid: s.app.processIdentifier)
            return nil

        case .key:
            return Input.key(text, pid: s.app.processIdentifier) ? nil : "unknown key \(text)"

        case .scroll:
            let w: AXUIElement? = attr(AXUIElementCreateApplication(s.app.processIdentifier), kAXFocusedWindowAttribute)
            let f = s.element(id)?.frame ?? w.map { Node($0).frame } ?? .zero
            Input.scroll(at: CGPoint(x: f.midX, y: f.midY), lines: text.lowercased().contains("up") ? 12 : -12)
            return nil

        case .draw:
            guard let strokes = Self.strokes(text) else { return "could not read those shapes" }
            guard let area = s.element(id)?.frame ?? s.page, area.width > 50, area.height > 50 else { return "nothing to draw on" }
            // A centred square keeps circles round.
            // Without a known canvas, stay near the middle of the page, where it most likely is.
            let unit = min(area.width, area.height) * (s.element(id) == nil ? 0.6 : 0.9) / 100
            let origin = CGPoint(x: area.midX - unit * 50, y: area.midY - unit * 50)
            for stroke in strokes {
                let path = stroke.map { CGPoint(x: origin.x + $0.x * unit, y: origin.y + $0.y * unit) }
                if let problem = await Input.drag(path, in: s.app, interrupted: interrupted) { return problem }
            }
            return nil

        case .point, .done: return nil
        }
    }

    /// Small models are bad at geometry, so common pictures are ready made. Same format as `strokes`.
    static let pictures = [
        "sun": "circle 50 50 18; line 75 50 90 50; line 68 68 78 78; line 50 75 50 90; line 32 68 22 78; line 25 50 10 50; line 32 32 22 22; line 50 25 50 10; line 68 32 78 22",
        "smiley face": "circle 50 50 40; circle 36 40 4; circle 64 40 4; arc 50 50 24 20 160",
        "heart": "arc 35 35 15 180 360; arc 65 35 15 180 360; path 20 35 23 46 50 80 77 46 80 35",
        "star": "path 50 10 61 39 92 39 67 58 76 88 50 70 24 88 33 58 8 39 39 39 50 10",
        "house": "path 25 45 25 85 75 85 75 45 25 45; path 20 45 50 15 80 45; path 44 85 44 65 56 65 56 85; path 60 52 70 52 70 62 60 62 60 52",
        "tree": "path 45 90 45 62 55 62 55 90 45 90; path 20 62 50 10 80 62 20 62",
        "flower": "circle 50 32 7; circle 64 32 7; circle 57 44 7; circle 43 44 7; circle 36 32 7; circle 43 20 7; circle 57 20 7; line 50 51 50 92; path 50 78 66 66 50 70",
        "cat": "circle 50 55 28; path 25 43 28 14 43 28; path 57 28 72 14 75 43; circle 40 50 3; circle 60 50 3; path 47 60 53 60 50 64 47 60; line 42 64 18 60; line 42 67 18 70; line 58 64 82 60; line 58 67 82 70",
    ]

    /// "circle 50 50 20; line 0 0 10 10; path 1 1 2 2 3 3" as lists of points on a 100 by 100 grid.
    static func strokes(_ text: String) -> [[CGPoint]]? {
        var all: [[CGPoint]] = []
        for shape in (pictures[text.lowercased().trimmingCharacters(in: .whitespaces)] ?? text).lowercased().split(whereSeparator: { $0 == ";" || $0.isNewline }) {
            let words = shape.split { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
            guard let kind = words.first else { continue }
            let n = words.dropFirst().compactMap { Double($0) }.map { min(max($0, 0), 100) }
            guard n.count == words.count - 1 else { return nil }
            if kind == "circle" && n.count == 3 || kind == "arc" && n.count == 5 {
                // Arc angles are in degrees, clockwise from the right. They skip the 0 to 100 limit above.
                let raw = words.dropFirst(4).compactMap { Double($0) }
                let from = raw.first ?? 0, to = raw.last ?? 360
                all.append((0...36).map { let a = (from + (to - from) * Double($0) / 36) * .pi / 180
                    return CGPoint(x: min(max(n[0] + n[2] * cos(a), 0), 100), y: min(max(n[1] + n[2] * sin(a), 0), 100)) })
            } else if kind == "line" || kind == "path", n.count >= 4, n.count % 2 == 0 {
                all.append(stride(from: 0, to: n.count, by: 2).map { CGPoint(x: n[$0], y: n[$0 + 1]) })
            } else { return nil }
        }
        return all.isEmpty || all.count > 60 ? nil : all
    }

    private static let noPasswords = "password fields are off limits, the user must fill this in"

    static func findApp(_ name: String) -> URL? {
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications", "/System/Library/CoreServices"]
        let apps = dirs.flatMap { d in
            ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [])
                .filter { $0.hasSuffix(".app") }.map { (String($0.dropLast(4)), "\(d)/\($0)") }
        }
        let want = name.lowercased()
        let hit = apps.first { $0.0.lowercased() == want } ?? apps.first { $0.0.lowercased().contains(want) }
        return want.isEmpty ? nil : hit.map { URL(fileURLWithPath: $0.1) }
    }
}

extension Screen {
    func element(_ id: Int) -> Element? { elements.indices.contains(id - 1) ? elements[id - 1] : nil }
}

/// Synthetic mouse and keyboard. Every event is tagged so it can be told apart from the user's own input.
enum Input {
    static let tag: Int64 = 0x5D1E
    static let covered = "something is covering it"
    private static let source: CGEventSource? = {
        let s = CGEventSource(stateID: .privateState)
        s?.userData = tag
        return s
    }()

    /// Clicks only if the target app is what is actually at that point, not a window on top of it.
    static func click(_ p: CGPoint, in app: NSRunningApplication) -> Bool {
        guard owns(p, app) else { return false }
        for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(20_000)
        }
        return true
    }

    private static func owns(_ p: CGPoint, _ app: NSRunningApplication) -> Bool {
        var hit: AXUIElement?, pid: pid_t = 0
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit)
        guard let hit, AXUIElementGetPid(hit, &pid) == .success else { return false }
        return pid == app.processIdentifier
    }

    /// Holds the button down along `path`. Always lets go, even when the user interrupts.
    static func drag(_ path: [CGPoint], in app: NSRunningApplication, interrupted: @MainActor () -> Bool) async -> String? {
        guard let first = path.first, path.allSatisfy({ owns($0, app) }) else { return Input.covered }
        func post(_ t: CGEventType, _ p: CGPoint) {
            CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, first)
        try? await Task.sleep(for: .milliseconds(30))
        post(.leftMouseDown, first)
        var at = first
        defer { post(.leftMouseUp, at) }
        for next in path.dropFirst() {
            let from = at, steps = max(1, Int(hypot(next.x - from.x, next.y - from.y) / 6))
            for i in 1...steps {
                if Task.isCancelled { return "stopped" }
                if await interrupted() { return "the user took the mouse back" }
                let t = CGFloat(i) / CGFloat(steps)
                at = CGPoint(x: from.x + (next.x - from.x) * t, y: from.y + (next.y - from.y) * t)
                post(.leftMouseDragged, at)
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        return nil
    }

    /// Line breaks and control characters act as keys (Return, Escape), so they are typed as spaces.
    /// Return has to be its own action, where the approval check sees it.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : $0
        }))
    }

    static func scroll(at p: CGPoint, lines: Int32) {
        let e = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)
        e?.location = p
        e?.post(tap: .cghidEventTap)
    }

    /// Keys go straight to the target app, so they cannot land in whatever the user switches to.
    static func type(_ text: String, pid: pid_t) async {
        for ch in plain(text) {
            if Task.isCancelled { return }
            let u = Array(String(ch).utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
                e?.postToPid(pid)
            }
            try? await Task.sleep(for: .milliseconds(6))
        }
    }

    static func key(_ combo: String, pid: pid_t) -> Bool {
        guard let (code, flags) = parse(combo) else { return false }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.postToPid(pid)
        }
        return true
    }

    static func parse(_ combo: String) -> (CGKeyCode, CGEventFlags)? {
        var flags: CGEventFlags = [], code: CGKeyCode?
        for p in combo.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch p {
            case "cmd", "command", "meta": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default:
                guard code == nil, let c = codes[p] else { return nil }
                code = c
            }
        }
        return code.map { ($0, flags) }
    }

    // US layout key codes.
    private static let codes: [String: CGKeyCode] = {
        var m: [String: CGKeyCode] = [
            "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
            "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            ",": 43, ".": 47, "/": 44, "-": 27, "=": 24, "[": 33, "]": 30,
        ]
        let letters: [(Character, CGKeyCode)] = Array(zip("asdfhgzxcv", 0...9)) + [("b", 11)]
            + Array(zip("qweryt123465", 12...23)) + [("9", 25), ("7", 26), ("8", 28), ("0", 29), ("o", 31), ("u", 32),
            ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("k", 40), ("n", 45), ("m", 46)]
        for (c, k) in letters { m[String(c)] = k }
        return m
    }()
}
