import Cocoa
import Combine
import AVFoundation
import ApplicationServices
import ServiceManagement

// MARK: - UI state

enum NavTab: String, CaseIterable, Identifiable {
    case overview, personalize, history, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Overview"
        case .personalize: return "Personalize"
        case .history: return "History"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .overview: return "waveform.circle"
        case .personalize: return "slider.horizontal.3"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}

enum PersonalizeTab: String, CaseIterable, Identifiable {
    case instructions, dictionary, snippets, profiles
    var id: String { rawValue }
    var title: String {
        switch self {
        case .instructions: return "Instructions"
        case .dictionary: return "Dictionary"
        case .snippets: return "Snippets"
        case .profiles: return "App Profiles"
        }
    }
    var fileName: String {
        switch self {
        case .instructions: return "instructions.txt"
        case .dictionary: return "dictionary.txt"
        case .snippets: return "snippets.txt"
        case .profiles: return "profiles.txt"
        }
    }
}

final class AppState: ObservableObject {
    static let shared = AppState()
    struct Entry: Identifiable, Codable {
        let id = UUID()   // not saved
        let date: Date; let text: String; let model: String; let app: String?
        enum CodingKeys: String, CodingKey { case date, text, model, app }
    }
    @Published var selectedTab: NavTab = .overview
    @Published var personalizeTab: PersonalizeTab = .instructions
    @Published var keySource: String? = nil
    @Published var mic = false
    @Published var ax = false
    @Published var phase = "Ready"
    @Published var lastError: String? = nil
    @Published var history: [Entry] = []
    @Published var saveHistory: Bool = UserDefaults.standard.object(forKey: "saveHistory") as? Bool ?? true { didSet { UserDefaults.standard.set(saveHistory, forKey: "saveHistory") } }
    @Published var hotkey: Hotkey = Hotkey.current { didSet { Hotkey.current = hotkey } }
    @Published var handsFreeEnabled: Bool = UserDefaults.standard.object(forKey: "handsFree") as? Bool ?? true { didSet { UserDefaults.standard.set(handsFreeEnabled, forKey: "handsFree") } }
    @Published var scriptMode: ScriptMode = Config.scriptMode { didSet { Config.scriptMode = scriptMode } }
    @Published var styleMode: StyleMode = Config.styleMode { didSet { Config.styleMode = styleMode } }
    @Published var instructionsText: String = Config.instructionsRaw { didSet { Config.instructionsRaw = instructionsText } }
    @Published var dictionaryTerms: [String] = Config.dictionaryTerms
    @Published var snippetItems: [Snippet] = Config.snippets
    @Published var profileItems: [AppProfile] = Config.profiles
    @Published var newTerm = ""
    @Published var newTrigger = ""
    @Published var newExpansion = ""
    struct Diagnostic: Identifiable {
        let id = UUID()
        let date: Date
        let durationSec: Double
        let latencyMs: Int
        let model: String
        let app: String?
        let error: String?
    }
    @Published var newProfileApp = ""
    @Published var newProfileRule = ""
    @Published var newProfileScript: ScriptMode? = nil
    @Published var newProfileStyle: StyleMode? = nil
    @Published var selectedModel: String = Config.selectedModel { didSet { Config.selectedModel = selectedModel } }
    @Published var muteOnDictate: Bool = Config.muteOnDictate { didSet { Config.muteOnDictate = muteOnDictate } }
    @Published var directAXInsert: Bool = Config.directAXInsert { didSet { Config.directAXInsert = directAXInsert } }
    @Published var offlineFallback: Bool = Config.offlineFallback { didSet { Config.offlineFallback = offlineFallback } }
    @Published var globalShortcuts: Bool = Config.globalShortcuts { didSet { Config.globalShortcuts = globalShortcuts } }
    @Published var diagnostics: [Diagnostic] = []
    @Published var backupStatus: String = ""
    @Published var micUID: String = Config.micUID { didSet { Config.micUID = micUID } }
    @Published var availableMics: [AudioInputDevice] = AudioInputDevice.list()
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled
    @Published var keyInput = ""
    @Published var keyMsg = ""
    @Published var tryText = ""
    @Published var historyQuery = ""
    @Published var confirmClear = false
    @Published var copiedEntryID: UUID? = nil
    init() { history = saveHistory ? HistoryStore.load() : [] }

    func refresh() {
        keySource = Config.lookup()?.source
        mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        ax = AXIsProcessTrusted()
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
    func refreshMics() { availableMics = AudioInputDevice.list() }
    func reloadPersonalization() {
        let diskInst = Config.instructionsRaw
        if diskInst != instructionsText { instructionsText = diskInst }
        dictionaryTerms = Config.dictionaryTerms
        snippetItems = Config.snippets
        profileItems = Config.profiles
    }
    func addTerm() {
        let t = newTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if !dictionaryTerms.contains(t) {
            dictionaryTerms.append(t)
            Config.saveDictionary(dictionaryTerms)
        }
        newTerm = ""
    }
    func removeTerm(_ term: String) {
        dictionaryTerms.removeAll { $0 == term }
        Config.saveDictionary(dictionaryTerms)
    }
    func addSnippet() {
        let tr = newTrigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let ex = newExpansion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tr.isEmpty, !ex.isEmpty else { return }
        snippetItems.append(Snippet(trigger: tr, expansion: ex))
        Config.saveSnippets(snippetItems)
        newTrigger = ""; newExpansion = ""
    }
    func removeSnippet(_ id: UUID) {
        snippetItems.removeAll { $0.id == id }
        Config.saveSnippets(snippetItems)
    }
    func editSnippet(_ s: Snippet) {
        newTrigger = s.trigger; newExpansion = s.expansion
        removeSnippet(s.id)
    }
    func addProfile() {
        let app = newProfileApp.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = newProfileRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !app.isEmpty, (!rule.isEmpty || newProfileScript != nil || newProfileStyle != nil) else { return }
        profileItems.append(AppProfile(app: app, instruction: rule, script: newProfileScript, style: newProfileStyle))
        Config.saveProfiles(profileItems)
        newProfileApp = ""; newProfileRule = ""; newProfileScript = nil; newProfileStyle = nil
    }
    func removeProfile(_ id: UUID) {
        profileItems.removeAll { $0.id == id }
        Config.saveProfiles(profileItems)
    }
    func editProfile(_ p: AppProfile) {
        newProfileApp = p.app; newProfileRule = p.instruction
        newProfileScript = p.script; newProfileStyle = p.style
        removeProfile(p.id)
    }
    func logDiagnostic(durationSec: Double, latencyMs: Int, model: String, app: String?, error: String? = nil) {
        diagnostics.insert(Diagnostic(date: Date(), durationSec: durationSec, latencyMs: latencyMs, model: model, app: app, error: error), at: 0)
        if diagnostics.count > 30 { diagnostics.removeLast() }
    }
    func runningAppNames() -> [String] {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
        let fromHist = history.compactMap(\.app)
        return Array(Set(running + fromHist)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            lastError = "Launch at login: \(error.localizedDescription)"
        }
    }
    func add(text: String, model: String, app: String? = nil) {
        let e = Entry(date: Date(), text: text, model: model, app: app)
        history.insert(e, at: 0)
        if history.count > HistoryStore.cap { history.removeLast() }
        if saveHistory { HistoryStore.append(e) }
        lastError = nil
    }
    func copyHistoryEntry(_ e: Entry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(e.text, forType: .string)
        copiedEntryID = e.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copiedEntryID == e.id { self?.copiedEntryID = nil }
        }
    }
    func removeHistoryEntry(_ id: UUID) {
        history.removeAll { $0.id == id }
        if saveHistory { HistoryStore.saveAll(history) }
    }
    func clearHistory() { history = []; HistoryStore.clear() }
    var ready: Bool { keySource != nil && mic && ax }
}

