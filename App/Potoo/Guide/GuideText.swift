import PotooAppModel
import SwiftUI

extension GuidePage {
    var intro: FormIntro {
        switch self {
        case .welcome: FormIntro(symbol: "gamecontroller.fill", title: "Welcome to Potoo", text: "Set up a few things, then add your first game.")
        case .start: FormIntro(symbol: "sparkles", title: "Set Up Potoo", text: "Start as new, or bring the online identity you already use.")
        case .bringIdentity: FormIntro(symbol: "iphone.and.arrow.forward", title: "Bring Your Identity", text: nil)
        case .you: FormIntro(symbol: "person.crop.circle", title: "Who’s Playing?", text: "Your friends see this name and picture.")
        case .identity: FormIntro(symbol: "globe", title: "Online Identity", text: "Getting games and playing with friends both need one.")
        case .recoveryPhrase: FormIntro(symbol: "key", title: "Your Recovery Phrase", text: nil)
        case .buildHost: FormIntro(symbol: "hammer", title: "Where Games Are Built", text: Self.buildHostText)
        case .storage: FormIntro(symbol: "internaldrive", title: "Where Games Are Kept", text: "A game can take tens of gigabytes. Choose a drive with enough space.")
        case .macNeeds: FormIntro(symbol: "wrench.and.screwdriver", title: "Tools for Building", text: "You install Xcode. Potoo gets everything else by itself.")
        case .consoleFiles: FormIntro(symbol: "externaldrive", title: "Files from Your Console", text: "Switch games open only with your own console’s keys.")
        case .gameFolders: FormIntro(symbol: "folder", title: "Your Game Files", text: "Choose the folders that hold your games.")
        case .gameSigning: FormIntro(symbol: "signature", title: "Game Signing", text: "Potoo signs your games with the certificate it was installed with.")
        case .saves: FormIntro(symbol: "arrow.triangle.2.circlepath", title: "Your Saves", text: "Choose how they get to your other devices.")
        case .firstGame: FormIntro(symbol: "square.and.arrow.down", title: "Your First Game", text: "Choose one. The build host builds it, then it downloads here by itself.")
        case .sharing: FormIntro(symbol: "trophy", title: "Scores", text: "Choose what friends see.")
        case .permissions: FormIntro(symbol: "hand.raised", title: "Permissions", text: "Choose what Potoo may use. You can change it at any time.")
        case .accent: FormIntro(symbol: "paintpalette", title: "Pick a Color", text: "Buttons and selections use it.")
        case .controller: FormIntro(symbol: "gamecontroller", title: "Controller", text: "Potoo and its games also work with a controller.")
        case .ready: FormIntro(symbol: "checkmark.circle", title: "Potoo Is Ready", text: "You can change all of this later in Settings and Me.")
        }
    }

    /// The step as the last page lists it.
    var name: LocalizedStringKey {
        switch self {
        case .buildHost: "Build Host"
        case .firstGame: "First Game"
        default: intro.title
        }
    }

    private static var buildHostText: LocalizedStringKey {
        #if os(macOS)
        "A Mac prepares your games. This one can do it, for your other devices too."
        #else
        "A Mac prepares your games and sends them here."
        #endif
    }
}
