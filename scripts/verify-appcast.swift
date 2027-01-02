import CryptoKit
import Foundation

// Independent release check using only the public key embedded in the app.
func fail(_ message: String) -> Never { fputs("Sparkle check failed. " + message + "\n", stderr); exit(1) }
let args = CommandLine.arguments
guard args.count == 6 else { fail("Expected Info.plist, appcast, DMG, notes and download prefix.") }
let info = NSDictionary(contentsOfFile: args[1])!
guard let key = info["SUPublicEDKey"] as? String, let bytes = Data(base64Encoded: key),
      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else {
    fail("Invalid public key.")
}
let xml = try Data(contentsOf: URL(fileURLWithPath: args[2]))
guard xml.count <= 1024 * 1024,
      let marker = xml.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards),
      let lines = String(data: xml[marker.lowerBound...], encoding: .utf8)?.split(separator: "\n"),
      lines.count == 4, lines[3] == "-->", lines[1].hasPrefix("edSignature: "),
      let signature = Data(base64Encoded: String(lines[1].dropFirst("edSignature: ".count))),
      lines[2] == "length: " + String(marker.lowerBound),
      publicKey.isValidSignature(signature, for: xml.prefix(marker.lowerBound))
else { fail("Invalid feed signature or length.") }
let document = try XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever)
func node(_ query: String) throws -> XMLNode {
    let matches = try document.nodes(forXPath: query)
    guard matches.count == 1 else { fail("Expected one " + query) }
    return matches[0]
}
let channel = "/rss/channel"
let item = channel + "/item"
let enclosure = try node(item + "/enclosure") as! XMLElement
let notes = try String(contentsOfFile: args[4], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
let description = try node(item + "/description") as! XMLElement
let image = URL(fileURLWithPath: args[3])
let dmg = try Data(contentsOf: image, options: .mappedIfSafe)
guard try node(channel + "/sparkle:bundleIdentifier").stringValue == info["CFBundleIdentifier"] as? String,
      try node(item + "/sparkle:version").stringValue == info["CFBundleVersion"] as? String,
      try node(item + "/sparkle:shortVersionString").stringValue == info["CFBundleShortVersionString"] as? String,
      try document.nodes(forXPath: item).count == 1,
      try document.nodes(forXPath: item + "/sparkle:releaseNotesLink").isEmpty,
      description.attribute(forName: "sparkle:format")?.stringValue == "plain-text",
      !notes.isEmpty, notes.utf8.count <= 16384,
      description.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) == notes,
      enclosure.attribute(forName: "url")?.stringValue == args[5] + image.lastPathComponent,
      enclosure.attribute(forName: "length")?.stringValue == String(dmg.count),
      (1...64*1024*1024).contains(dmg.count),
      let text = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
      let dmgSignature = Data(base64Encoded: text),
      publicKey.isValidSignature(dmgSignature, for: dmg)
else { fail("The build, notes, URL or signed image does not match.") }
print("Verified feed signature, app identity, build, embedded notes and signed disk image.")
