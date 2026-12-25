import CryptoKit
import Foundation

// Release gate for the Sparkle update chain. It checks that the built app's embedded
// EdDSA public key matches the private signing key used for the appcast, and that the
// appcast entry points at the exact versioned GitHub asset and carries a valid Ed25519
// signature over that zip archive.
//
// Usage: swift scripts/verify_update.swift <app> <key-file> <appcast> <zip> <version> <build>

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("verify_update FAIL: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 7 else {
    fail("usage: verify_update.swift <app> <key-file> <appcast> <zip> <version> <build>")
}

let appURL = URL(fileURLWithPath: CommandLine.arguments[1])
let keyURL = URL(fileURLWithPath: CommandLine.arguments[2])
let appcastURL = URL(fileURLWithPath: CommandLine.arguments[3])
let zipURL = URL(fileURLWithPath: CommandLine.arguments[4])
let expectedVersion = CommandLine.arguments[5]
let expectedBuild = CommandLine.arguments[6]

guard let plistData = try? Data(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")),
      let plist = (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any] else {
    fail("cannot read app Info.plist at \(appURL.path)")
}

guard let bundleID = plist["CFBundleIdentifier"] as? String, !bundleID.isEmpty else {
    fail("CFBundleIdentifier missing from app Info.plist")
}
guard let appVersion = plist["CFBundleShortVersionString"] as? String else {
    fail("CFBundleShortVersionString missing from app Info.plist")
}
guard let appBuild = plist["CFBundleVersion"] as? String else {
    fail("CFBundleVersion missing from app Info.plist")
}
guard appVersion == expectedVersion else {
    fail("app CFBundleShortVersionString \(appVersion) != expected \(expectedVersion)")
}
guard appBuild == expectedBuild else {
    fail("app CFBundleVersion \(appBuild) != expected \(expectedBuild)")
}

guard let publicKeyString = plist["SUPublicEDKey"] as? String,
      let publicKeyData = Data(base64Encoded: publicKeyString),
      publicKeyData.count == 32 else {
    fail("SUPublicEDKey missing or not a base64 Ed25519 public key")
}

guard let keyText = try? String(contentsOf: keyURL, encoding: .utf8) else {
    fail("cannot read signing key file")
}
guard let seed = Data(base64Encoded: keyText.trimmingCharacters(in: .whitespacesAndNewlines)),
      seed.count == 32 else {
    fail("signing key file is not a base64-encoded 32-byte Ed25519 seed")
}
guard let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
    fail("cannot load Ed25519 seed")
}
guard privateKey.publicKey.rawRepresentation == publicKeyData else {
    fail("signing key does not match SUPublicEDKey embedded in the app")
}

let publicKey: Curve25519.Signing.PublicKey
do {
    publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
} catch {
    fail("cannot load embedded Ed25519 public key: \(error)")
}

guard let zipData = try? Data(contentsOf: zipURL) else {
    fail("cannot read archive at \(zipURL.path)")
}
guard let appcastText = try? String(contentsOf: appcastURL, encoding: .utf8) else {
    fail("cannot read appcast at \(appcastURL.path)")
}
guard appcastText.contains("sparkle-signatures:"), appcastText.contains("edSignature:") else {
    fail("appcast is not signed (SURequireSignedFeed is enabled in the app)")
}

final class AppcastParser: NSObject, XMLParserDelegate {
    var itemCount = 0
    var channelBundleID: String?
    var bundleIdentifier: String?
    var version: String?
    var shortVersionString: String?
    var enclosure: [String: String]?

    private var currentText = ""
    private var inChannel = false
    private var channelDepth = 0

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.components(separatedBy: ":").last ?? elementName
        currentText = ""
        if name == "channel" {
            inChannel = true
            channelDepth += 1
        } else if name == "item" {
            itemCount += 1
        } else if name == "enclosure", enclosure == nil {
            enclosure = attributeDict
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.components(separatedBy: ":").last ?? elementName
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        currentText = ""
        guard inChannel else { return }
        switch name {
        case "channel":
            channelDepth -= 1
            if channelDepth == 0 { inChannel = false }
        case "bundleIdentifier":
            if bundleIdentifier == nil { bundleIdentifier = text }
        case "version":
            if version == nil { version = text }
        case "shortVersionString":
            if shortVersionString == nil { shortVersionString = text }
        default:
            break
        }
    }
}

let parser = XMLParser(data: Data(appcastText.utf8))
let delegate = AppcastParser()
parser.delegate = delegate
guard parser.parse() else {
    fail("appcast is not valid XML: \(parser.parserError?.localizedDescription ?? "unknown error")")
}

guard delegate.itemCount == 1 else {
    fail("appcast must contain exactly 1 update item (found \(delegate.itemCount))")
}
guard delegate.bundleIdentifier == bundleID else {
    fail("appcast sparkle:bundleIdentifier \(delegate.bundleIdentifier ?? "missing") != app \(bundleID)")
}
guard delegate.version == expectedBuild else {
    fail("appcast sparkle:version \(delegate.version ?? "missing") != \(expectedBuild)")
}
guard delegate.shortVersionString == expectedVersion else {
    fail("appcast sparkle:shortVersionString \(delegate.shortVersionString ?? "missing") != \(expectedVersion)")
}
guard let enclosure = delegate.enclosure else {
    fail("appcast item has no enclosure")
}

let expectedURL = "https://github.com/shaoyahu/launch-dock/releases/download/v\(expectedVersion)/\(zipURL.lastPathComponent)"
guard enclosure["url"] == expectedURL else {
    fail("appcast enclosure URL \(enclosure["url"] ?? "missing") != \(expectedURL)")
}
guard enclosure["length"] == String(zipData.count) else {
    fail("appcast enclosure length \(enclosure["length"] ?? "missing") != zip size \(zipData.count)")
}
guard let signatureString = enclosure["sparkle:edSignature"] ?? enclosure["edSignature"],
      let signature = Data(base64Encoded: signatureString) else {
    fail("appcast enclosure is missing sparkle:edSignature")
}
guard signature.count == 64, publicKey.isValidSignature(signature, for: zipData) else {
    fail("zip signature does not verify with the app's SUPublicEDKey")
}

print("verify_update ok: \(bundleID) \(expectedVersion) (\(expectedBuild)), key matches, archive signature verified")
