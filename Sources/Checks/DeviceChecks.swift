import Foundation
import HeadyKit

func deviceChecks() {
    let initial = checks
    let variants: [(String, Profile)] = [
        ("Buds Core", .galaxy(.core)), ("Galaxy Buds Core", .galaxy(.core)), ("SM-R410", .galaxy(.core)),
        ("Buds FE", .galaxy(.fe)), ("Galaxy Buds3 FE", .galaxy(.threeFE)), ("Galaxy Buds4 Pro", .galaxy(.fourPro)),
        ("CMF Headphone Pro", .nothing(.cmfHeadphone)), ("CMF Headphones Pro", .nothing(.cmfHeadphone)),
        ("CMF Buds Pro 2", .nothing(.cmfBuds)), ("Nothing Ear (a)", .nothing(.ear)),
        ("Nothing Headphone (1)", .nothing(.headphone)), ("Nothing Headphone (1) Pro", .nothing(.headphonePro)),
        ("OnePlus Buds 3", .onePlus(.three)), ("OnePlus Buds Pro 3", .onePlus(.pro3)),
        ("OnePlus Buds 4", .onePlus(.four)), ("OnePlus Buds Pro 4", .onePlus(.pro4)),
        ("OnePlus Nord Buds 2", .onePlus(.nord2)), ("Nord Buds 2r", .onePlus(.nord2r)),
        ("Nord Buds 3", .onePlus(.nord3)), ("OnePlus Nord Buds 3 Pro", .onePlus(.nord3Pro)),
        ("Nord Buds 3r", .onePlus(.nord3r)), ("Nord Buds 4", .onePlus(.nord4)),
        ("Nord Buds 4 Pro", .onePlus(.nord4Pro)), ("1+ Nord Buds 2", .onePlus(.nord2)),
        ("Noise ALT Buds", .noise), ("Noise Master Buds Open", .noise)
    ]
    for (model, expected) in variants {
        for name in [model, "Alex's " + model, "Sam’s " + model, "🎧 " + model.uppercased() + " (A9F0)",
                     model.replacingOccurrences(of: " ", with: "-")] {
            check(Profile.resolve(name,service:nil) == expected, "recognize " + name)
        }
    }
    for (_, models) in Profile.modelGroups {
        for model in models {
            guard let expected = Profile.identify(model) else { fatalError("unmapped model " + model) }
            check(Profile.resolve("My earbuds",service:nil,override:model) == expected, "per-device override " + model)
            check(Profile.identify("Alex’s " + model) == expected, "personalized picker name " + model)
            check(Profile.identify("Alex's " + model + " (16)") == expected, "numeric suffix " + model)
            check(Profile.identify(model + " (114A)") == expected, "paired suffix " + model)
        }
    }
    check(Profile.resolve("Alex's Buds 3",service:.samsung) == .galaxy(.three), "ambiguous Samsung")
    check(Profile.resolve("Alex's Buds 3",service:.onePlus) == .onePlus(.unknown), "ambiguous OnePlus probes ID")
    check(Profile.resolve("Alex’s Buds 2r",service:.onePlus) == .onePlus(.nord2r), "service and 2r suffix")
    check(Profile.resolve("Alex's Buds 3r (73)",service:.onePlus) == .onePlus(.nord3r), "service and 3r suffix")
    check(Profile.resolve("realme Buds Air 5",service:.onePlus) == .generic, "avoid an unrelated model with shared ID")
    check(Profile.resolve("OPPO Enco Air",service:.onePlus) == .generic, "shared service is not a OnePlus ID")
    check(Profile.resolve("Buds Pro",service:.samsung) == .galaxy(.pro), "Buds Pro Samsung service")
    check(Profile.resolve("Buds Pro",service:.nothing) == .nothing(.cmfPro), "Buds Pro CMF service")
    check(Profile.resolve("Work",service:.nothing,override:"CMF Headphone Pro") == .nothing(.cmfHeadphone), "custom CMF")
    check(Profile.resolve("Work",service:.nothing,override:"Nothing Ear (a)") == .nothing(.ear), "custom Nothing")
    check(Profile.resolve("Alex's Buds 3",service:nil) == nil, "no guessing between vendors")
    check(Profile.resolve("Office",service:.samsung,override:"Galaxy Buds Core") == .galaxy(.core), "renamed Samsung")
    check(Profile.resolve("Office",service:.onePlus,override:"Galaxy Buds Core") == .onePlus(.unknown), "ignore conflicting override")
    check(Profile.resolve("Buds Core",service:.onePlus) == .onePlus(.unknown), "OnePlus service before misleading name")
    check(Profile.resolve("CMF Headphone Pro",service:.samsung) == .generic, "unknown Samsung model")
    check(Profile.resolve("My earbuds",service:nil,override:"Unknown Model") == nil, "invalid override")
    check(Profile.resolve("Earbuds",service:nil) == nil, "no brand by generic word")
    check(Profile.identify("Galaxy Buds5") == .generic, "no guessing new generations")
    check(Profile.identify("SM-R420") == .galaxy(.threeFE), "Samsung product number")
    check(Profile.identify("Sam’s Nord Buds 3 Pro") != .galaxy(.threePro), "Nord before Buds3 Pro")

    // Reproduce the screenshot: audio already works and only the personalized name is available.
    let profile = Profile.resolve("Alex's Buds Core", service: nil)!
    check(!profile.batteryOnly && profile.services[0].hasPrefix("2e73a4ad"), "start Galaxy link instead of Fast Pair")
    var galaxy = Session(profile), wire = Frames(profile)
    check(galaxy.handshake.map(\.code) == [81,136,97], "request settings on connect")
    check(galaxy.needsGalaxySettings && galaxy.writes(.preset(1)).isEmpty, "no write before response")
    galaxy.receive(Packet(96,[1,85,72,1,0,0,48,0]))
    check(galaxy.needsGalaxySettings && galaxy.canSetGalaxyDefaults, "retry after basic status")
    check(galaxy.writes(.touch(false)).isEmpty, "do not overwrite unknown touch preferences")
    check(galaxy.writes(.mode(.anc)) == [Packet(120,[1])], "core ANC after basic status")
    check(galaxy.writes(.preset(2)) == [Packet(134,[2])], "core EQ after basic status")
    let packet = Packet(97,[2,6,85,72,1,0,0x11,48,0,4,0x9b,0x33,2,0])
    let raw = wire.encode(packet)!.bytes
    for b in raw { for event in wire.receive([b]) { galaxy.receive(event) } }
    check(!galaxy.needsGalaxySettings && galaxy.status.mode == .ambient, "delayed full status")
    check(galaxy.status.touch == true && galaxy.status.preset == 4, "full touch and EQ")
    check(galaxy.writes(.touch(false)) == [Packet(144,[0,1,0,1,1,1,0])], "retain gesture choices")
    check(galaxy.writes(.mode(.adaptive)).isEmpty, "no adaptive mode on Core")
    galaxy.receive(Packet(96,[1,80,71,1,0,0,50]))
    check(!galaxy.needsGalaxySettings && galaxy.status.preset == 4, "battery refresh preserves settings")

    print("Device names, model selection and Galaxy reconnect:", checks-initial, "checks")
}

func onePlusChecks() {
    let initial = checks
    let family = Profile.onePlus(.unknown)
    check(Profile.onePlus(.nord2).services.first?.hasPrefix("00001107") == true, "Nord Buds 2 service priority")
    check(Profile.onePlus(.nord2r).services.first?.hasPrefix("00001107") == true, "Nord Buds 2r service priority")
    check(Profile.onePlus(.four).services.first?.hasPrefix("0000079a") == true, "Buds 4 service priority")
    var stream = Frames(family)
    check(stream.encode(Packet(0x010c, [1,1]))!.bytes == [0xaa,9,0,0,12,1,1,2,0,1,1], "OnePlus read frame")
    let reply: [UInt8] = [0xaa,15,0,0,6,0x81,2,8,0,0,3,1,75,2,0xd0,3,54]
    let push: [UInt8] = [0xaa,12,8,0,4,2,255,5,0,3,1,1,0,1]
    for cut in 0...reply.count {
        var wire = Frames(family)
        let events = wire.receive(Array(reply.prefix(cut))) + wire.receive(Array(reply.dropFirst(cut)) + push)
        check(events.count == 2 && events.first?.code == 0x8106 && events.last?.code == 0x0204, "split \(cut)")
    }
    let wide = Packet(0x8108, Array(repeating:0xaa,count:250), sequence:27)
    let frame = stream.encode(wide)!.bytes
    check(Array(frame.prefix(3)) == [0xaa,0x81,2] && stream.receive(frame) == [wide], "LEB128")
    check(stream.receive([0xaa,1,255,0,0,0xaa,8,0,0,0,0,1,2,0] + reply).count == 1, "corrupt lengths resync")
    let nordLength: [UInt8] = [0xaa,14,0,0,0,0x81,1,5,0,0,0xbf,15,90,0,69,112]
    check(stream.receive(nordLength).first?.data.count == 7, "Nord 2 extended capability reply")
    var wrongCommand = nordLength
    wrongCommand[4] = 6
    check(stream.receive(wrongCommand).isEmpty, "no exception on ordinary messages")
    let first: [UInt8] = [0xaa,8,1,0,0,6,0x81,2,8,0]
    let last: [UInt8] = [0xaa,11,3,0,1,0,3,1,75,2,0xd0,3,54]
    check(stream.receive(last).isEmpty && stream.receive(first+last) == stream.receive(reply), "ordered slices")
    check(stream.receive(first+[0xaa,11,3,0,3]+last.dropFirst(5)).isEmpty, "out-of-order slices")
    let matrix: [(OnePlus, UInt8, UInt8, UInt8, UInt8, [UInt8])] = [
        // model, middle product byte, off mask, ANC mask, ambient mask, EQ slots
        (.three,0x3c,1,2,4,[0,1,2]), (.pro3,0x40,1,2,4,[0,1,2,3]),
        (.four,0x54,1,2,4,[0,1,2]), (.pro4,0x78,1,2,4,[0,1,2,3]),
        (.nord2,0x24,2,1,4,[0,1,2,3]), (.nord3,0x50,2,1,4,[3,4,5]),
        (.nord3Pro,0x44,1,2,4,[3,4,5]), (.nord4,0x70,1,2,4,[0,1,2]),
        (.nord4Pro,0x68,1,2,4,[0,1,2])
    ]
    for (model,code,off,anc,ambient,presets) in matrix {
        var buds = Session(family)
        check(buds.writes(.mode(.anc)).isEmpty, "require OnePlus model")
        buds.receive(Packet(0x8100,[0,0xff,0x77,0x5a,0xea,0x67,0x0e,0x20,7]))
        let reads = buds.receive(Packet(0x8103,[0,0x14,code,6]))
        check(buds.profile == .onePlus(model) && reads.contains(Packet(0x010c,[1,1])), "ID \(model)")
        check(buds.profile.presets.map(\.id).sorted() == presets, "EQ slots \(model)")
        check(buds.writes(.mode(.anc)).isEmpty, "wait for actual ANC reading")
        buds.receive(Packet(0x810c,[0,1,1,off]))
        check(buds.status.mode == .off && buds.writes(.mode(.anc)) == [Packet(0x0404,[1,1,anc])], "ANC command \(model)")
        buds.receive(Packet(0x0204,[3,1,1,anc,0]))
        check(buds.status.mode == .anc && buds.writes(.mode(.ambient)) == [Packet(0x0404,[1,1,ambient])], "ambient \(model)")
        buds.receive(Packet(0x0204,[3,1,1,ambient,0]))
        check(buds.status.mode == .ambient && buds.writes(.mode(.off)) == [Packet(0x0404,[1,1,off])], "off \(model)")
        buds.receive(Packet(0x0204,[3,2,1,anc]))
        check(buds.status.mode == .ambient, "hold-cycle report is not a mode")
        buds.receive(Packet(0x810f,[0,presets[0]]))
        for p in presets { check(buds.writes(.preset(p)) == [Packet(0x0406,[p])], "select EQ \(model) \(p)") }
        check(buds.writes(.preset(254)).isEmpty, "unknown EQ rejected")
        if [.four,.pro4].contains(model) {
            check(buds.writes(.mode(.adaptive)) == [Packet(0x0404,[1,1,0,8])], "adaptive bit 11")
        } else { check(buds.writes(.mode(.adaptive)).isEmpty, "no generic adaptive") }
    }
    var buds = Session(family)
    buds.receive(Packet(0x8103,[0,20,84,6]))
    for event in stream.receive(reply+push) { buds.receive(event) }
    check(buds.status.battery == Battery(left: Charge(75),right: Charge(80,charging:true),box: Charge(54)), "charging flags")
    check(buds.status.mode == .ambient, "transparency child event")
    buds.receive(Packet(0x8106,[0,3,1,0,2,255,3,127]))
    check(buds.status.battery.empty, "unknown levels")
    buds.receive(Packet(0x0204,[1,1,2,80]))
    buds.receive(Packet(0x8106,[0,0]))
    buds.receive(Packet(0x8106,[0,3,1,60]))
    check(buds.status.battery.right == Charge(80), "truncated battery ignored")
    let clock = buds.receive(Packet(0x0500,[0,0,0,0],sequence:23)).first!
    check(clock.code == 0x8500 && clock.data.count == 5 && stream.encode(clock)?.bytes[6] == 23, "time response sequence")
    check(buds.receive(Packet(0x8200,[0,3,1,3,4])) == [Packet(0x0205,[2,1,3])], "subscribe to offered events")
    buds.receive(Packet(0x8108,[0,5, 1,1,1,1, 1,1,4,8, 1,6,2,29, 2,1,3,6, 2,1,5,7]))
    let original = buds.gestures
    let disable = buds.writes(.touch(false))
    check(original.count == 2 && disable == [Packet(0x0401,[1,1,1,1,0]),Packet(0x0401,[1,2,1,3,0])], "tap slots only")
    let sent = stream.encode(disable[0])!.packet
    check(Packet(0x8401,[0],sequence:sent.sequence).acknowledges(sent), "tap write ack")
    check(!Packet(0x8401,[0],sequence:0).acknowledges(sent), "stale tap ack")
    buds.receive(Packet(0x8108,[0,2,1,1,1,0,2,1,3,0]))
    check(buds.status.touch == false && buds.writes(.touch(true)).isEmpty, "require saved assignments")
    check(buds.writes(.touch(true),restoring:original) == [Packet(0x0401,[1,1,1,1,1]),Packet(0x0401,[1,2,1,3,6])], "restore taps")
    for model in [OnePlus.nord2r,.nord3r] {
        var limited = Session(.onePlus(model))
        let reads = limited.receive(Packet(0x8100,[0,8,4]))
        check(reads.contains(Packet(0x010f)) && reads.contains(Packet(0x0108)), "r firmware omits product id")
        limited.receive(Packet(0x810c,[0,1,1,2]))
        check(limited.status.mode == nil && limited.writes(.mode(.anc)).isEmpty, "no ANC on r")
        limited.receive(Packet(0x810f,[0,0]))
        check(limited.needsOnePlusSettings, "continue read after partial EQ")
        limited.receive(Packet(0x8108,[0,1,2,1,1,1]))
        check(!limited.needsOnePlusSettings && limited.status.touch == true, "complete settings without ANC")
        check(limited.writes(.preset(2)) == [Packet(0x0406,[2])], "r preset write")
    }
    var firmware = Session(.onePlus(.three))
    firmware.receive(Packet(0x8103,[0,0x14,0x3c,6]))
    firmware.receive(Packet(0x810f,[0,0]))
    check(firmware.writes(.preset(3)).isEmpty, "no firmware-dependent writes before version")
    firmware.receive(Packet(0x8105,[0,2] + Array("1,2,126,2,2,118".utf8)))
    check(firmware.writes(.preset(3)).isEmpty, "use lower firmware version")
    firmware.receive(Packet(0x8105,[0,2] + Array("1,2,126,2,2,119".utf8)))
    check(firmware.writes(.preset(3)) == [Packet(0x0406,[3])], "Buds 3 Bold after firmware confirmation")
    var unknown = Session(.onePlus(.unknown))
    unknown.receive(Packet(0x8100,[0,0xff,0xff]))
    unknown.receive(Packet(0x810c,[0,1,1,4]))
    check(unknown.status.mode == nil && unknown.writes(.mode(.off)).isEmpty, "unknown model remains read-only")
    unknown.receive(Packet(0x8103,[0,20,80,6]))
    unknown.receive(Packet(0x810c,[0,1,1,4]))
    check(unknown.status.mode == .ambient && unknown.needsOnePlusSettings, "late ID resolves a renamed Nord 3")
    unknown.receive(Packet(0x8100,[0,0,0]))
    check(unknown.status.mode == nil && unknown.writes(.mode(.off)).isEmpty, "honor late capabilities")
    var filtered = Session(.onePlus(.four))
    filtered.receive(Packet(0x8100,[0,0,0]))
    check(filtered.receive(Packet(0x8103,[0,20,84,6])).isEmpty, "respect capability mask")
    filtered.receive(Packet(0x810f,[0,1]))
    check(filtered.writes(.preset(1)).isEmpty, "reject masked write")
    buds.receive(Packet(0x8103,[0,255,255,255]))
    check(buds.profile == family && buds.writes(.mode(.anc)).isEmpty && buds.gestures.isEmpty, "unsupported device clears old state")
    print("OnePlus frames, product codes, modes, gestures and battery:", checks-initial, "checks")
}
