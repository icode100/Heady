import Foundation
import HeadyKit
import SoundDSP

var checks = 0
func check(_ value: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
    checks += 1
    guard value() else { fatalError("Check failed at line \(line): \(name)") }
}
deviceChecks()
onePlusChecks()
let names: [(String, Profile)] = [
    ("CMF Headphone Pro", .nothing(.cmfHeadphone)), ("CMF Headphones Pro", .nothing(.cmfHeadphone)),
    ("Galaxy Buds Core (F1A2)", .galaxy(.core)), ("Galaxy Buds3", .galaxy(.three)),
    ("Galaxy Buds4", .galaxy(.four)), ("Galaxy Buds3 Pro", .galaxy(.threePro)),
    ("Galaxy Buds FE", .galaxy(.fe)), ("Galaxy Buds+ (16)", .galaxy(.plus)),
    ("CMF Buds Pro 2", .nothing(.cmfBuds)), ("CMF Buds Pro", .nothing(.cmfPro)),
    ("Nothing Ear (a)", .nothing(.ear)), ("Nothing Headphone (1)", .nothing(.headphone)),
    ("Nothing Headphone (1) Pro", .nothing(.headphonePro)),
    ("Noise ALT Buds", .noise), ("ALT Buds (S)", .noise), ("Noise Buds 1", .noise),
    ("Noise Master Buds Open", .noise), ("Master Buds", .noise)
]
for (name,profile) in names { check(Profile.identify(name) == profile, name) }
check(Profile.identify("Generic Buds Max") == nil, "no accidental Samsung match")
check(!Profile.galaxy(.three).modes.contains(.ambient), "Buds3 is ANC only")
check(!Profile.nothing(.earOpen).modes.contains(.anc), "open ear")
check(!Profile.nothing(.cmfHeadphone).presets.contains { $0.id == 0 }, "no hidden CMF Dirac choice")

let core = Profile.galaxy(.core)
var sam = Session(core), wire = Frames(core)
check(wire.encode(Packet(120,[1]))?.bytes == [0xfd,4,0,120,1,0xd1,0x91,0xdd], "Samsung command CRC")
check(sam.writes(.touch(false)).isEmpty, "do not write before state")
let extended = Packet(97,[2,6,88,84,1,0,0x11,63,0,3,0x8f,0x33,2,0])
let payload = wire.encode(extended)!.bytes
var bad = payload
bad[9] ^= 1
check(wire.receive([1,2] + bad + payload.prefix(5)).isEmpty, "broken frame rejected")
check(wire.receive(Array(payload.dropFirst(5)) + payload) == [extended,extended], "split and coalesced frames")
check(sam.receive(extended) == [Packet(81,[97,0])], "status ACK")
check(sam.status.battery == Battery(left: Charge(88),right: Charge(84),box: Charge(63)), "bud batteries")
check(sam.status.mode == .ambient && sam.status.touch == true && sam.status.preset == 3, "core settings")
check(sam.writes(.mode(.anc)) == [Packet(120,[1])], "core ANC")
check(sam.writes(.mode(.ambient)) == [Packet(120,[2])], "core ambient")
check(sam.writes(.preset(5)) == [Packet(134,[5])], "core EQ")
check(sam.writes(.touch(false)) == [Packet(144,[0,1,1,1,1,0,0])], "retain call preferences")
sam.receive(Packet(66,[144,0]))
check(sam.status.touch == false, "touch off confirmed")
check(sam.writes(.touch(true)) == [Packet(144,[1,1,1,1,1,0,0])], "restore preferences")
sam.receive(Packet(96,[1,70,72,1,0,0,101,16]))
check(sam.status.battery.left == Charge(70,charging:true) && sam.status.battery.box == nil, "unavailable case")
sam.receive(Packet(119,[1]))
check(sam.status.mode == .anc, "hardware mode push")
var four = Session(.galaxy(.four))
four.receive(extended)
check(four.status.touch == nil, "need quick launch state")
var data = extended.data + [UInt8](repeating:0,count:38)
data[51] = 9
four.receive(Packet(97,data))
check(four.writes(.touch(false)) == [Packet(144,[1,0,0,0,0,0,0,0,9,1])], "retain Buds4 quick launch")

let cmf = Profile.nothing(.cmfHeadphone)
var head = Session(cmf), link = Frames(cmf)
check(link.encode(Packet(0xc007))!.bytes == [85,96,1,7,192,0,0,1,172,223], "CMF battery CRC")
let ambient = link.encode(Packet(0xf00f,[1,7,0]))!
check(ambient.bytes == [85,96,1,15,240,3,0,2,1,7,0,250,51], "CMF transparency CRC")
check(Packet(0x700f,[],sequence:2).acknowledges(ambient.packet), "corresponding ACK")
check(!Packet(0x700f,[],sequence:3).acknowledges(ambient.packet), "stale ACK")
check(link.encode(Packet(0xf01d,[3,0]))!.bytes == [85,96,1,29,240,2,0,3,3,0,90,89], "CMF pop")
let level = link.encode(Packet(0x4007,[1,6,210]))!
var corrupt = level.bytes
corrupt[8] += 1
var replies = [Packet]()
for byte in corrupt + level.bytes + level.bytes { replies += link.receive([byte]) }
check(replies == [level.packet,level.packet], "CMF stream framing")
head.receive(replies[0])
check(head.status.battery.device == Charge(82, charging:true), "headset high bit")
head.receive(Packet(0x401e,[1,7,0,2,3,0]))
check(head.status.mode == .ambient && head.writes(.mode(.anc)) == [Packet(0xf00f,[1,3,0])], "restore ANC strength")
head.receive(Packet(0x6003,[1,5,0]))
check(head.status.mode == .off, "push event")
head.receive(Packet(0x4050,[3,0]))
check(head.writes(.preset(4)) == [Packet(0xf01d,[4,0])], "CMF listening command")
head.receive(Packet(0x4018,[4,6,10,7,1,6,10,1,11,6,5,1,35,6,1,7,22]))
let saved = head.gestures
check(saved.count == 2 && head.status.touch == true, "shortcut slots only")
check(head.writes(.touch(false)) == [Packet(0xf003,[1,6,10,1,1])], "disable only assigned button")
head.receive(Packet(0x4018,[2,6,10,7,1,6,10,1,1]))
check(head.writes(.touch(true),restoring:saved) == [Packet(0xf003,[1,6,10,1,11])], "restore specific button")
var ear = Session(.nothing(.ear))
ear.receive(Packet(0x6001,[3,2,80,3,70,4,127]))
check(ear.status.battery.minimum == 70 && ear.status.battery.box == nil, "missing case")
ear.receive(Packet(0x401f,[0]))
check(ear.writes(.preset(3)) == [Packet(0xf010,[3,0])], "Nothing preset family")
var pro = Session(.nothing(.headphonePro))
pro.receive(Packet(0x401f,[0]))
pro.receive(Packet(0x601c,[1]))
check(pro.writes(.preset(7)).isEmpty, "hardware Flat EQ switch")
var noise = Session(.noise), stream = Frames(.noise)
check(noise.handshake.isEmpty && stream.encode(Packet(97)) == nil, "no Noise writes")
let events = stream.receive([3,1,0,3,170,187,204,3,3,0,3,87,65,127])
check(events.count == 1, "Fast Pair events")
noise.receive(events[0])
check(noise.status.battery == Battery(left: Charge(87),right: Charge(65)), "Fast Pair example")
let json = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Test":{"device_address":"11:22:33:44:55:66","device_batteryLevelMain":"83 %"}}]}]}"#.utf8)
check(SystemBattery.read(json,address:"11-22-33-44-55-66",name:"Test").device == Charge(83), "macOS charge")
check(SystemBattery.read(json,address:"11-22-33-44-55-77",name:"Test").empty,"do not mix devices")

// Optional compatibility check against a separate GalaxyBudsClient fixture checkout.
if let dir = ProcessInfo.processInfo.environment["GALAXY_FIXTURES"] {
    for file in try FileManager.default.contentsOfDirectory(atPath: dir) where file.hasSuffix(".bin") {
        let label = String(file.split(separator:"_")[0]).replacingOccurrences(of:"Plus",with:"+")
        guard let profile = Profile.identify("Galaxy " + label) else { fatalError(file) }
        var decoder = Frames(profile), session = Session(profile)
        let bytes = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(file))
        let packets = decoder.receive(Array(bytes))
        check(packets.count == 1, "fixture CRC " + file)
        session.receive(packets[0])
        check(session.status.battery.left?.percent == Int(bytes[6]) &&
              session.status.battery.right?.percent == Int(bytes[7]), "fixture battery " + file)
        print("Decoded",file)
    }
}

// Simulate stereo audio samples in memory. No device access or sound output.
let filter = HeadyCreate(48000)!
var samples = (0..<480).flatMap { i -> [Float] in [Float(0.25*sin(Double(i)*Double.pi/24)),0] }
var result = [Float](repeating:0,count:samples.count)
func render() {
    samples.withUnsafeMutableBytes { a in
        result.withUnsafeMutableBytes { b in
            var input = AudioBufferList(mNumberBuffers:1, mBuffers: AudioBuffer(mNumberChannels:2,mDataByteSize:UInt32(a.count),mData:a.baseAddress))
            var output = AudioBufferList(mNumberBuffers:1, mBuffers: AudioBuffer(mNumberChannels:2,mDataByteSize:UInt32(b.count),mData:b.baseAddress))
            _ = HeadyRender(0,nil,&input,nil,&output,nil,UnsafeMutableRawPointer(filter))
        }
    }
}
render()
check(samples == result, "flat filter passthrough")
HeadyGains(filter,[0,0,-6,0,0])
for _ in 0..<30 { render() }
check(abs(result.max()! - 0.125) < 0.002, "1 kHz gain response")
check(stride(from:1,to:result.count,by:2).allSatisfy { result[$0] == 0 }, "stereo separation")
check(!HeadyInvalidFormat(filter), "DSP accepted format")
HeadyDestroy(filter)

check(ReleaseVersion("v0") == ReleaseVersion("0.0.0"), "v0 matches bundle version")
check(ReleaseVersion("v0.0.1")?.label == "v0.0.1", "keep all three parts of the release version")
check(ReleaseVersion("v0")! < ReleaseVersion("v0.0.1")!, "offer v0.0.1 to v0 users")
check(ReleaseVersion("v0.0.1")! < ReleaseVersion("0.1.0")!, "patch and minor versions stay distinct")
check(ReleaseVersion("0.1.0") == ReleaseVersion("v0.1.0"), "both tag formats")
check(ReleaseVersion("v0.10")! > ReleaseVersion("0.9.9")!, "numeric ordering")
check(ReleaseVersion("v0")! < ReleaseVersion("0.1.0")!, "update available after v0")
for invalid in ["v", "-1", "+1", "1.2.3.4", "1..2", "1.01", "v2-rc", "v1/other", "1\n", "v999999999999"] {
    check(ReleaseVersion(invalid) == nil, "reject malformed version")
}
func fixture(tag: String = "0.1.0", author: String = "icode100", draft: Bool = false,
             prerelease: Bool = false, immutable: Bool = true, assetCount: Int = 4,
             bytes: Int = 1000, body: String = "Changelog") -> HeadyRelease? {
    let name = "Heady-\(tag)-macOS-arm64.dmg"
    let files = [name, name + ".sig", "SHA256SUMS", "SHA256SUMS.sig"].prefix(assetCount)
    let payload: [String: Any] = [
        "tag_name": tag, "author": ["login": author], "body": body,
        "prerelease": prerelease, "draft": draft, "immutable": immutable,
        "assets": files.map { ["name": $0, "state": "uploaded", "size": $0 == name ? bytes : 100] }
    ]
    return try? HeadyRelease(data: JSONSerialization.data(withJSONObject: payload))
}
check(fixture()?.notes == "Changelog", "show release notes")
check(fixture(tag: "v0.0.1")?.assetURLs.last?.absoluteString ==
      "https://github.com/icode100/Heady/releases/download/v0.0.1/Heady-v0.0.1-macOS-arm64.dmg", "v0.0.1 updater URL")
check(fixture(body: "")?.notes.isEmpty == false, "missing notes fallback")
check(fixture(draft: true) == nil && fixture(prerelease: true) == nil, "exclude drafts and previews")
check(fixture(author: "someone") == nil, "owner releases only")
check(fixture(tag: "v1/other") == nil, "reject untrusted path")
check(fixture(immutable: false)?.assetURLs.isEmpty == true, "no mutable installer")
check(fixture(assetCount: 3)?.assetURLs.isEmpty == true, "require both signatures")
check(fixture(bytes: 70_000_000)?.assetURLs.isEmpty == true, "oversized image")
check(fixture(tag: "v0")?.assetURLs.last?.absoluteString ==
      "https://github.com/icode100/Heady/releases/download/v0/Heady-v0-macOS-arm64.dmg", "v0 URL")
check(fixture()?.page.absoluteString == "https://github.com/icode100/Heady/releases/tag/0.1.0", "bare tag URL")

try updateChecks()
controlLimitChecks()
try await transferChecks()
let signers = URL(fileURLWithPath: "Resources/allowed_signers")
let packagedApp = URL(fileURLWithPath: "dist/Heady.app")
if let path = ProcessInfo.processInfo.environment["HEADY_TEST_UPDATE"],
   let tag = ProcessInfo.processInfo.environment["HEADY_TEST_TAG"] {
    try await packageChecks(url: URL(fileURLWithPath: path), tag: tag, app: packagedApp, signers: signers)
}
if let path = ProcessInfo.processInfo.environment["HEADY_TEST_ASSET"] {
    let url = URL(fileURLWithPath: path)
    let image = try Data(contentsOf: url)
    let signature = try Data(contentsOf: url.appendingPathExtension("sig"))
    let sums = url.deletingLastPathComponent().appendingPathComponent("SHA256SUMS")
    let manifest = try Data(contentsOf: sums)
    let signed = try Data(contentsOf: sums.appendingPathExtension("sig"))
    func valid(_ data: Data, _ name: String, _ sig: Data, _ sumsSig: Data) -> Bool {
        do {
            try ReleaseVerifier.verify(data, name: name, signature: sig, manifest: manifest,
                                       manifestSignature: sumsSig, signers: signers)
            return true
        } catch { return false }
    }
    check(valid(image, url.lastPathComponent, signature, signed), "signed release")
    check(!valid(image + Data([0]), url.lastPathComponent, signature, signed), "changed bytes")
    check(!valid(image, "different.dmg", signature, signed), "wrong filename")
    check(!valid(image, url.lastPathComponent, signed, signed), "wrong image signature")
    check(!valid(image, url.lastPathComponent, signature, signature), "wrong manifest signature")
}
if let path = ProcessInfo.processInfo.environment["HEADY_LIVE_ASSET"] {
    let latest = try await UpdateClient().check()
    let local = URL(fileURLWithPath: path)
    check(latest.filename == local.lastPathComponent, "live latest release")
    let received = try await UpdateClient().installer(for: latest, signers: signers)
    let expected = try Data(contentsOf: local)
    check(received == expected, "verified public download matches local release")
    if let update = latest.update {
        let verified = try await UpdateClient().download(update, signers: signers)
        try await installChecks(verified, expected: packagedApp)
    } else { fatalError("Missing live update package") }
}
print("Passed \(checks) checks")
