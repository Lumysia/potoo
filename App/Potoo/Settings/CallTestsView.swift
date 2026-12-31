import BurrowCore
import Network
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI
#if os(iOS)
import UIKit
#endif

struct CallTestsView: View {
    let tests: CallTests
    let burrow: Burrow?

    var body: some View {
        SettingsForm {
            if tests.isOffered {
                Section("Sound") {
                    ForEach(SoundPlace.allCases, id: \.self) { place in
                        PageLink {
                            SoundTestView(tests: tests, place: place)
                        } label: {
                            LabeledContent { tests.results.sound[place].map(result) } label: { Text(place.title) }
                        }
                    }
                }
            }
            if let burrow {
                Section("Connection") {
                    PageLink {
                        ConnectionTestView(tests: tests, burrow: burrow)
                    } label: {
                        LabeledContent { tests.results.connection.last.map(result) } label: { Text("Connection to a Device") }
                    }
                }
            }
            if !tests.results.isEmpty {
                Section {
                    ShareLink(item: tests.results.shared) { Label("Share Results", systemImage: "square.and.arrow.up") }
                    Button("Copy Results", systemImage: "doc.on.doc", action: copy)
                        .controllerFocus(action: copy)
                }
            }
        }
        .navigationTitle("Calls")
    }

    private func result(_ reading: SoundReading) -> Text { Text(reading.speechAnswer?.title ?? "Tested") }

    private func result(_ reading: ConnectionReading) -> Text { reading.median.map { Text(verbatim: milliseconds($0)) } ?? Text("Nothing comes back") }

    private func copy() { Pasteboard.copy(tests.results.shared, sensitive: false) }
}

private struct SoundTestView: View {
    let tests: CallTests
    let place: SoundPlace
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var tests = tests
        SettingsForm {
            Section {
                TestStatus(title: Text(title), systemImage: symbol)
            }
            if tests.step == nil, let reading = tests.results.sound[place] {
                Section("What You Heard") {
                    AnswerPicker(title: "Music While the Microphone Was On", answers: SoundReading.Music.allCases, chosen: reading.musicAnswer, name: { $0.title }) { tests.answer($0, on: place) }
                    AnswerPicker(title: "Your Voice in the Recording", answers: SoundReading.Speech.allCases, chosen: reading.speechAnswer, name: { $0.title }) { tests.answer($0, on: place) }
                }
            }
            Section {
                if tests.step != nil {
                    Button("Stop", role: .cancel) { tests.stopSound() }
                        .controllerFocus { tests.stopSound() }
                } else {
                    Button("Start") { tests.testSound() }
                        .controllerFocus { if canStart { tests.testSound() } }
                        .disabled(!canStart)
                }
            }
        }
        .navigationTitle(Text(place.title))
        .task { await tests.followPlace() }
        .onDisappear { tests.stopSound() }
        .onChange(of: scenePhase) { if scenePhase == .background { tests.stopSound() } }
        .failureAlert($tests.failure)
    }

    private var canStart: Bool { !tests.isSoundTaken && tests.place == place }

    private var title: LocalizedStringResource {
        if let step = tests.step { return step.title }
        if tests.isSoundTaken { return "End the call or the game first" }
        guard tests.place == place else { return place == .speaker ? "Disconnect your headphones" : "Connect your headphones" }
        return tests.results.sound[place] == nil ? "Set the volume you play with" : "Done"
    }

    private var symbol: String {
        if let step = tests.step { return step.systemImage }
        return place == .speaker ? "speaker.wave.2" : "headphones"
    }
}

private struct ConnectionTestView: View {
    let tests: CallTests
    let burrow: Burrow
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var tests = tests
        SettingsForm {
            if tests.connecting == .idle {
                results
                choices
            } else {
                Section {
                    TestStatus(title: Text(title), systemImage: symbol)
                } footer: {
                    if tests.connecting == .running, DeviceClass.isPhone { Text("Turn Wi-Fi off and on in Control Center to test the change too.") }
                }
                Section {
                    Button("Stop", role: .cancel) { tests.stopConnection() }
                        .controllerFocus { tests.stopConnection() }
                        .disabled(tests.connecting == .finishing)
                }
            }
        }
        .navigationTitle("Connection")
        .task {
            for await path in NWPathMonitor() { tests.moved(to: NetworkKind(path)) }
        }
        .onDisappear { tests.stopConnection() }
        .onChange(of: scenePhase) { if scenePhase == .background { tests.stopConnection() } }
        .failureAlert($tests.failure)
    }

    @ViewBuilder
    private var results: some View {
        let readings = tests.results.connection
        if !readings.isEmpty {
            ForEach(Array(readings.enumerated()), id: \.offset) { _, reading in
                Section {
                    LabeledContent("Delay", value: reading.median.map(milliseconds) ?? "–").controllerFocus()
                    LabeledContent("Lost", value: reading.lost.formatted(.percent.precision(.fractionLength(0...1)))).controllerFocus()
                    LabeledContent("Longest Silence", value: milliseconds(reading.longestGap)).controllerFocus()
                } header: {
                    Text(reading.network.title)
                }
            }
        }
    }

    @ViewBuilder
    private var choices: some View {
        let devices = tests.devices(on: burrow)
        let friends = tests.friends(on: burrow)
        if devices.isEmpty, friends.isEmpty {
            Section { Text("Nobody is online").foregroundStyle(.secondary) }
        }
        if !devices.isEmpty {
            Section("Test with Your Device") {
                ForEach(devices) { device in
                    Button { tests.testConnection(with: device, on: burrow) } label: { Text(verbatim: device.name) }
                        .controllerFocus { tests.testConnection(with: device, on: burrow) }
                }
            }
        }
        if !friends.isEmpty {
            Section("Test with a Friend") {
                ForEach(friends) { friend in
                    Button { tests.testConnection(with: friend, on: burrow) } label: { Text(verbatim: friend.displayName) }
                        .controllerFocus { tests.testConnection(with: friend, on: burrow) }
                }
            }
        }
    }

    private var title: LocalizedStringResource {
        switch tests.connecting {
        case .idle, .asking: "Connecting…"
        case .running: tests.isHeard ? "Connected" : "Nothing comes back"
        case .finishing: "Working it out…"
        }
    }

    private var symbol: String {
        switch tests.connecting {
        case .idle, .asking, .finishing: "hourglass"
        case .running: tests.isHeard ? "checkmark.circle" : "exclamationmark.triangle"
        }
    }
}

private func milliseconds(_ value: Double) -> String {
    Duration.milliseconds(value).formatted(.units(allowed: [.milliseconds], width: .abbreviated))
}

private struct TestStatus: View {
    let title: Text
    let systemImage: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            title
                .font(.title2.bold())
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .accessibilityElement(children: .combine)
    }
}

private struct AnswerPicker<Answer: Hashable>: View {
    let title: LocalizedStringResource
    let answers: [Answer]
    let chosen: Answer?
    let name: (Answer) -> LocalizedStringResource
    let choose: (Answer) -> Void

    var body: some View {
        let selection = Binding<Answer?>(get: { chosen }, set: { if let answer = $0 { choose(answer) } })
        Picker(selection: selection) {
            if chosen == nil { Text("Choose").tag(Answer?.none) }
            ForEach(answers, id: \.self) { Text(name($0)).tag(Optional($0)) }
        } label: {
            Text(title)
        }
        .controllerPicker(selection, options: answers.map(Optional.some), title: Text(title)) { $0.map { Text(name($0)) } ?? Text("Choose") }
    }
}

extension View {
    func connectionTestQuestion(_ answers: ConnectionTestAnswers, inFront: Bool) -> some View {
        question(inFront ? answers.asking.map { request in
            ChoiceList(id: request.id.uuidString, title: Text("Test the Connection?"), message: Text("\(answers.friend?.displayName ?? "") wants to test how calls would reach you. It ends when they stop."), choices: [
                Choice(id: "accept", title: Text("Accept"), isDefault: true) { answers.answer(true) },
            ], cancelTitle: Text("Decline"))
        } : nil, style: .alert) { answers.answer(false) }
    }
}

private extension DeviceClass {
    static var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
}

private extension NetworkKind {
    init?(_ path: NWPath) {
        guard path.status == .satisfied else { return nil }
        self = if path.usesInterfaceType(.wiredEthernet) { .wired } else if path.usesInterfaceType(.wifi) { .wifi } else if path.usesInterfaceType(.cellular) { .mobile } else { .other }
    }

    var title: LocalizedStringResource {
        switch self {
        case .wifi: "Wi-Fi"
        case .mobile: "Mobile Network"
        case .wired: "Ethernet"
        case .other: "Other Network"
        }
    }
}

private extension SoundPlace {
    var title: LocalizedStringResource {
        switch self {
        case .speaker: "Speaker"
        case .headphones: "Headphones"
        }
    }
}

private extension SoundTestStep {
    var title: LocalizedStringResource {
        switch self {
        case .listen: "Listen to the music"
        case .quiet: "Don’t speak"
        case .speak: "Count from one to ten"
        case .hear: "Listen to your recording"
        case .reckon: "Working it out…"
        }
    }

    var systemImage: String {
        switch self {
        case .listen: "music.note"
        case .quiet: "speaker.zzz"
        case .speak: "mic.fill"
        case .hear: "ear"
        case .reckon: "hourglass"
        }
    }
}

private extension SoundReading.Music {
    var title: LocalizedStringResource {
        switch self {
        case .same: "The Same"
        case .quieter: "Quieter"
        case .worse: "Worse"
        }
    }
}

private extension SoundReading.Speech {
    var title: LocalizedStringResource {
        switch self {
        case .clear: "Easy to Hear"
        case .withMusic: "Easy to Hear, with Music"
        case .unclear: "Hard to Hear"
        }
    }
}
