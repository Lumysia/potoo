import CryptoKit
import Foundation

struct Refused: Error {
    let why: String
}

func check(_ data: Data, _ signature: String, _ key: Curve25519.Signing.PublicKey, _ what: String) throws {
    guard let signature = Data(base64Encoded: signature), key.isValidSignature(signature, for: data) else {
        throw Refused(why: "\(what) isn't signed with the key the app has")
    }
}

let arguments = CommandLine.arguments.dropFirst().map { URL(filePath: $0) }
let (app, dmg, feed) = (arguments[0], arguments[1], arguments[2])
let plist = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
guard let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
      let address = info["SUFeedURL"] as? String, address.hasSuffix("/releases/latest/download/appcast.xml"),
      let encoded = info["SUPublicEDKey"] as? String, let raw = Data(base64Encoded: encoded) else {
    throw Refused(why: "the app names no feed or no key")
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
let signed = try Data(contentsOf: feed)
guard let block = signed.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards),
      let trailer = String(data: signed[block.lowerBound...], encoding: .utf8),
      let ofFeed = trailer.firstMatch(of: /edSignature: (\S+)/)?.1,
      let ofArchive = String(decoding: signed, as: UTF8.self).firstMatch(of: /<enclosure [^>]*sparkle:edSignature="([^"]+)"/)?.1 else {
    throw Refused(why: "the feed has no signatures")
}
try check(signed[..<block.lowerBound], String(ofFeed), key, "the feed")
try check(Data(contentsOf: dmg, options: .mappedIfSafe), String(ofArchive), key, "the disk image")
