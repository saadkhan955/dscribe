import Cocoa
import SwiftUI
import Combine
import AVFoundation
import ApplicationServices

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let recorder = Recorder()
    let hud = HUD()
    var item: NSStatusItem!
    var lastMenuItem: NSMenuItem!
    var pasteLastMenuItem: NSMenuItem!
    var retryLastMenuItem: NSMenuItem!
    var updateMenuItem: NSMenuItem!
    var updateWindow: NSWindow?
    var keyDown = false
    var handsFree = false
    var lastTapUp: Date? = nil
    var handsFreeTimer: Timer?
    var pressAt = Date(), pressStarted = false, ignoreNextUp = false
    var hotkeyMenuItem: NSMenuItem!
    var scriptMenuItems: [ScriptMode: NSMenuItem] = [:]
    var styleMenuItems: [StyleMode: NSMenuItem] = [:]
    var cancellables = Set<AnyCancellable>()
    var busy = false
    var frontApp: String?
    var focus: FocusContext.Snapshot? = nil
    var lastWav: Data? = nil
    var lastRaw: String? = nil
    var lastApp: String? = nil
    var lastContext: FocusContext.Snapshot? = nil
    var startedAt = Date()
    var live: LiveSession?
    var window: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        Config.ensureDir()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setIcon("mic")
        let m = NSMenu()
        m.addItem(withTitle: "Open DScribe…", action: #selector(showWindow), keyEquivalent: "").target = self
        m.addItem(.separator())
        hotkeyMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: ""); hotkeyMenuItem.isEnabled = false
        m.addItem(hotkeyMenuItem)
        lastMenuItem = NSMenuItem(title: "Last: —", action: #selector(copyLast), keyEquivalent: ""); lastMenuItem.target = self
        m.addItem(lastMenuItem)
        pasteLastMenuItem = NSMenuItem(title: "Paste Last", action: #selector(pasteLast), keyEquivalent: ""); pasteLastMenuItem.target = self; pasteLastMenuItem.isEnabled = false
        m.addItem(pasteLastMenuItem)
        retryLastMenuItem = NSMenuItem(title: "Retry Last Cleanup", action: #selector(retryLast), keyEquivalent: ""); retryLastMenuItem.target = self; retryLastMenuItem.isEnabled = false
        m.addItem(retryLastMenuItem)
        m.addItem(.separator())
        let scriptRoot = NSMenuItem(title: "Output Script", action: nil, keyEquivalent: "")
        let scriptMenu = NSMenu()
        for mode in ScriptMode.allCases {
            let mi = NSMenuItem(title: mode.title, action: #selector(selectScript(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = mode.rawValue
            scriptMenu.addItem(mi); scriptMenuItems[mode] = mi
        }
        scriptRoot.submenu = scriptMenu; m.addItem(scriptRoot)

        let styleRoot = NSMenuItem(title: "Writing Style", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        for mode in StyleMode.allCases {
            let mi = NSMenuItem(title: mode.title, action: #selector(selectStyle(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = mode.rawValue
            styleMenu.addItem(mi); styleMenuItems[mode] = mi
        }
        styleRoot.submenu = styleMenu; m.addItem(styleRoot)

        let persRoot = NSMenuItem(title: "Personalize", action: nil, keyEquivalent: "")
        let persMenu = NSMenu()
        persMenu.addItem(withTitle: "Instructions…", action: #selector(editInstructions), keyEquivalent: "").target = self
        persMenu.addItem(withTitle: "Dictionary…", action: #selector(editDict), keyEquivalent: "").target = self
        persMenu.addItem(withTitle: "Snippets…", action: #selector(editSnippets), keyEquivalent: "").target = self
        persMenu.addItem(withTitle: "App Profiles…", action: #selector(editProfiles), keyEquivalent: "").target = self
        persRoot.submenu = persMenu; m.addItem(persRoot)

        m.addItem(withTitle: "Open Privacy Settings…", action: #selector(openPrivacy), keyEquivalent: "").target = self
        updateMenuItem = NSMenuItem(title: "Check for Updates…", action: #selector(updateAction), keyEquivalent: ""); updateMenuItem.target = self
        m.addItem(updateMenuItem)
        m.addItem(.separator())
        m.addItem(withTitle: "Quit DScribe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
        // Keep menu hints & mode checkmarks in sync with AppState.
        AppState.shared.$hotkey.sink { [weak self] hk in self?.hotkeyMenuItem.title = "Hold \(hk.short) to dictate" }.store(in: &cancellables)
        AppState.shared.$scriptMode.sink { [weak self] mode in
            self?.scriptMenuItems.forEach { $0.value.state = ($0.key == mode) ? .on : .off }
        }.store(in: &cancellables)
        AppState.shared.$styleMode.sink { [weak self] mode in
            self?.styleMenuItems.forEach { $0.value.state = ($0.key == mode) ? .on : .off }
        }.store(in: &cancellables)

        recorder.onLevel = { [weak self] l in self?.hud.level(l) }
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flags(e) }
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flags(e); return e }
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.handleGlobalKey(e) }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if self?.handleGlobalKey(e) == true { return nil }
            return e
        }
        buildMainMenu()
        let u = Updater.shared
        u.isIdle = { [weak self] in guard let self else { return true }; return !self.busy && !self.recorder.recording }
        u.onChange = { [weak self] in self?.refreshUpdateMenu() }
        u.onPrompt = { [weak self] r in self?.showUpdatePrompt(r, mode: .available) }
        u.start()
        showWindow()
        if let r = Updater.consumeJustUpdated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.showUpdatePrompt(r, mode: .installed) }
        }
        if Config.apiKey == nil { hud.show("No API key set", color: .systemOrange); hud.hide(after: 4) }
    }

    @objc func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 540),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "DScribe"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(white: 0.06, alpha: 1)
            w.contentView = NSHostingView(rootView: MainView())
            w.center(); window = w
        }
        AppState.shared.refresh()
        AppState.shared.reloadPersonalization()
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }

    func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Check for Updates…", action: #selector(updateAction), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit DScribe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = main
    }

    func requestPermissions() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// Menu-bar wave mark (template image, adapts to light/dark menu bar). Thicker stroke while listening, dotted while transcribing.
    func setIcon(_ name: String) {
        let active = name.hasSuffix(".fill")
        let transcribing = name == "transcribing"
        let img = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: 1 + x * 18.0 / 64, y: (64 - y) * 16.0 / 64) }
            let w = NSBezierPath()
            w.move(to: P(5, 32))
            w.curve(to: P(20, 17), controlPoint1: P(11, 32), controlPoint2: P(13, 17))
            w.curve(to: P(32, 47), controlPoint1: P(27, 17), controlPoint2: P(26, 47))
            w.curve(to: P(44, 14), controlPoint1: P(38, 47), controlPoint2: P(38, 14))
            w.curve(to: P(59, 32), controlPoint1: P(50, 14), controlPoint2: P(49, 32))
            w.lineWidth = active ? 2.6 : 1.7; w.lineCapStyle = .round; w.lineJoinStyle = .round
            if transcribing { w.setLineDash([2.2, 2.2], count: 2, phase: 0) }
            NSColor.black.setStroke(); w.stroke()
            return true
        }
        img.isTemplate = true
        item.button?.image = img
    }

    // Push-to-talk key chosen in the UI (Hotkey.current). Its modifier flag is set while the key is held.
    // Double-tap (2nd press held < 0.3 s, right after a short 1st tap) starts hands-free; the next press stops it.
    func flags(_ e: NSEvent) {
        let hk = Hotkey.current
        guard e.keyCode == UInt16(hk.rawValue) else { return }
        let down = e.modifierFlags.contains(hk.flag)
        if down && !keyDown {
            keyDown = true
            if handsFree {   // this press stops hands-free
                handsFree = false; handsFreeTimer?.invalidate(); ignoreNextUp = true
                end()
            } else {
                pressStarted = begin(); pressAt = Date()
            }
        }
        else if !down && keyDown {
            keyDown = false
            if ignoreNextUp { ignoreNextUp = false; return }
            let held = Date().timeIntervalSince(pressAt)
            // 2nd tap of a double-tap: keep recording without holding
            if AppState.shared.handsFreeEnabled, pressStarted, held < 0.3, let t = lastTapUp, Date().timeIntervalSince(t) < 0.45 {
                handsFree = true; lastTapUp = nil
                hud.show("Hands-free · tap \(AppState.shared.hotkey.short) to stop")
                AppState.shared.phase = "Hands-free…"
                // Safety stop so a forgotten session can't record forever
                handsFreeTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
                    guard let self, self.handsFree else { return }
                    self.handsFree = false; self.end()
                }
                return
            }
            lastTapUp = held < 0.3 ? Date() : nil   // a short tap may be the 1st of a double-tap
            end()
        }
    }

    @discardableResult
    func handleGlobalKey(_ e: NSEvent) -> Bool {
        if e.keyCode == 53, recorder.recording {
            cancelRecording(); return true
        }
        guard Config.globalShortcuts else { return false }
        let mods = e.modifierFlags.intersection([.option, .shift, .command, .control])
        guard mods == [.option, .shift] else { return false }
        if e.keyCode == 9 {   // ⌥⇧V: Paste Last
            pasteLast(); return true
        }
        if e.keyCode == 4 {   // ⌥⇧H: Toggle Hinglish
            DispatchQueue.main.async {
                AppState.shared.scriptMode = (AppState.shared.scriptMode == .hinglish) ? .auto : .hinglish
                self.hud.show("Script: \(AppState.shared.scriptMode.title)", color: .systemBlue)
                self.hud.hide(after: 1.0)
            }
            return true
        }
        return false
    }

    /// Returns false when recording didn't start (busy, already recording, or mic error).
    @discardableResult
    func begin() -> Bool {
        guard !busy, !recorder.recording else { return false }
        frontApp = NSWorkspace.shared.frontmostApplication?.localizedName
        SystemAudio.muteForDictation()
        do { try recorder.start() } catch {
            SystemAudio.restoreAfterDictation()
            hud.show("Mic error", color: .systemOrange); hud.hide(after: 2); return false
        }
        let ls = LiveSession(); live = ls
        ls.onTranscript = { [weak self] preview in
            guard let self, self.recorder.recording else { return }
            self.hud.show("… " + String(preview.suffix(36)))
        }
        ls.start()
        recorder.onChunk = { ls.send($0) }
        focus = FocusContext.capture()   // after the mic starts so AX lookups don't delay it
        startedAt = Date()
        setIcon("mic.fill")
        hud.show("Listening…")
        AppState.shared.phase = "Listening…"
        return true
    }

    func cancelRecording() {
        guard recorder.recording else { return }
        _ = recorder.stop()
        SystemAudio.restoreAfterDictation()
        handsFree = false; handsFreeTimer?.invalidate(); keyDown = false; ignoreNextUp = false
        live?.cancel(); live = nil; recorder.onChunk = nil; focus = nil
        setIcon("mic")
        hud.show("Cancelled", color: .systemGray); hud.hide(after: 0.9)
        AppState.shared.phase = "Ready"
    }

    func end() {
        guard recorder.recording else { return }
        let (wav, secs) = recorder.stop()
        SystemAudio.restoreAfterDictation()
        if secs < 0.4 { setIcon("mic"); live?.cancel(); live = nil; recorder.onChunk = nil; focus = nil; hud.hide(); AppState.shared.phase = "Ready"; return }   // accidental tap
        setIcon("transcribing")
        busy = true
        hud.show("Transcribing…", color: .systemBlue)
        AppState.shared.phase = "Transcribing…"
        let app = frontApp
        let ctx = focus; focus = nil
        let ls = live; live = nil; recorder.onChunk = nil
        lastWav = wav; lastRaw = nil; lastApp = app; lastContext = ctx
        retryLastMenuItem.isEnabled = true
        let t0 = Date()
        Task {
            defer { self.busy = false; DispatchQueue.main.async { self.setIcon("mic"); AppState.shared.phase = "Ready" } }
            do {
                var text = "", model = "", edited = false
                if let raw = await ls?.finish() {
                    await MainActor.run { self.lastRaw = raw }
                    (text, model, edited) = await Gemini.cleanup(raw: raw, appName: app, context: ctx)
                    model = "live+" + model
                } else {   // live connection failed: fall back to batch audio upload (with size guard) or Apple Speech
                    if wav.count > 18_000_000 {
                        if let off = await OfflineSpeech.transcribe(wav: wav), !off.isEmpty {
                            text = off; model = "apple-speech"
                        } else {
                            throw Gemini.Failure(description: "Recording too large for batch fallback (\(wav.count / 1_000_000) MB)")
                        }
                    } else {
                        do {
                            (text, model, edited) = try await Gemini.transcribe(wav: wav, appName: app, context: ctx)
                        } catch {
                            if let off = await OfflineSpeech.transcribe(wav: wav), !off.isEmpty {
                                text = off; model = "apple-speech"
                            } else {
                                throw error
                            }
                        }
                    }
                }
                let latencyMs = Int(Date().timeIntervalSince(t0) * 1000)
                let (fText, fModel, fEdited) = (text, model, edited)
                await MainActor.run {
                    let (text, model, edited) = (fText, fModel, fEdited)
                    if text.isEmpty {
                        AppState.shared.logDiagnostic(durationSec: secs, latencyMs: latencyMs, model: model, app: app)
                        self.hud.show("No speech heard", color: .systemGray); self.hud.hide(after: 1.2); return
                    }
                    let norm = text.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                    if !edited, (norm == "scratch that" || norm == "undo that"), !AppState.shared.history.isEmpty {
                        Inserter.undo()
                        if let first = AppState.shared.history.first { AppState.shared.removeHistoryEntry(first.id) }
                        AppState.shared.logDiagnostic(durationSec: secs, latencyMs: latencyMs, model: "voice-undo", app: app)
                        self.hud.show("Undone", color: .systemBlue); self.hud.hide(after: 0.9)
                        return
                    }
                    let out = edited ? text : Gemini.spaced(text, before: ctx?.before)
                    Inserter.paste(out)
                    let shown = out.trimmingCharacters(in: .whitespacesAndNewlines)   // history/HUD never show the added space
                    AppState.shared.add(text: shown, model: model, app: app)
                    AppState.shared.logDiagnostic(durationSec: secs, latencyMs: latencyMs, model: model, app: app)
                    self.lastMenuItem.title = "Last: " + String(shown.prefix(48))
                    self.lastMenuItem.representedObject = shown
                    self.pasteLastMenuItem.isEnabled = true
                    self.hud.show(edited ? "Edited · \(model)" : "Done · \(model)", color: .systemGreen)
                    self.hud.hide(after: 0.9)
                }
            } catch {
                let latencyMs = Int(Date().timeIntervalSince(t0) * 1000)
                await MainActor.run {
                    NSLog("DScribe error: \(error)")
                    AppState.shared.lastError = "\(error)"
                    AppState.shared.logDiagnostic(durationSec: secs, latencyMs: latencyMs, model: "error", app: app, error: "\(error)")
                    self.hud.show("Failed — see log", color: .systemOrange); self.hud.hide(after: 3)
                }
            }
        }
    }

    func refreshUpdateMenu() {
        switch Updater.shared.status {
        case .available(let v): updateMenuItem.title = "Install DScribe \(v) & Relaunch"; updateMenuItem.isEnabled = true
        case .downloading(let v): updateMenuItem.title = "Downloading \(v)…"; updateMenuItem.isEnabled = false
        case .installing(let v): updateMenuItem.title = "Installing \(v)…"; updateMenuItem.isEnabled = false
        case .checking: updateMenuItem.title = "Checking for Updates…"; updateMenuItem.isEnabled = false
        default: updateMenuItem.title = "Check for Updates…"; updateMenuItem.isEnabled = true
        }
    }
    @objc func updateAction() {
        let u = Updater.shared
        Task { @MainActor in
            if case .available = u.status, let r = u.latest { self.showUpdatePrompt(r, mode: .available); return }
            await u.check(userInitiated: true)   // shows the popup itself when an update exists
            switch u.status {
            case .upToDate: self.simpleAlert("You're up to date", "DScribe \(Updater.currentVersion) is the latest version.")
            case .failed(let e): self.simpleAlert("Couldn't check for updates", e)
            default: break
            }
        }
    }

    func showUpdatePrompt(_ r: Updater.Release, mode: UpdatePromptView.Mode) {
        updateWindow?.close()
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 380),
                        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false; w.level = .floating
        w.appearance = NSAppearance(named: .darkAqua); w.backgroundColor = NSColor(white: 0.08, alpha: 1)
        w.contentView = NSHostingView(rootView: UpdatePromptView(release: r, mode: mode) { [weak self] in
            self?.updateWindow?.close(); self?.updateWindow = nil
        })
        w.setContentSize(w.contentView!.fittingSize)
        w.center(); updateWindow = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func simpleAlert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        NSApp.activate(ignoringOtherApps: true); a.runModal()
    }

    @objc func copyLast() {
        if let t = lastMenuItem.representedObject as? String { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) }
    }
    @objc func pasteLast() {
        if let t = lastMenuItem.representedObject as? String { Inserter.paste(t) }
    }
    @objc func retryLast() {
        guard !busy, (lastRaw != nil || lastWav != nil) else { return }
        busy = true
        hud.show("Retrying…", color: .systemBlue)
        AppState.shared.phase = "Retrying…"
        let raw = lastRaw, wav = lastWav, app = lastApp ?? NSWorkspace.shared.frontmostApplication?.localizedName, ctx = lastContext
        Task {
            defer { self.busy = false; DispatchQueue.main.async { AppState.shared.phase = "Ready" } }
            do {
                var text = "", model = "", edited = false
                if let raw {
                    (text, model, edited) = await Gemini.cleanup(raw: raw, appName: app, context: ctx)
                    model = "retry+" + model
                } else if let wav {
                    (text, model, edited) = try await Gemini.transcribe(wav: wav, appName: app, context: ctx)
                    model = "retry+" + model
                }
                let (fText, fModel, fEdited) = (text, model, edited)
                await MainActor.run {
                    if fText.isEmpty { self.hud.show("No speech heard", color: .systemGray); self.hud.hide(after: 1.2); return }
                    let out = fEdited ? fText : Gemini.spaced(fText, before: ctx?.before)
                    Inserter.paste(out)
                    let shown = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    AppState.shared.add(text: shown, model: fModel, app: app)
                    self.lastMenuItem.title = "Last: " + String(shown.prefix(48))
                    self.lastMenuItem.representedObject = shown
                    self.pasteLastMenuItem.isEnabled = true
                    self.hud.show("Retried · \(fModel)", color: .systemGreen)
                    self.hud.hide(after: 0.9)
                }
            } catch {
                await MainActor.run {
                    AppState.shared.lastError = "\(error)"
                    self.hud.show("Retry failed", color: .systemOrange); self.hud.hide(after: 2.5)
                }
            }
        }
    }
    @objc func selectScript(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = ScriptMode(rawValue: raw) { AppState.shared.scriptMode = m }
    }
    @objc func selectStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = StyleMode(rawValue: raw) { AppState.shared.styleMode = m }
    }
    private func openPersonalize(_ tab: PersonalizeTab) {
        AppState.shared.selectedTab = .personalize
        AppState.shared.personalizeTab = tab
        showWindow()
    }
    @objc func editDict() { openPersonalize(.dictionary) }
    @objc func editSnippets() { openPersonalize(.snippets) }
    @objc func editInstructions() { openPersonalize(.instructions) }
    @objc func editProfiles() { openPersonalize(.profiles) }
    @objc func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

