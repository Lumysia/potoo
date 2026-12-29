import Foundation

enum OwnerPurpose {
    static var recoveryPhrase: String {
        #if os(macOS)
        String(localized: "show your recovery phrase", comment: "Completes the Mac's “Potoo is trying to …” when it asks for Touch ID or the password.")
        #else
        String(localized: "Show your recovery phrase.", comment: "Shown under the system's Touch ID or passcode prompt.")
        #endif
    }

    static var devices: String {
        #if os(macOS)
        String(localized: "change your devices", comment: "Completes the Mac's “Potoo is trying to …” when it asks for Touch ID or the password.")
        #else
        String(localized: "Change your devices.", comment: "Shown under the system's Touch ID or passcode prompt.")
        #endif
    }

    static var removeData: String {
        String(localized: "remove Potoo’s data from this Mac", comment: "Completes the Mac's “Potoo is trying to …” when it asks for Touch ID or the password.")
    }

    static var signOut: String {
        #if os(macOS)
        String(localized: "remove an online identity from this device", comment: "Completes the Mac's “Potoo is trying to …” when it asks for Touch ID or the password.")
        #else
        String(localized: "Remove an online identity from this device.", comment: "Shown under the system's Touch ID or passcode prompt.")
        #endif
    }
}
