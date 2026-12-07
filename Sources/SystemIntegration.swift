import Cocoa
import ApplicationServices
import Speech

// MARK: - Focus context

enum FocusContext {
    struct Snapshot { let before: String; let selected: String; let after: String
        var isEmpty: Bool { before.isEmpty && selected.isEmpty && after.isEmpty } }
    static let maxBefore = 600, maxAfter = 300, maxSelected = 4000

    private static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v
    }

    /// Text around the caret in the frontmost app. nil when unknown, empty or a password field.
    static func capture() -> Snapshot? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.25)   // a hung app must not stall dictation start
        guard let f = attr(sys, kAXFocusedUIElementAttribute as String),
              CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let el = f as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.25)
        if let sub = attr(el, kAXSubroleAttribute as String) as? String, sub == (kAXSecureTextFieldSubrole as String) { return nil }
        if let role = attr(el, kAXRoleAttribute as String) as? String, role == "AXSecureTextField" { return nil }

        var before = "", selected = "", after = ""
        let text = attr(el, kAXValueAttribute as String) as? String
        var range = CFRange(location: kCFNotFound, length: 0)
        let hasRange: Bool = {
            guard let rv = attr(el, kAXSelectedTextRangeAttribute as String),
                  CFGetTypeID(rv) == AXValueGetTypeID() else { return false }
            guard AXValueGetValue(rv as! AXValue, .cfRange, &range) else { return false }
            return range.location != kCFNotFound && range.location >= 0
        }()
        if let text, hasRange {   // ranges are UTF-16 offsets
            let ns = text as NSString
            let loc = min(max(range.location, 0), ns.length)
            let len = min(max(range.length, 0), ns.length - loc)
            before = ns.substring(to: loc)
            selected = ns.substring(with: NSRange(location: loc, length: len))
            after = ns.substring(from: loc + len)
        } else {
            selected = attr(el, kAXSelectedTextAttribute as String) as? String ?? ""
        }

        // Keep the parts nearest the cursor.
        if before.count > maxBefore { before = String(before.suffix(maxBefore)) }
        if after.count > maxAfter { after = String(after.prefix(maxAfter)) }
        if selected.count > maxSelected { selected = String(selected.prefix(maxSelected)) }
        let snap = Snapshot(before: before, selected: selected, after: after)
        return snap.isEmpty ? nil : snap
    }
}

// MARK: - Text insertion

enum OfflineSpeech {
    static func transcribe(wav: Data) async -> String? {
        guard Config.offlineFallback else { return nil }
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            let granted = await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
            }
            if !granted { return nil }
        } else if status != .authorized {
            return nil
        }
        guard let rec = SFSpeechRecognizer(), rec.isAvailable else { return nil }
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dscribe-offline-\(UUID().uuidString).wav")
        do {
            try wav.write(to: tmp)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let req = SFSpeechURLRecognitionRequest(url: tmp)
            req.shouldReportPartialResults = false
            if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
            return await withCheckedContinuation { cont in
                var resumed = false
                rec.recognitionTask(with: req) { res, err in
                    guard !resumed else { return }
                    if let res, res.isFinal {
                        resumed = true
                        cont.resume(returning: res.bestTranscription.formattedString)
                    } else if err != nil {
                        resumed = true
                        cont.resume(returning: nil)
                    }
                }
            }
        } catch {
            return nil
        }
    }
}

enum Inserter {
    static func paste(_ text: String) {
        if Config.directAXInsert, tryDirectAXInsert(text) { return }
        let pb = NSPasteboard.general
        let saved: [(NSPasteboard.PasteboardType, Data)] = (pb.pasteboardItems?.first?.types ?? []).compactMap { t in
            pb.data(forType: t).map { (t, $0) }
        }
        pb.clearContents()
        pb.setString(text, forType: .string)
        let src = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
        // Restore previous clipboard once the target app has consumed the paste.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard !saved.isEmpty else { return }
            pb.clearContents()
            for (t, d) in saved { pb.setData(d, forType: t) }
        }
    }

    static func undo() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let z: CGKeyCode = 6
        let down = CGEvent(keyboardEventSource: src, virtualKey: z, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: z, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
    }

    private static func tryDirectAXInsert(_ text: String) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let sys = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return false }
        let el = f as! AXUIElement
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(el, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else { return false }
        return AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }
}

// MARK: - History on disk

/// ~/.dscribe/history.jsonl: one JSON entry per line, oldest first. Writes happen on a background serial queue.
enum HistoryStore {
    static let path = Config.dir + "/history.jsonl"
    static let cap = 2000
    private static let queue = DispatchQueue(label: "dscribe.history")

    /// Newest first, at most `cap`. Bad lines are skipped.
    static func load() -> [AppState.Entry] {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let all = s.split(separator: "\n").compactMap { try? dec.decode(AppState.Entry.self, from: Data($0.utf8)) }
        return Array(all.suffix(cap).reversed())
    }

    static func append(_ e: AppState.Entry) {
        queue.async {
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            guard var line = try? enc.encode(e) else { return }
            line.append(contentsOf: "\n".utf8)
            let fm = FileManager.default
            if !fm.fileExists(atPath: path) {
                try? fm.createDirectory(atPath: Config.dir, withIntermediateDirectories: true)
                fm.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])   // dictations are private
            }
            if let fh = FileHandle(forWritingAtPath: path) {
                _ = fh.seekToEndOfFile()
                try? fh.write(contentsOf: line)
                try? fh.close()
            }
            // Once the file holds more than 2x cap lines, keep only the newest cap
            if let s = try? String(contentsOfFile: path, encoding: .utf8) {
                let lines = s.split(separator: "\n")
                if lines.count > cap * 2 {
                    try? (lines.suffix(cap).joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
                }
            }
        }
    }

    static func saveAll(_ entries: [AppState.Entry]) {
        queue.async {
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            let oldestFirst = entries.prefix(cap).reversed()
            let text = oldestFirst.compactMap { e -> String? in
                guard let d = try? enc.encode(e) else { return nil }
                return String(data: d, encoding: .utf8)
            }.joined(separator: "\n")
            let fm = FileManager.default
            if !fm.fileExists(atPath: Config.dir) {
                try? fm.createDirectory(atPath: Config.dir, withIntermediateDirectories: true)
            }
            try? (text.isEmpty ? "" : text + "\n").write(toFile: path, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
    }

    static func clear() {
        queue.async { try? FileManager.default.removeItem(atPath: path) }
    }
}

