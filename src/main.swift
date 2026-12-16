import AppKit

let args = CommandLine.arguments

// --dump and --run are left out of normal builds: otherwise any program could borrow SpaceDive's
// permission to read the screen or control the Mac.

switch args.dropFirst().first {
#if DEV
case "--dump":
    // Print what the model sees. Gives you 3 seconds to bring another app to the front.
    guard AXIsProcessTrusted() else { print("Needs Accessibility permission"); exit(1) }
    RunLoop.main.run(until: Date().addingTimeInterval(3))
    let t = Date()
    print(Screen.capture()?.text ?? "no app in front")
    print("\n[\(Int(Date().timeIntervalSince(t) * 1000)) ms]")
#endif

case "--try":
    // Ask the model for one action on a saved screen: SpaceDive --try "send the email" < screen.txt
    let screen = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    // In a Task rather than top-level await, which would make main async and stall the app's main actor.
    Task { @MainActor in
        let brain = Brain()
        do {
            _ = try await brain.next(task: "warm up", history: [], screen: "")
            let t = Date()
            let a = try await brain.next(task: args.count > 2 ? args[2] : "", history: Array(args.dropFirst(3)), screen: screen)
            print("\(a.action.rawValue) id=\(a.id) text=\"\(a.text)\"  (\(a.why)) [\(String(format: "%.1f", Date().timeIntervalSince(t)))s]")
        } catch { print("error: \(error.localizedDescription)") }
        brain.stop()
        exit(0)
    }
    RunLoop.main.run()

case "--check":
    runChecks()

default:
    MainActor.assumeIsolated {
        let delegate = App()
        NSApplication.shared.delegate = delegate
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }
}
