import Cocoa

// MARK: - Config

struct Snippet: Identifiable, Hashable { let id = UUID(); let trigger: String; let expansion: String }
struct AppProfile: Identifiable, Hashable {
    let id = UUID()
    let app: String
    let instruction: String
    var script: ScriptMode? = nil
    var style: StyleMode? = nil
}

enum ScriptMode: String, CaseIterable, Identifiable {
    case auto, hinglish
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto"
        case .hinglish: return "Hinglish"
        }
    }
    var instruction: String? {
        switch self {
        case .auto: return nil
        case .hinglish: return "Transcribe Hindi speech in Romanized Hinglish (Latin script) instead of Devanagari."
        }
    }
}

enum StyleMode: String, CaseIterable, Identifiable {
    case natural, formal, concise, technical
    var id: String { rawValue }
    var title: String {
        switch self {
        case .natural: return "Natural"
        case .formal: return "Formal"
        case .concise: return "Concise"
        case .technical: return "Technical"
        }
    }
    var instruction: String? {
        switch self {
        case .natural: return nil
        case .formal: return "Use a polished, formal tone with complete sentences and proper grammar."
        case .concise: return "Be concise: tighten wordy phrasing while preserving the exact meaning."
        case .technical: return "Preserve technical terms, code identifiers, camelCase/snake_case, and CLI flags literally."
        }
    }
}


struct Config {
    static let dir = NSHomeDirectory() + "/.dscribe"
    static var selectedModel: String {
        get { UserDefaults.standard.string(forKey: "dscribe.model") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "dscribe.model") }
    }
    static var models: [String] {
        if let m = ProcessInfo.processInfo.environment["DSCRIBE_MODELS"] { return m.split(separator: ",").map(String.init) }
        if let f = try? String(contentsOfFile: dir + "/models", encoding: .utf8) {
            let l = f.split(whereSeparator: { $0 == "\n" || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
            if !l.isEmpty { return l }
        }
        switch selectedModel {
        case "gemini-3.5-flash-lite": return ["gemini-3.5-flash-lite", "gemini-3.5-flash"]
        case "gemini-3.5-flash": return ["gemini-3.5-flash", "gemini-3.5-flash-lite"]
        case "gemini-3.8-flash": return ["gemini-3.8-flash", "gemini-3.5-flash-lite"]
        default: return ["gemini-3.5-flash-lite", "gemini-3.5-flash"]
        }
    }
    /// Order: process env, ~/.dscribe/api_key, then `export GEMINI_API_KEY=...` in ~/.zshenv / ~/.zsh.env / ~/.zprofile / ~/.zshrc
    /// (apps launched from Finder don't inherit shell variables, so we read the files directly).
    static var apiKey: String? { lookup()?.key }
    static func lookup() -> (key: String, source: String)? {
        let env = ProcessInfo.processInfo.environment
        for n in ["GEMINI_API_KEY", "GOOGLE_API_KEY"] { if let k = env[n], !k.isEmpty { return (k, "environment variable") } }
        if let s = try? String(contentsOfFile: dir + "/api_key", encoding: .utf8) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return (t, "~/.dscribe/api_key") }
        }
        for f in [".zshenv", ".zsh.env", ".zprofile", ".zshrc"] {
            guard let text = try? String(contentsOfFile: NSHomeDirectory() + "/" + f, encoding: .utf8) else { continue }
            for name in ["GEMINI_API_KEY", "GOOGLE_API_KEY"] {
                for line in text.split(separator: "\n").reversed() {
                    var l = line.trimmingCharacters(in: .whitespaces)
                    if l.hasPrefix("#") { continue }
                    if l.hasPrefix("export ") { l = String(l.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
                    guard l.hasPrefix(name + "=") else { continue }
                    var v = String(l.dropFirst(name.count + 1))
                    if let h = v.range(of: " #") { v = String(v[..<h.lowerBound]) }
                    v = v.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    if !v.isEmpty && !v.contains("$") { return (v, "~/" + f) }
                }
            }
        }
        return nil
    }
    static var dictionary: [String] {
        guard let s = try? String(contentsOfFile: dir + "/dictionary.txt", encoding: .utf8) else { return [] }
        return s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    static var dictionaryTerms: [String] {
        dictionary.filter { !$0.hasPrefix("#") }
    }
    static func saveDictionary(_ terms: [String]) {
        ensureDir()
        let header = "# One term per line: names, jargon, product names to spell correctly\n"
        let body = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        try? (header + (body.isEmpty ? "" : body + "\n")).write(toFile: dir + "/dictionary.txt", atomically: true, encoding: .utf8)
    }
    /// ~/.dscribe/snippets.txt: one `trigger => expansion` per line; `\n` in the expansion is a line break; # comments.
    static var snippets: [Snippet] {
        guard let s = try? String(contentsOfFile: dir + "/snippets.txt", encoding: .utf8) else { return [] }
        return s.split(whereSeparator: { $0.isNewline }).compactMap { raw -> Snippet? in
            let l = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !l.isEmpty, !l.hasPrefix("#"), let r = l.range(of: "=>") else { return nil }
            let trigger = l[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let expansion = l[r.upperBound...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\n", with: "\n")
            guard !trigger.isEmpty, !expansion.isEmpty else { return nil }
            return Snippet(trigger: trigger, expansion: expansion)
        }
    }
    static func saveSnippets(_ list: [Snippet]) {
        ensureDir()
        let header = "# Snippets: say the trigger and DScribe pastes the expansion. Expansions are never sent to the AI.\n# One per line: trigger => expansion. \\n in the expansion is a line break. Lines starting with # are ignored.\n"
        let body = list.map { "\($0.trigger) => \($0.expansion.replacingOccurrences(of: "\n", with: "\\n"))" }.joined(separator: "\n")
        try? (header + (body.isEmpty ? "" : body + "\n")).write(toFile: dir + "/snippets.txt", atomically: true, encoding: .utf8)
    }
    /// ~/.dscribe/instructions.txt: custom prompt instructions; lines starting with # are ignored.
    static var instructionsRaw: String {
        get { (try? String(contentsOfFile: dir + "/instructions.txt", encoding: .utf8)) ?? "" }
        set { ensureDir(); try? newValue.write(toFile: dir + "/instructions.txt", atomically: true, encoding: .utf8) }
    }
    static var instructions: String {
        instructionsRaw.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("#") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// ~/.dscribe/profiles.txt: `AppName: instruction` or `AppName [script=hinglish,style=technical]: instruction`
    static var profiles: [AppProfile] {
        guard let s = try? String(contentsOfFile: dir + "/profiles.txt", encoding: .utf8) else { return [] }
        return s.split(separator: "\n").compactMap { line -> AppProfile? in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !t.hasPrefix("#"), let colon = t.firstIndex(of: ":") else { return nil }
            var appPart = String(t[..<colon]).trimmingCharacters(in: .whitespaces)
            let rule = String(t[t.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var script: ScriptMode? = nil
            var style: StyleMode? = nil
            if let lb = appPart.firstIndex(of: "["), let rb = appPart.lastIndex(of: "]"), lb < rb {
                let meta = appPart[appPart.index(after: lb)..<rb]
                appPart = String(appPart[..<lb]).trimmingCharacters(in: .whitespaces)
                for pair in meta.split(separator: ",") {
                    let kv = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    if kv.count == 2 {
                        if kv[0] == "script" { script = ScriptMode(rawValue: kv[1]) }
                        if kv[0] == "style" { style = StyleMode(rawValue: kv[1]) }
                    }
                }
            }
            guard !appPart.isEmpty, (!rule.isEmpty || script != nil || style != nil) else { return nil }
            return AppProfile(app: appPart, instruction: rule, script: script, style: style)
        }
    }
    static func saveProfiles(_ list: [AppProfile]) {
        ensureDir()
        let header = "# Per-app prompt overrides: AppName: instruction (or AppName [script=hinglish,style=technical]: instruction)\n"
        let body = list.map { p in
            var tags: [String] = []
            if let s = p.script { tags.append("script=\(s.rawValue)") }
            if let st = p.style { tags.append("style=\(st.rawValue)") }
            let meta = tags.isEmpty ? "" : " [\(tags.joined(separator: ","))]"
            return "\(p.app)\(meta): \(p.instruction)"
        }.joined(separator: "\n")
        try? (header + (body.isEmpty ? "" : body + "\n")).write(toFile: dir + "/profiles.txt", atomically: true, encoding: .utf8)
    }
    static func matchingProfiles(for appName: String?) -> [AppProfile] {
        guard let appName, !appName.isEmpty else { return [] }
        let target = appName.lowercased()
        return profiles.filter { target.contains($0.app.lowercased()) }
    }
    static func profileInstruction(for appName: String?) -> String? {
        let matches = matchingProfiles(for: appName).map(\.instruction).filter { !$0.isEmpty }
        return matches.isEmpty ? nil : matches.joined(separator: " ")
    }
    static var muteOnDictate: Bool {
        get { UserDefaults.standard.bool(forKey: "dscribe.muteOnDictate") }
        set { UserDefaults.standard.set(newValue, forKey: "dscribe.muteOnDictate") }
    }
    static var directAXInsert: Bool {
        get { UserDefaults.standard.bool(forKey: "dscribe.directAXInsert") }
        set { UserDefaults.standard.set(newValue, forKey: "dscribe.directAXInsert") }
    }
    static var offlineFallback: Bool {
        get { UserDefaults.standard.object(forKey: "dscribe.offlineFallback") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "dscribe.offlineFallback") }
    }
    static var globalShortcuts: Bool {
        get { UserDefaults.standard.bool(forKey: "dscribe.globalShortcuts") }
        set { UserDefaults.standard.set(newValue, forKey: "dscribe.globalShortcuts") }
    }
    static func exportBackup(to url: URL) throws {
        ensureDir()
        let files = ["dictionary.txt", "snippets.txt", "instructions.txt", "profiles.txt"]
        var payload: [String: String] = [:]
        for f in files {
            payload[f] = (try? String(contentsOfFile: dir + "/" + f, encoding: .utf8)) ?? ""
        }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url)
    }
    static func importBackup(from url: URL) throws {
        ensureDir()
        let data = try Data(contentsOf: url)
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
        for f in ["dictionary.txt", "snippets.txt", "instructions.txt", "profiles.txt"] {
            if let content = payload[f] {
                try content.write(toFile: dir + "/" + f, atomically: true, encoding: .utf8)
            }
        }
    }
    static var scriptMode: ScriptMode {
        get {
            if let s = UserDefaults.standard.string(forKey: "dscribe.scriptMode"), let m = ScriptMode(rawValue: s) { return m }
            let legacy = UserDefaults.standard.stringArray(forKey: "dscribe.presets") ?? []
            return legacy.contains("hinglish") ? .hinglish : .auto
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "dscribe.scriptMode") }
    }
    static var styleMode: StyleMode {
        get {
            if let s = UserDefaults.standard.string(forKey: "dscribe.styleMode"), let m = StyleMode(rawValue: s) { return m }
            let legacy = UserDefaults.standard.stringArray(forKey: "dscribe.presets") ?? []
            for m in [StyleMode.formal, .concise, .technical] where legacy.contains(m.rawValue) { return m }
            return .natural
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "dscribe.styleMode") }
    }
    static var micUID: String {
        get { UserDefaults.standard.string(forKey: "dscribe.micUID") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "dscribe.micUID") }
    }
    /// Verbatim mode: keep every word (no filler removal or rephrasing). On if ~/.dscribe/verbatim exists or DSCRIBE_VERBATIM=1.
    static var verbatim: Bool { ProcessInfo.processInfo.environment["DSCRIBE_VERBATIM"] == "1" || FileManager.default.fileExists(atPath: dir + "/verbatim") }
    /// Transcripts of at most this many words skip the cleanup model (0 disables). DSCRIBE_SHORT_SKIP_WORDS overrides; default 2.
    static var shortSkipWords: Int { Int(ProcessInfo.processInfo.environment["DSCRIBE_SHORT_SKIP_WORDS"] ?? "") ?? 2 }
    static func ensureDir() {
        // One-time migration from the project's earlier name (~/.mumble).
        let legacy = NSHomeDirectory() + "/." + "mumble"
        if FileManager.default.fileExists(atPath: legacy), !FileManager.default.fileExists(atPath: dir) {
            try? FileManager.default.moveItem(atPath: legacy, toPath: dir)
        }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let dict = dir + "/dictionary.txt"
        if !FileManager.default.fileExists(atPath: dict) {
            try? "# One term per line: names, jargon, product names to spell correctly\n".write(toFile: dict, atomically: true, encoding: .utf8)
        }
        let snip = dir + "/snippets.txt"
        if !FileManager.default.fileExists(atPath: snip) {
            try? "# Snippets: say the trigger and DScribe pastes the expansion. Expansions are never sent to the AI.\n# One per line: trigger => expansion. \\n in the expansion is a line break. Lines starting with # are ignored.\n# my calendly => https://calendly.com/your-name/30min\n# my address => 221B Baker Street\\nLondon NW1 6XE\n".write(toFile: snip, atomically: true, encoding: .utf8)
        }
        let inst = dir + "/instructions.txt"
        if !FileManager.default.fileExists(atPath: inst) {
            try? "# Custom prompt instructions for dictation (lines starting with # are ignored).\n# Example: Transcribe Hindi speech in Romanized Hinglish (Latin script) instead of Devanagari.\n".write(toFile: inst, atomically: true, encoding: .utf8)
        }
        let prof = dir + "/profiles.txt"
        if !FileManager.default.fileExists(atPath: prof) {
            try? "# Per-app prompt overrides: AppName: instruction (lines starting with # are ignored).\n# Example: WhatsApp: Use casual Hinglish.\n# Example: Mail: Use formal English.\n".write(toFile: prof, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Hotkey

/// Push-to-talk modifier key. rawValue is the macOS virtual keyCode.
enum Hotkey: Int, CaseIterable, Identifiable {
    case rightOption = 61, leftOption = 58, rightCommand = 54, rightControl = 62, rightShift = 60, fn = 63
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .rightOption: return "Right ⌥ Option"
        case .leftOption: return "Left ⌥ Option"
        case .rightCommand: return "Right ⌘ Command"
        case .rightControl: return "Right ⌃ Control"
        case .rightShift: return "Right ⇧ Shift"
        case .fn: return "fn"
        }
    }
    var short: String {
        switch self {
        case .rightOption: return "Right ⌥"
        case .leftOption: return "Left ⌥"
        case .rightCommand: return "Right ⌘"
        case .rightControl: return "Right ⌃"
        case .rightShift: return "Right ⇧"
        case .fn: return "fn"
        }
    }
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .rightOption, .leftOption: return .option
        case .rightCommand: return .command
        case .rightControl: return .control
        case .rightShift: return .shift
        case .fn: return .function
        }
    }
    static var current: Hotkey {
        get { Hotkey(rawValue: UserDefaults.standard.integer(forKey: "hotkeyCode")) ?? .rightOption }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "hotkeyCode") }
    }
}

