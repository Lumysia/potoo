import BurrowCore
import PotooAppModel
import SwiftUI

struct BellView: View {
    let bells: BellWays
    @Environment(\.openURL) private var openURL
    @State private var address = BellWays.newAddress().absoluteString

    var body: some View {
        SettingsForm {
            if bells.offersHolders { holders }
            if bells.hasRelay, !isOwn { relay }
            web
            ntfy
        }
        .busyScope()
        .navigationTitle("When Potoo Is Closed")
        .task { await bells.reload() }
        .task { await bells.followMacs() }
        .failureAlert(bells.failure) { bells.failure = nil }
    }

    private var isOwn: Bool { bells.holders == .ownDevices }

    private var holders: some View {
        Section {
            Picker("Who Rings", selection: Binding(get: { bells.holders }, set: { holders in Task { await bells.setHolders(holders) } })) {
                Text("Friends’ Devices").tag(BellHolders.friends)
                Text("My Mac").tag(BellHolders.ownDevices)
            }
        } footer: {
            if isOwn {
                if bells.ringingMacs.isEmpty {
                    Text("None of your Macs rings yet. Turn on Ring My Other Devices there, in Settings › Notifications.").foregroundStyle(Theme.failure)
                } else if bells.bells.isEmpty {
                    Text("Friends knew your earlier address. Set up a new one below, which only your devices will know.")
                } else {
                    Text("Only your devices know the address. While your Mac sleeps or is off, nothing rings, not even for a call.")
                }
            }
        }
    }

    private var relay: some View {
        Section {
            Toggle(BellWays.definition.title.shown, isOn: Binding(get: { bells.isRelayOn }, set: { on in Task { await bells.setRelay(on) } }))
        } footer: {
            Text("Friends’ devices send encrypted messages through a relay and Apple, and only this device can read them. The relay sees this device’s push address, the time and your friend’s IP address. Apple sees the push address and the time.")
        }
    }

    private var web: some View {
        Section {
            if bells.isWebOn {
                LabeledContent("Potoo Bell") { Text("On") }
            }
            Button("Open Potoo Bell") { openURL(BellWays.page) }
                .controllerFocus { openURL(BellWays.page) }
            PasteButton(payloadType: String.self) { texts in
                guard let text = texts.first else { return }
                Task { await bells.useWeb(text, waiting: String(localized: "Something new in Potoo"), call: String(localized: "Someone is calling you in Potoo")) }
            }
            if bells.isWebOn {
                AsyncButton("Turn Off", role: .destructive) { await bells.stopWeb() }
                    .controllerFocus()
            }
        } header: {
            Text("Potoo Bell")
        } footer: {
            if bells.isPasteRefused {
                Text("That isn’t an address from Potoo Bell. Copy it there again, then paste it here.").foregroundStyle(Theme.failure)
            } else if bells.isWebOn {
                Text("For a new address, choose New Address in Potoo Bell and paste it here. The old one stops working.")
            } else {
                Text(isOwn ? "Open the page in Safari, add it to your Home Screen, copy its address and paste it here. Its notifications say that something is new, not who wrote. Apple sees the time, your Mac’s IP address and which notifications are calls." : "Open the page in Safari, add it to your Home Screen, copy its address and paste it here. Its notifications say that something is new, not who wrote. Apple sees the time, your friend’s IP address and which notifications are calls.")
            }
        }
    }

    private var ntfy: some View {
        Section {
            if let used = bells.address {
                LabeledContent("Topic") { Text(verbatim: used.lastPathComponent) }
                    .copyable(used.lastPathComponent, sensitive: true)
                if let host = used.host(), host != BellWays.ntfy {
                    LabeledContent("Server") { Text(verbatim: host) }
                }
                AsyncButton("New Address") {
                    let topic = BellWays.newAddress().lastPathComponent
                    await bells.use(used.deletingLastPathComponent().appending(path: topic))
                }
                .controllerFocus()
                AsyncButton("Turn Off", role: .destructive) { await bells.use(nil) }
                    .controllerFocus()
            } else {
                TextField("Address", text: $address)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .disabledWhileBusy()
                    .controllerField()
                AsyncButton("Use ntfy") {
                    if let url = BellWays.address(address) { await bells.use(url) }
                }
                .controllerFocus()
                .disabled(BellWays.address(address) == nil)
            }
        } header: {
            Text(verbatim: "ntfy")
        } footer: {
            if bells.address == nil {
                Text(isOwn ? "ntfy is a free app from the App Store. Its notifications say that something is new, not who wrote. The ntfy server sees the time and your Mac’s IP address. Anyone who knows the topic can also see when it rings, unless you reserve it on your own server or with a paid ntfy account." : "ntfy is a free app from the App Store. Its notifications say that something is new, not who wrote. The ntfy server sees the time and your friend’s IP address. Anyone who knows the topic can also see when it rings, unless you reserve it on your own server or with a paid ntfy account.")
            } else {
                Text("Subscribe to this topic in the ntfy app. After a new address, subscribe again.")
            }
        }
    }
}

struct BellSheet: View {
    let bells: BellWays
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BellView(bells: bells)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .controllerFocus(isInBar: true) { dismiss() }
                    }
                }
        }
    }
}
