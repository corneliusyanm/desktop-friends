import SwiftUI

/// Settings and stats window. Lists are edited as plain text, one entry per line.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            WatcherSettings(model: model).tabItem { Label("Watcher", systemImage: "eye") }
            GeneralSettings(model: model).tabItem { Label("General", systemImage: "gearshape") }
            StatsView(model: model).tabItem { Label("Stats", systemImage: "chart.bar") }
        }
        .padding(16)
        .frame(width: 520, height: 560)
    }
}

/// Text being edited in a settings list. Kept by the app model, because the Command Line
/// Tools ship no SwiftUI macro plugin, so `@State` is not available in this build setup.
@MainActor
@Observable
final class TextBuffer {
    var text: String
    init(_ text: String) { self.text = text }
}

/// A list of strings edited as text, one per line.
private struct LinesEditor: View {
    let title: String
    let buffer: TextBuffer
    let save: ([String]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            TextEditor(text: Binding(get: { buffer.text }, set: { new in
                buffer.text = new
                save(new.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            }))
            .font(.system(.body, design: .monospaced))
            .frame(height: 84)
            .border(.separator)
        }
    }
}

private struct WatcherSettings: View {
    let model: AppModel

    var body: some View {
        let config = model.watcherConfig
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Watch for distracting sites and apps", isOn: bind(\.enabled))
                LinesEditor(title: "Blocked sites", buffer: model.buffer("sites", config.blockedDomains)) { v in
                    model.updateWatcher { $0.blockedDomains = v }
                }
                LinesEditor(title: "Blocked apps (bundle ids, for example com.valvesoftware.steam)",
                            buffer: model.buffer("apps", config.blockedApps)) { v in
                    model.updateWatcher { $0.blockedApps = v }
                }
                Menu("Add a running app to the blocked list") {
                    ForEach(model.runningApps, id: \.id) { app in
                        Button(app.name) { model.addBlockedApp(app.id) }
                    }
                }
                .fixedSize()
                LinesEditor(title: "Always allowed (a site, or an address that starts with...)",
                            buffer: model.buffer("allow", config.allowlist)) { v in
                    model.updateWatcher { $0.allowlist = v }
                }
                Divider()
                Toggle("Only during work hours", isOn: bind(\.schedule.enabled))
                HStack {
                    Stepper("From \(clock(config.schedule.startMinute))", value: bind(\.schedule.startMinute), in: 0...1410, step: 30)
                    Stepper("to \(clock(config.schedule.endMinute))", value: bind(\.schedule.endMinute), in: 0...1410, step: 30)
                }
                HStack(spacing: 6) {
                    ForEach(1...7, id: \.self) { day in
                        Toggle(Calendar.current.veryShortWeekdaySymbols[day - 1], isOn: Binding(
                            get: { model.watcherConfig.schedule.weekdays.contains(day) },
                            set: { on in model.updateWatcher { if on { $0.schedule.weekdays.insert(day) } else { $0.schedule.weekdays.remove(day) } } }))
                            .toggleStyle(.button)
                    }
                }
                Divider()
                Text("Escalation (seconds on a blocked site)").font(.headline)
                Stepper("Dog sits and stares after \(Int(config.timings.stare)) s", value: bind(\.timings.stare), in: 5...600, step: 5)
                Stepper("Dogs bark after \(Int(config.timings.bark)) s", value: bind(\.timings.bark), in: 10...900, step: 5)
                Toggle("Close the tab or hide the app after \(Int(config.timings.close)) s", isOn: bind(\.closeTabEnabled))
                Stepper("Close after \(Int(config.timings.close)) s", value: bind(\.timings.close), in: 20...1800, step: 10)
                    .disabled(!config.closeTabEnabled)
                Divider()
                Stepper("Break length: \(config.snoozeMinutes) min", value: bind(\.snoozeMinutes), in: 1...30)
                Stepper("Breaks per day: \(config.snoozesPerDay)", value: bind(\.snoozesPerDay), in: 0...12)
            }
            .padding(.trailing, 8)
        }
    }

    private func bind<T>(_ path: WritableKeyPath<WatcherConfig, T>) -> Binding<T> {
        Binding(get: { model.watcherConfig[keyPath: path] }, set: { value in model.updateWatcher { $0[keyPath: path] = value } })
    }

    private func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

private struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        let _ = model.revision
        Form {
            Section("Dogs") {
                ForEach(model.allPets, id: \.id) { pet in
                    Toggle("Show \(pet.name)", isOn: Binding(get: { model.isShown(pet.id) }, set: { model.setShown(pet.id, $0) }))
                }
            }
            Section {
                Picker("Dogs' Energy", selection: Binding(get: { model.dogsEnergy }, set: { model.setDogsEnergy($0) })) {
                    Text("Active").tag(Liveliness.active)
                    Text("Chill: walk less and slower, rest more").tag(Liveliness.chill)
                }
            }
            Section("Dog size on each screen") {
                ForEach(model.screenNames, id: \.self) { screen in
                    LabeledContent("\(screen), \(Int((model.dogSize(onScreen: screen) * 100).rounded()))%") {
                        Slider(value: Binding(get: { model.dogSize(onScreen: screen) }, set: { model.setDogSize($0, onScreen: screen) }),
                               in: AppSettings.sizeRange)
                            .frame(width: 200)
                    }
                }
            }
            Section("Where they walk") {
                Toggle("Walk to other screens by themselves",
                       isOn: Binding(get: { model.walksBetweenScreens }, set: { model.setWalksBetweenScreens($0) }))
                Toggle("Walk on the screen edge, not on the Dock",
                       isOn: Binding(get: { model.walksOnScreenEdge }, set: { model.setWalksOnScreenEdge($0) }))
                Stepper("Height of their area: \(Int(model.stripHeight)) pt", value: Binding(get: { model.stripHeight }, set: { model.setStripHeight($0) }),
                        in: 120...400, step: 20)
            }
            Section("Sound") {
                Toggle("Mute sounds", isOn: Binding(get: { model.soundMuted }, set: { model.setSoundMuted($0) }))
                LabeledContent("Volume") {
                    Slider(value: Binding(get: { model.soundVolume }, set: { model.setSoundVolume($0) }), in: 0...1).frame(width: 200)
                }
            }
            Section {
                Toggle("Open Desktop Friends at login",
                       isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if let error = model.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } footer: {
                Text("All three dogs were made for this app.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct StatsView: View {
    let model: AppModel

    var body: some View {
        let _ = model.revision
        let days = model.stats.recent(7).reversed()
        VStack(alignment: .leading, spacing: 10) {
            Text("Last 7 days").font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    Text("Day").gridColumnAlignment(.leading)
                    Text("Slips")
                    Text("Minutes on blocked")
                    Text("Barks")
                    Text("Focus sessions")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(Array(days)) { day in
                    GridRow {
                        Text(day.day).gridColumnAlignment(.leading)
                        Text("\(day.distractionEvents)")
                        Text(String(format: "%.1f", day.secondsOnBlocked / 60))
                        Text("\(day.barks)")
                        Text("\(day.focusSessions)")
                    }
                    .monospacedDigit()
                }
            }
            Text("Kept only on this Mac, in the app's own folder.").font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
