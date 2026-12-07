import Cocoa
import SwiftUI
import AVFoundation
import ApplicationServices

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material; v.blendingMode = blendingMode; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material; v.blendingMode = blendingMode
    }
}

struct CardSection<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(.primary)
                Spacer()
                if let trailing { trailing }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct StatusRow: View {
    let ok: Bool; let title: String; let detail: String
    var action: (title: String, run: () -> Void)? = nil
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(ok ? .green : .orange).font(.system(size: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            if !ok, let a = action { Button(a.title, action: a.run).controlSize(.small) }
        }
    }
}

struct MainView: View {
    @ObservedObject var st = AppState.shared
    let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().opacity(0.35)
            detailArea
        }
        .frame(minWidth: 660, minHeight: 500)
        .background(Color(white: 0.06))
        .preferredColorScheme(.dark)
        .tint(.white)
        .onAppear { st.refresh(); st.refreshMics(); st.reloadPersonalization() }
        .onReceive(timer) { _ in st.refresh() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text("DScribe").font(.system(size: 14, weight: .bold))
                    Text("v\(Updater.currentVersion)").font(.system(size: 10)).foregroundColor(.secondary)
                }
            }
            .padding(.top, 28)
            .padding(.horizontal, 12)

            VStack(spacing: 4) {
                ForEach(NavTab.allCases) { tab in
                    let active = st.selectedTab == tab
                    Button {
                        st.selectedTab = tab
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.icon).font(.system(size: 13, weight: .medium)).frame(width: 18)
                            Text(tab.title).font(.system(size: 13, weight: active ? .semibold : .regular))
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .foregroundColor(active ? .white : .secondary)
                        .background(active ? Color.white.opacity(0.11) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)

            Spacer()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(st.ready ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(st.ready ? st.phase : "Setup needed").font(.system(size: 11, weight: .medium))
                }
                Text("Hold \(st.hotkey.short) to dictate").font(.system(size: 10)).foregroundColor(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(0.07), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .frame(width: 178)
        .background(VisualEffectView(material: .sidebar, blendingMode: .withinWindow))
    }

    private var detailArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch st.selectedTab {
                case .overview: overviewTab
                case .personalize: personalizeTab
                case .history: historyTab
                case .settings: settingsTab
                }
            }
            .padding(24)
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var overviewTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Overview").font(.system(size: 20, weight: .bold))
                    Text("Hold \(st.hotkey.short), speak, release — text pastes at your cursor.").font(.system(size: 12)).foregroundColor(.secondary)
                }
                Spacer()
            }

            if st.ready {
                CardSection(title: "Status") {
                    HStack(spacing: 10) {
                        statusPill(ok: true, text: "API Key")
                        statusPill(ok: true, text: "Microphone")
                        statusPill(ok: true, text: "Accessibility")
                        Spacer()
                        Text(st.keySource ?? "").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }
            } else {
                CardSection(title: "Setup Required") {
                    VStack(alignment: .leading, spacing: 10) {
                        StatusRow(ok: st.keySource != nil, title: "Gemini API key",
                                  detail: st.keySource.map { "Found in \($0)" } ?? "Not found. Paste one below, or add export GEMINI_API_KEY=… to ~/.zshenv")
                        if st.keySource == nil || !st.keyMsg.isEmpty {
                            HStack {
                                SecureField("Paste Gemini API key", text: $st.keyInput).textFieldStyle(.roundedBorder)
                                Button("Save & Test") { saveKey() }.buttonStyle(.borderedProminent).tint(.white).foregroundColor(.black)
                                    .disabled(st.keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                            if !st.keyMsg.isEmpty { Text(st.keyMsg).font(.system(size: 11)).foregroundColor(st.keyMsg == "Key works ✓" ? .green : .red) }
                            Link("Get a free key at aistudio.google.com/apikey", destination: URL(string: "https://aistudio.google.com/apikey")!).font(.system(size: 11))
                        }
                        Divider().opacity(0.3)
                        StatusRow(ok: st.mic, title: "Microphone", detail: st.mic ? "Allowed" : "Needed to hear you",
                                  action: ("Allow", { AVCaptureDevice.requestAccess(for: .audio) { _ in
                                      DispatchQueue.main.async { AppState.shared.refresh() } }
                                      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }))
                        Divider().opacity(0.3)
                        StatusRow(ok: st.ax, title: "Accessibility", detail: st.ax ? "Allowed" : "Needed to detect the hotkey and paste text",
                                  action: ("Open Settings", {
                                      let o = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                                      _ = AXIsProcessTrustedWithOptions(o) }))
                    }
                }
            }

            CardSection(title: "Quick Controls", trailing: AnyView(
                Button("Custom Rules…") { st.selectedTab = .personalize; st.personalizeTab = .instructions }.font(.system(size: 11)).buttonStyle(.link)
            )) {
                VStack(alignment: .leading, spacing: 10) {
                    presetControls
                    Divider().opacity(0.25)
                    Text("\(st.dictionaryTerms.count) dictionary terms · \(st.snippetItems.count) snippets · \(st.profileItems.count) app profiles")
                        .font(.system(size: 10.5)).foregroundColor(.secondary)
                }
            }

            CardSection(title: "Try It", trailing: AnyView(
                HStack(spacing: 10) {
                    if !st.tryText.isEmpty {
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(st.tryText, forType: .string) }
                            .font(.system(size: 11)).buttonStyle(.link)
                        Button("Clear") { st.tryText = "" }
                            .font(.system(size: 11)).buttonStyle(.link)
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Click inside the box, then hold \(st.hotkey.short) and speak. Press Esc while recording to cancel.").font(.system(size: 11)).foregroundColor(.secondary)
                    TextEditor(text: $st.tryText).font(.system(size: 13)).frame(height: 110)
                        .padding(6)
                        .background(Color.black.opacity(0.28))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.1), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    if !st.tryText.isEmpty {
                        let words = st.tryText.split(whereSeparator: \.isWhitespace).count
                        Text("\(words) words · \(st.tryText.count) chars").font(.system(size: 10)).foregroundColor(.secondary)
                    }
                    if let e = st.lastError { Text("Last error: \(e)").font(.system(size: 11)).foregroundColor(.red) }
                }
            }
        }
    }

    private func statusPill(ok: Bool, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 11)).foregroundColor(ok ? .green : .orange)
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
    }

    private var personalizeTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Personalize").font(.system(size: 20, weight: .bold))
                    Text("Rules, dictionary, snippets, and per-app behavior.").font(.system(size: 12)).foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    Config.ensureDir()
                    NSWorkspace.shared.open(URL(fileURLWithPath: Config.dir + "/" + st.personalizeTab.fileName))
                } label: {
                    Label("Open File", systemImage: "doc.text")
                        .font(.system(size: 11))
                }
                .controlSize(.small)
            }

            Picker("", selection: $st.personalizeTab) {
                ForEach(PersonalizeTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            switch st.personalizeTab {
            case .instructions: instructionsPanel
            case .dictionary: dictionaryPanel
            case .snippets: snippetsPanel
            case .profiles: profilesPanel
            }
        }
    }

    private var presetControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("Output Script").font(.system(size: 12, weight: .medium)).foregroundColor(.secondary).frame(width: 86, alignment: .leading)
                Picker("", selection: $st.scriptMode) {
                    ForEach(ScriptMode.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 200)
                Spacer()
            }
            HStack(spacing: 12) {
                Text("Writing Style").font(.system(size: 12, weight: .medium)).foregroundColor(.secondary).frame(width: 86, alignment: .leading)
                Picker("", selection: $st.styleMode) {
                    ForEach(StyleMode.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 340)
                Spacer()
            }
        }
    }

    private var instructionsPanel: some View {
        CardSection(title: "Prompt Instructions & Presets") {
            VStack(alignment: .leading, spacing: 12) {
                presetControls
                Divider().opacity(0.3)
                Text("Custom instructions (saved automatically to ~/.dscribe/instructions.txt; lines starting with # are ignored):").font(.system(size: 11)).foregroundColor(.secondary)
                TextEditor(text: $st.instructionsText).font(.system(size: 12, design: .monospaced)).frame(height: 150)
                    .padding(6)
                    .background(Color.black.opacity(0.28))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.1), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var dictionaryPanel: some View {
        CardSection(title: "Personal Dictionary (\(st.dictionaryTerms.count))") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("Add term, name, or jargon (e.g. GitHub, Kubernetes)", text: $st.newTerm)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { st.addTerm() }
                    Button("Add") { st.addTerm() }.buttonStyle(.borderedProminent).tint(.white).foregroundColor(.black)
                        .disabled(st.newTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if st.dictionaryTerms.isEmpty {
                    Text("No custom terms yet. Add names or technical jargon so DScribe spells them accurately.").font(.system(size: 11)).foregroundColor(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(st.dictionaryTerms, id: \.self) { term in
                            HStack {
                                Text(term).font(.system(size: 12, weight: .medium))
                                Spacer()
                                Button { st.removeTerm(term) } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                                }.buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
    }

    private var snippetsPanel: some View {
        CardSection(title: "Voice Snippets (\(st.snippetItems.count))") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("Trigger (e.g. my email)", text: $st.newTrigger).textFieldStyle(.roundedBorder).frame(maxWidth: 160)
                    TextField("Expansion (e.g. you@example.com)", text: $st.newExpansion).textFieldStyle(.roundedBorder)
                        .onSubmit { st.addSnippet() }
                    Button("Add") { st.addSnippet() }.buttonStyle(.borderedProminent).tint(.white).foregroundColor(.black)
                        .disabled(st.newTrigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || st.newExpansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if st.snippetItems.isEmpty {
                    Text("Say a trigger phrase and DScribe pastes the expansion locally without sending it to AI.").font(.system(size: 11)).foregroundColor(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(st.snippetItems) { s in
                            HStack(alignment: .top, spacing: 8) {
                                Text(s.trigger).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                                Text("→").font(.system(size: 12)).foregroundColor(.secondary)
                                Text(s.expansion).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(2)
                                Spacer()
                                Button { st.editSnippet(s) } label: {
                                    Image(systemName: "pencil").font(.system(size: 11)).foregroundColor(.secondary)
                                }.buttonStyle(.plain).help("Edit")
                                Button { st.removeSnippet(s.id) } label: {
                                    Image(systemName: "trash").font(.system(size: 11)).foregroundColor(.secondary)
                                }.buttonStyle(.plain).help("Delete")
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
    }

    private var profilesPanel: some View {
        CardSection(title: "Per-App Profiles (\(st.profileItems.count))") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("App (e.g. WhatsApp)", text: $st.newProfileApp).textFieldStyle(.roundedBorder).frame(maxWidth: 150)
                    Menu {
                        ForEach(st.runningAppNames(), id: \.self) { name in
                            Button(name) { st.newProfileApp = name }
                        }
                    } label: {
                        Image(systemName: "apps.iphone")
                    }.menuStyle(.borderlessButton).frame(width: 26).help("Pick a running or recent app")
                    TextField("Instruction (optional if Script/Style set)", text: $st.newProfileRule).textFieldStyle(.roundedBorder)
                        .onSubmit { st.addProfile() }
                    Button("Add") { st.addProfile() }.buttonStyle(.borderedProminent).tint(.white).foregroundColor(.black)
                        .disabled(st.newProfileApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                  (st.newProfileRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && st.newProfileScript == nil && st.newProfileStyle == nil))
                }
                HStack(spacing: 12) {
                    Picker("Script", selection: $st.newProfileScript) {
                        Text("Inherit").tag(Optional<ScriptMode>.none)
                        ForEach(ScriptMode.allCases) { Text($0.title).tag(Optional($0)) }
                    }.pickerStyle(.menu).frame(maxWidth: 170)
                    Picker("Style", selection: $st.newProfileStyle) {
                        Text("Inherit").tag(Optional<StyleMode>.none)
                        ForEach(StyleMode.allCases) { Text($0.title).tag(Optional($0)) }
                    }.pickerStyle(.menu).frame(maxWidth: 170)
                }
                if st.profileItems.isEmpty {
                    Text("Match the frontmost app name to override script, style, or custom rules automatically.").font(.system(size: 11)).foregroundColor(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(st.profileItems) { p in
                            HStack(alignment: .top, spacing: 8) {
                                Text(p.app).font(.system(size: 11, weight: .semibold))
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Color.white.opacity(0.12)).clipShape(Capsule())
                                if let s = p.script {
                                    Text(s.title).font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.25)).clipShape(Capsule())
                                }
                                if let stMode = p.style {
                                    Text(stMode.title).font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.purple.opacity(0.25)).clipShape(Capsule())
                                }
                                if !p.instruction.isEmpty {
                                    Text(p.instruction).font(.system(size: 12)).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button { st.editProfile(p) } label: {
                                    Image(systemName: "pencil").font(.system(size: 11)).foregroundColor(.secondary)
                                }.buttonStyle(.plain).help("Edit")
                                Button { st.removeProfile(p.id) } label: {
                                    Image(systemName: "trash").font(.system(size: 11)).foregroundColor(.secondary)
                                }.buttonStyle(.plain).help("Delete")
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
    }

    private var historyTab: some View {
        let hits = historyMatches
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("History").font(.system(size: 20, weight: .bold))
                    Text("Stored locally in ~/.dscribe/history.jsonl.").font(.system(size: 12)).foregroundColor(.secondary)
                }
                Spacer()
                Toggle("Save history", isOn: $st.saveHistory).toggleStyle(.switch).font(.system(size: 12))
            }

            HStack {
                TextField("Search dictations…", text: $st.historyQuery).textFieldStyle(.roundedBorder)
                Button("Clear…") { st.confirmClear = true }.disabled(st.history.isEmpty)
                    .confirmationDialog("Delete all saved dictations?", isPresented: $st.confirmClear) {
                        Button("Delete All", role: .destructive) { st.clearHistory() }
                    }
            }

            if st.history.isEmpty {
                CardSection(title: "Recent Dictations") {
                    Text("Your dictations will show up here.").font(.system(size: 12)).foregroundColor(.secondary)
                }
            } else if hits.isEmpty {
                CardSection(title: "No Matches") {
                    Text("Try a different search term.").font(.system(size: 12)).foregroundColor(.secondary)
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(hits.prefix(historyQ.isEmpty ? 30 : 80)) { e in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(e.text).font(.system(size: 12.5)).textSelection(.enabled)
                                Text(historyMeta(e)).font(.system(size: 10.5)).foregroundColor(.secondary)
                            }
                            Spacer()
                            HStack(spacing: 8) {
                                Button { st.copyHistoryEntry(e) } label: {
                                    Image(systemName: st.copiedEntryID == e.id ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 12))
                                        .foregroundColor(st.copiedEntryID == e.id ? .green : .secondary)
                                }.buttonStyle(.plain).help("Copy")
                                Button { st.removeHistoryEntry(e.id) } label: {
                                    Image(systemName: "trash").font(.system(size: 11)).foregroundColor(.secondary)
                                }.buttonStyle(.plain).help("Delete")
                            }
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.04))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.07), lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private var settingsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Settings").font(.system(size: 20, weight: .bold))
                Text("Hotkey, audio input, startup, and updates.").font(.system(size: 12)).foregroundColor(.secondary)
            }

            CardSection(title: "Hotkey & Audio") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Push-to-talk key", selection: $st.hotkey) {
                        ForEach(Hotkey.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.menu)
                    Toggle("Hands-free: double-tap to start, tap again to stop", isOn: $st.handsFreeEnabled).font(.system(size: 12))
                    HStack {
                        Picker("Microphone", selection: $st.micUID) {
                            Text("System Default").tag("")
                            ForEach(st.availableMics) { Text($0.name).tag($0.uid) }
                        }.pickerStyle(.menu)
                        Button { st.refreshMics() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).help("Refresh audio devices")
                    }
                    Toggle("Mute speakers while dictating", isOn: $st.muteOnDictate).font(.system(size: 12))
                    Toggle("Direct text insertion (skip clipboard when supported)", isOn: $st.directAXInsert).font(.system(size: 12))
                    Toggle("Global shortcuts (⌥⇧V Paste Last, ⌥⇧H Toggle Hinglish)", isOn: $st.globalShortcuts).font(.system(size: 12))
                    Toggle("Launch DScribe at login", isOn: Binding(
                        get: { st.launchAtLogin },
                        set: { st.setLaunchAtLogin($0) }
                    )).font(.system(size: 12))
                }
            }

            CardSection(title: "Models & Reliability") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Cleanup & fallback model", selection: $st.selectedModel) {
                        Text("Auto (3.5-flash-lite → 3.5-flash)").tag("auto")
                        Text("gemini-3.5-flash-lite").tag("gemini-3.5-flash-lite")
                        Text("gemini-3.5-flash").tag("gemini-3.5-flash")
                        Text("gemini-3.8-flash").tag("gemini-3.8-flash")
                    }.pickerStyle(.menu)
                    Toggle("Offline fallback (Apple Speech when Gemini is unreachable)", isOn: $st.offlineFallback).font(.system(size: 12))
                    HStack(spacing: 10) {
                        Button("Export Settings…") { exportSettings() }
                        Button("Import Settings…") { importSettings() }
                        if !st.backupStatus.isEmpty {
                            Text(st.backupStatus).font(.system(size: 11)).foregroundColor(.secondary)
                        }
                    }
                }
            }

            if !st.diagnostics.isEmpty {
                CardSection(title: "Diagnostics (\(st.diagnostics.count))", trailing: AnyView(
                    Button("Clear") { st.diagnostics = [] }.font(.system(size: 11)).buttonStyle(.link)
                )) {
                    VStack(spacing: 6) {
                        ForEach(st.diagnostics.prefix(8)) { d in
                            HStack {
                                Text(d.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 10.5, design: .monospaced)).foregroundColor(.secondary)
                                Text(String(format: "%.1fs", d.durationSec)).font(.system(size: 10.5, design: .monospaced)).foregroundColor(.secondary)
                                Text("\(d.latencyMs)ms").font(.system(size: 10.5, design: .monospaced)).foregroundColor(d.error == nil ? .green : .orange)
                                Text(d.model).font(.system(size: 11)).lineLimit(1)
                                Spacer()
                                if let err = d.error {
                                    Text(err).font(.system(size: 10.5)).foregroundColor(.red).lineLimit(1)
                                } else if let app = d.app {
                                    Text(app).font(.system(size: 10.5)).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            if st.keySource != nil {
                CardSection(title: "Gemini API Key") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Using key from \(st.keySource ?? "")").font(.system(size: 11)).foregroundColor(.secondary)
                        HStack {
                            SecureField("Replace Gemini API key", text: $st.keyInput).textFieldStyle(.roundedBorder)
                            Button("Save & Test") { saveKey() }.disabled(st.keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if !st.keyMsg.isEmpty { Text(st.keyMsg).font(.system(size: 11)).foregroundColor(st.keyMsg == "Key works ✓" ? .green : .red) }
                    }
                }
            }

            UpdatesBox()
        }
    }

    /// Trimmed History search text.
    private var historyQ: String { st.historyQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Entries matching the History search, newest first. An empty search matches everything.
    private var historyMatches: [AppState.Entry] {
        let q = historyQ
        guard !q.isEmpty else { return st.history }
        return st.history.filter { $0.text.localizedStandardContains(q) || ($0.app?.localizedStandardContains(q) ?? false) }
    }
    /// "time · app · model"; the date is added when the entry isn't from today.
    private func historyMeta(_ e: AppState.Entry) -> String {
        let when = Calendar.current.isDateInToday(e.date) ? e.date.formatted(date: .omitted, time: .shortened) : e.date.formatted(date: .abbreviated, time: .shortened)
        let parts: [String?] = [when, e.app, e.model]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    func saveKey() {
        let k = st.keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        st.keyMsg = "Testing…"
        Task {
            let r = await Gemini.testKey(k)
            await MainActor.run {
                if r == "OK" {
                    Config.ensureDir()
                    let path = Config.dir + "/api_key"
                    try? k.write(toFile: path, atomically: true, encoding: .utf8)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
                    st.keyMsg = "Key works ✓"; st.keyInput = ""; st.refresh()
                } else { st.keyMsg = r }
            }
        }
    }

    func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "dscribe-backup.json"
        if panel.runModal() == .OK, let url = panel.url {
            do { try Config.exportBackup(to: url); st.backupStatus = "Exported ✓" }
            catch { st.backupStatus = "Export failed" }
        }
    }

    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try Config.importBackup(from: url)
                st.reloadPersonalization()
                st.backupStatus = "Imported ✓"
            } catch {
                st.backupStatus = "Import failed"
            }
        }
    }
}

