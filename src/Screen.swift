import AppKit
import ApplicationServices

/// One thing on screen the model can refer to by number.
struct Element {
    let ref: AXUIElement
    let role: String
    let label: String
    let frame: CGRect      // top-left origin, as Accessibility and CGEvent use
    let secure: Bool
}

/// What the model "sees": the frontmost window, read as text through the Accessibility API.
/// No screenshots, so no vision model and no Screen Recording permission.
struct Screen {
    let app: NSRunningApplication
    var elements: [Element] = []
    var focused: Element?
    var page: CGRect?          // web page area, used for drawing when the canvas itself is not exposed
    var text = ""

    static let maxElements = 90
    static let maxTexts = 40
    static let actionable: Set<String> = [
        "AXButton", "AXLink", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
        "AXMenuButton", "AXComboBox", "AXSlider", "AXMenuItem", "AXMenuBarItem", "AXDisclosureTriangle",
        "AXSwitch", "AXRow", "AXCell", "AXTab", "AXIncrementor",
    ]

    static func capture() -> Screen? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return capture(app: app)
    }

    static func capture(app: NSRunningApplication) -> Screen {
        var screen = Screen(app: app)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        // Electron and Chromium only build their tree when an assistive app asks for it.
        AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if isChromium(app) {
            AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }

        let focusedRef: AXUIElement? = attr(root, kAXFocusedUIElementAttribute)
        let window: AXUIElement? = attr(root, kAXFocusedWindowAttribute) ?? attr(root, kAXMainWindowAttribute)
        var lines: [String] = []
        var texts = 0

        func visit(_ el: AXUIElement, depth: Int, clip: CGRect) {
            guard depth < 45, screen.elements.count < maxElements else { return }
            let n = Node(el)
            // Zero-sized containers are common in web pages, so only clip things that have a size.
            if n.frame.width > 1, n.frame.height > 1, !n.frame.intersects(clip) { return }

            let isFocused = focusedRef.map { CFEqual($0, el) } ?? false
            // Big images include web canvases, which is where drawing happens.
            let isCanvas = ["AXImage", "AXCanvas"].contains(n.role) && n.frame.width >= 200 && n.frame.height >= 150
            if n.role == "AXWebArea", screen.page == nil { screen.page = n.frame.intersection(clip) }
            var descend = true
            if actionable.contains(n.role) || isFocused || isCanvas {
                let isInput = ["AXTextField", "AXTextArea", "AXComboBox"].contains(n.role)
                var label = n.label
                if label.isEmpty, !isInput { label = innerText(el) }
                if label.isEmpty, n.role == "AXTextArea" { label = "text" }
                if label.isEmpty, isCanvas { label = "drawing area" }
                // Unlabelled rows and buttons are noise to a text-only model.
                if !label.isEmpty || isInput || isFocused {
                    let e = Element(ref: el, role: n.role, label: label, frame: n.frame, secure: n.secure)
                    screen.elements.append(e)
                    if isFocused { screen.focused = e }
                    var line = "\(screen.elements.count) \(shortRole(n.role)) \"\(label.clipped(70))\""
                    if n.secure { line += " (password, off limits)" }
                    else if !n.value.isEmpty, n.value != label { line += " = \"\(n.value.clipped(120))\"" }
                    if isFocused { line += " (focused)" }
                    if !n.enabled { line += " (disabled)" }
                    lines.append(line)
                    descend = !["AXButton", "AXLink", "AXMenuItem", "AXTextField", "AXTextArea"].contains(n.role)
                }
            } else if n.role == "AXStaticText" {
                let t = n.value.isEmpty ? n.label : n.value
                if !t.isEmpty, texts < maxTexts {
                    texts += 1
                    lines.append("- \"\(t.clipped(100))\"")
                }
                descend = false
            }
            if descend { for c in n.children { visit(c, depth: depth + 1, clip: clip) } }
        }

        if let window {
            let w = Node(window)
            lines.append("Window: \"\(w.label.clipped(80))\"")
            visit(window, depth: 0, clip: w.frame)
        } else {
            lines.append("(no open window)")
        }
        // An open menu is not part of the window, so look for one separately.
        if let bar: AXUIElement = attr(root, kAXMenuBarAttribute) {
            for item in Node(bar).children where (attr(item, kAXSelectedAttribute) as Bool?) == true {
                lines.append("Open menu:")
                visit(item, depth: 0, clip: .infinite)
            }
        }
        screen.text = "App: \(app.localizedName ?? "?")\n" + lines.joined(separator: "\n")
        return screen
    }

    private static func isChromium(_ app: NSRunningApplication) -> Bool {
        ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser", "com.vivaldi"]
            .contains { app.bundleIdentifier?.hasPrefix($0) == true }
    }

    private static func shortRole(_ r: String) -> String {
        switch r {
        case "AXTextField", "AXTextArea", "AXComboBox": return "field"
        case "AXPopUpButton", "AXMenuButton": return "dropdown"
        case "AXImage": return "canvas"
        default: return String(r.dropFirst(2)).lowercased()
        }
    }

    /// Label for rows and links whose text lives in their children.
    private static func innerText(_ el: AXUIElement, depth: Int = 0) -> String {
        guard depth < 4 else { return "" }
        return Node(el).children.prefix(6).map { c -> String in
            let n = Node(c)
            let own = n.role == "AXStaticText" && !n.value.isEmpty ? n.value : n.label
            return own.isEmpty ? innerText(c, depth: depth + 1) : own
        }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Attributes of one element, fetched in a single round trip to the target app.
struct Node {
    var role = "", label = "", value = ""
    var secure = false, enabled = true
    var frame = CGRect.zero
    var children: [AXUIElement] = []

    private static let names = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute,
        kAXHelpAttribute, kAXValueAttribute, kAXEnabledAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
    ] as CFArray

    init(_ el: AXUIElement) {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, Self.names, [], &out) == .success,
              let v = out as? [AnyObject], v.count == 11 else { return }
        role = v[0] as? String ?? ""
        secure = v[1] as? String == kAXSecureTextFieldSubrole
        label = [v[2], v[3], v[4], v[5]].lazy.compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        if !secure {
            if let s = v[6] as? String { value = s }
            else if let n = v[6] as? NSNumber { value = n.stringValue }
        }
        enabled = v[7] as? Bool ?? true
        var p = CGPoint.zero, s = CGSize.zero
        if CFGetTypeID(v[8]) == AXValueGetTypeID() { AXValueGetValue(v[8] as! AXValue, .cgPoint, &p) }
        if CFGetTypeID(v[9]) == AXValueGetTypeID() { AXValueGetValue(v[9] as! AXValue, .cgSize, &s) }
        frame = CGRect(origin: p, size: s)
        children = v[10] as? [AXUIElement] ?? []
    }
}

func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
    return v as? T
}

extension String {
    /// One line, at most `n` characters. Quotes are swapped so screen text cannot fake a new element.
    func clipped(_ n: Int) -> String {
        let s = split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "\"", with: "'")
        return s.count > n ? s.prefix(n) + "…" : s
    }
}
