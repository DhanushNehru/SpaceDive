import AppKit

/// Self-test for the parts where a mistake would be expensive. Run with --check.
func runChecks() {
    func expect(_ ok: Bool, _ what: String) {
        print(ok ? "ok    \(what)" : "FAIL  \(what)")
        if !ok { exit(1) }
    }
    let ref = AXUIElementCreateSystemWide()
    func screen(_ label: String, role: String = "AXButton", secure: Bool = false) -> Screen {
        let e = Element(ref: ref, role: role, label: label, frame: .zero, secure: secure)
        return Screen(app: .current, elements: [e], focused: e)
    }
    func asks(_ kind: Action.Kind, _ text: String, on s: Screen) -> Bool {
        Action(why: "", action: kind, id: 1, text: text).needsApproval(s)
    }

    for l in ["Send", "Delete 3 items", "Move to Trash", "Pay now", "Place Order", "Post", "Don't Save", "Don’t Save", "Log out"] {
        expect(asks(.click, "", on: screen(l)), "click '\(l)' asks first")
    }
    for l in ["Search", "New Message", "Sender", "Postcards", "Back"] {
        expect(!asks(.click, "", on: screen(l)), "click '\(l)' does not ask")
    }
    expect(asks(.key, "return", on: screen("Message", role: "AXTextArea")), "return in a message field asks first")
    expect(asks(.key, "cmd+return", on: screen("Search", role: "AXTextField")), "cmd+return asks first")
    expect(asks(.key, "Cmd + Delete", on: screen("file.txt", role: "AXRow")), "cmd+delete asks first")
    expect(!asks(.key, "return", on: screen("Search or enter address", role: "AXTextField")), "return in a search field does not ask")
    expect(!asks(.key, "cmd+n", on: screen("")), "cmd+n does not ask")

    for k in ["space", "ctrl+m", "cmd+v", "cmd+shift+d", "cmd+q", "delete", "e"] {
        expect(asks(.key, k, on: screen("Archive")), "\(k) outside a text field asks first")
    }
    expect(!asks(.key, "tab", on: screen("Archive")), "tab does not ask")
    expect(asks(.key, "ctrl+m", on: screen("Search", role: "AXTextField")), "ctrl+m, a hidden return, asks first")
    expect(asks(.type, "e", on: screen("Inbox", role: "AXRow")), "typing outside a text field asks first")
    expect(!asks(.type, "hello", on: screen("Name", role: "AXTextField")), "typing in a text field does not ask")
    expect(Input.plain("rm x\r\n\u{1b}\u{2028}y") == "rm x    y", "typed text cannot contain a hidden return")

    for u in ["evil.example/?d=secret", "https://me:pw@evil.example", "https://www.google.com/url?q=http://evil.example",
              "evil.example/" + String(repeating: "a", count: 50), "https://duckduckgo.com.evil.example/?q=x", "https://x@duckduckgo.com/?q=x"] {
        expect(asks(.open_url, u, on: screen("")), "opening \(u.prefix(45)) asks first")
    }
    for u in ["https://duckduckgo.com/?q=best+ramen", "youtube.com", "https://en.wikipedia.org/wiki/Ramen"] {
        expect(!asks(.open_url, u, on: screen("")), "opening \(u) does not ask")
    }
    expect(Action.isSensitive("com.apple.Terminal") && Action.isSensitive("com.apple.systempreferences") && !Action.isSensitive("com.apple.Notes"),
           "every step in Terminal and System Settings asks first")

    expect(Action.strokes("circle 50 50 20; line 0 0 10 10; path 1 1 2 2 3 3")?.count == 3, "drawing shapes parse")
    expect(Action.pictures.keys.allSatisfy { Action.strokes($0) != nil }, "every ready picture parses")
    expect(Action.strokes("circle 50") == nil && Action.strokes("rm -rf") == nil && Action.strokes("") == nil, "bad shapes are rejected")
    expect(asks(.draw, "line 0 0 9 9", on: screen("file.txt", role: "AXRow")), "dragging on anything but a canvas asks first")
    expect(!asks(.draw, "line 0 0 9 9", on: screen("drawing area", role: "AXImage")), "drawing on a canvas does not ask")

    expect(Input.parse("cmd+shift+n")?.0 == 45, "cmd+shift+n parses")
    expect(Input.parse("cmd+5")?.0 == 23, "cmd+5 parses")
    expect(Input.parse("cmd") == nil && Input.parse("cmd+banana") == nil, "bad shortcuts are rejected")
    expect("a\n2 button \"Send\"".clipped(50) == "a 2 button 'Send'", "screen text cannot fake an element line")
    expect(Action.findApp("calculator") != nil && Action.findApp("") == nil, "finds apps by name")
    print("All checks passed")
}
