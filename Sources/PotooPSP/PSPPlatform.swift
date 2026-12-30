import Foundation
import PotooInterface

extension GamePlatform {
    public static let psp = GamePlatform(id: "psp", name: "PSP") { PSPCode.isDisc($0) || PSPCode.isHomebrew($0) }
}

extension PackageFormat {
    public static let pspDisc = PackageFormat("psp-disc", endings: ["iso", "cso", "chd"])
    public static let pspPackage = PackageFormat("psp-package", endings: ["pbp"])
    /// An update or an add-on, which come in the same kind of file, or both in the game's zipped
    /// folder from a memory stick.
    public static let pspUpdate = PackageFormat("psp-update", endings: ["pkg", "zip"])
}

/// What a PSP game is called after `PSP-`: its disc id, or for homebrew a digest of its title.
///
/// Homebrew carries whatever disc id its tools put in, the same one for most of it, so its own says
/// nothing. Its title stays the same from one version to the next.
public enum PSPCode {
    private static let homebrew = "HB", digits = 12

    public static func isDisc(_ code: String) -> Bool {
        code.count == 9 && code.prefix(4).allSatisfy { $0.isASCII && $0.isLetter } && code.dropFirst(4).allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The id of the disc a title names; nil for homebrew.
    public static func disc(of title: TitleID) -> String? {
        guard GamePlatform.psp.has(title) else { return nil }
        let code = String(title.rawValue.dropFirst(GamePlatform.psp.id.rawValue.count + 1))
        return isDisc(code) ? code : nil
    }

    public static func isHomebrew(_ code: String) -> Bool {
        code.count == homebrew.count + digits && code.hasPrefix(homebrew) && code.dropFirst(homebrew.count).allSatisfy(\.isHexDigit)
    }

    /// Nil for a title without any letter in it.
    public static func homebrew(titled title: String) -> String? {
        let words = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty, let hex = Digest.sha256(of: Data(words.utf8)).rawValue.split(separator: ":").last else { return nil }
        return homebrew + hex.prefix(digits).uppercased()
    }
}
