import Cocoa
import SwiftUI

// MARK: - Entry

let args = CommandLine.arguments
/// Test modes: focus context from DSCRIBE_CONTEXT_BEFORE / _SELECTED / _AFTER (nil when all three are unset or empty).
func testContext() -> FocusContext.Snapshot? {
    let e = ProcessInfo.processInfo.environment
    let (b, s, a) = (e["DSCRIBE_CONTEXT_BEFORE"] ?? "", e["DSCRIBE_CONTEXT_SELECTED"] ?? "", e["DSCRIBE_CONTEXT_AFTER"] ?? "")
    return b.isEmpty && s.isEmpty && a.isEmpty ? nil : FocusContext.Snapshot(before: b, selected: s, after: a)
}
if args.count >= 3, args[1] == "--transcribe" {
    // Headless test mode: DScribe --transcribe file.wav [AppName]
    let wav = try! Data(contentsOf: URL(fileURLWithPath: args[2]))
    let sem = DispatchSemaphore(value: 0)
    let ctx = testContext()
    Task {
        do {
            let (t, m, edited) = try await Gemini.transcribe(wav: wav, appName: args.count > 3 ? args[3] : nil, context: ctx)
            let out = edited ? t : Gemini.spaced(t, before: ctx?.before)
            print("[\(m)] [\(out)] edited=\(edited)")
        } catch { print("ERROR: \(error)"); exit(1) }
        sem.signal()
    }
    sem.wait()
    exit(0)
}

if args.count >= 3, args[1] == "--live" {
    // DScribe --live file.wav [AppName]  (streams at ~real time, prints timings after "key release")
    let wavData = try! Data(contentsOf: URL(fileURLWithPath: args[2]))
    let pcm = wavData.dropFirst(44)
    let sem = DispatchSemaphore(value: 0)
    let ctx = testContext()
    Task {
        let ls = LiveSession(); ls.start()
        var i = pcm.startIndex
        while i < pcm.endIndex {
            let e = min(i + 3200, pcm.endIndex); ls.send(Data(pcm[i..<e])); i = e
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        let t0 = Date()
        let raw = await ls.finish()
        let t1 = Date()
        guard let raw else { print("LIVE FAILED"); exit(1) }
        let (clean, m, edited) = await Gemini.cleanup(raw: raw, appName: args.count > 3 ? args[3] : nil, context: ctx)
        let out = edited ? clean : Gemini.spaced(clean, before: ctx?.before)
        print(String(format: "release->raw %.2fs, cleanup %.2fs (%@)", t1.timeIntervalSince(t0), Date().timeIntervalSince(t1), m) + " edited=\(edited)")
        print("RAW:   \(raw)\nCLEAN: [\(out)]")
        sem.signal()
    }
    sem.wait(); exit(0)
}

if args.count >= 2, args[1] == "--check-update" {
    // DScribe --check-update [--install] : prints current vs latest; with --install, downloads, verifies and swaps in place.
    let sem = DispatchSemaphore(value: 0)
    Task {
        do {
            let r = try await Updater.shared.fetchLatest()
            let newer = Updater.isNewer(r.version, than: Updater.currentVersion)
            print("current \(Updater.currentVersion), latest \(r.version) (sha256 \(r.sha256 ?? "none")) -> \(newer ? "UPDATE AVAILABLE" : "up to date")")
            if newer, args.count > 2, args[2] == "--install" {
                let (target, problem) = Updater.installTarget()
                guard let target else { print("CANNOT INSTALL: \(problem ?? "")"); exit(1) }
                let app = try await Updater.downloadAndVerify(r)
                print("verified \(app.path)")
                try Updater.swapAndRelaunch(newApp: app, target: target)
                print("swapping \(target.path) and relaunching")
            }
        } catch { print("ERROR: \(error)"); exit(1) }
        sem.signal()
    }
    sem.wait(); exit(0)
}

if args.count >= 3, args[1] == "--snapshot-update" {
    // DScribe --snapshot-update out.png : renders the update popup with the latest real release notes
    let a = NSApplication.shared; a.setActivationPolicy(.accessory)
    let sem = DispatchSemaphore(value: 0); var rel: Updater.Release?
    Task { rel = try? await Updater.shared.fetchLatest(); sem.signal() }
    sem.wait()
    let r = rel ?? Updater.Release(version: "9.9.9", notes: "## What's Changed\n* Example", dmg: URL(string: "https://x")!, sha256: nil, page: URL(string: "https://x")!)
    let host = NSHostingView(rootView: UpdatePromptView(release: r, mode: .available) {})
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 380), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .darkAqua); w.contentView = host
    w.setContentSize(host.fittingSize); w.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(1.0))
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}

if args.count >= 3, args[1] == "--snapshot" {
    // DScribe --snapshot out.png : renders the main window (dark) to a PNG, no screen permission needed
    let a = NSApplication.shared
    a.setActivationPolicy(.accessory)
    AppState.shared.refresh()
    // In-memory only: a fake entry must not be written to the real history file
    AppState.shared.history = [AppState.Entry(date: Date(), text: "Let's meet at 4 PM tomorrow, and please bring the budget report.", model: "live+gemini-3.5-flash-lite", app: nil)]
    let host = NSHostingView(rootView: MainView().environment(\.colorScheme, .dark))
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .darkAqua); w.backgroundColor = NSColor(white: 0.05, alpha: 1)
    w.contentView = host; w.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(1.0))
    let v = w.contentView!
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    let out = NSImage(size: v.bounds.size)
    out.lockFocus()
    NSColor(white: 0.05, alpha: 1).setFill(); NSRect(origin: .zero, size: v.bounds.size).fill()
    rep.draw(in: NSRect(origin: .zero, size: v.bounds.size))
    out.unlockFocus()
    let png = NSBitmapImageRep(data: out.tiffRepresentation!)!
    try! png.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
