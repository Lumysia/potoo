#if os(macOS)
import PotooAppModel
import PotooInterface
import SwiftUI

struct RemoveDataSection: View {
    let players: PlayersModel
    @State private var isAsking = false

    var body: some View {
        Section {
            Button("Remove Potoo Data from This Mac…", role: .destructive) { isAsking = true }
                .controllerFocus { isAsking = true }
                .disabled(players.isBusy)
        } footer: {
            Text("Do this before you move Potoo to the Trash. macOS deletes only the app itself and leaves the rest.")
        }
        .presentsSheet(isPresented: $isAsking) { RemoveDataSheet(players: players) }
    }
}

private struct RemoveDataSheet: View {
    let players: PlayersModel
    @State private var removal: DataRemoval?
    @State private var failure: Reason?

    var body: some View {
        RemovalSheet(title: "Remove Potoo Data", action: "Remove and Quit", remove: remove) {
            Section {
                if let removal, removal.device.games == nil {
                    Label("The games on “\(removal.device.gamesVolume)” stay, because the drive isn’t connected.", systemImage: "externaldrive.badge.exclamationmark")
                } else {
                    SizeRow(title: "Games on This Mac", bytes: removal?.device.games)
                }
                SizeRow(title: "Players, Saves and Settings", bytes: removal?.device.others)
                if let host = removal?.host {
                    SizeRow(title: "Build Host and Its Builds", bytes: host.total)
                    if host.builds == nil { AbsentBuilds() }
                }
            } footer: {
                Text("Your game files, your screenshots in the Pictures folder, saves you exported or sync with a folder, and anything in iCloud stay.")
            }
            Section {
                Label("Export your saves first if you want to keep them.", systemImage: "square.and.arrow.up")
                if removal?.hasIdentity == true {
                    Label("Save your recovery phrase first if this Mac is your only device or manages your other devices. Without it, your online identity and your friends can’t be brought back.", systemImage: "key")
                }
            }
        }
        .task { removal = await players.dataRemoval() }
        .failureAlert($failure)
    }

    private func remove() async {
        failure = await players.removeData(for: OwnerPurpose.removeData)
    }
}
#endif
