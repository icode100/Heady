import Foundation
import CryptoKit

// This test-only key belongs to a throwaway fixture, never the release account.
let key = Curve25519.Signing.PrivateKey()
let path = CommandLine.arguments[1]
guard FileManager.default.createFile(atPath: path, contents: key.rawRepresentation.base64EncodedData(),
                                    attributes: [.posixPermissions: 0o600]) else { exit(1) }
print(key.publicKey.rawRepresentation.base64EncodedString())
