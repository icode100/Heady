import Foundation
import HeadyKit

func updatePolicyChecks() {
    let info = NSDictionary(contentsOfFile: "Resources/Info.plist")! as! [String:Any]
    check(UpdatePolicy.configured(info), "manual checks, signed feed and verified archive required")
    check(info["SUFeedURL"] as? String == UpdatePolicy.feed, "fixed Heady feed")
    for setting in ["SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SUAllowsAutomaticUpdates",
                    "SUEnableSystemProfiling", "SUSendProfileInfo", "SUShowReleaseNotes", "SUVerifyUpdateBeforeExtraction",
                    "SURequireSignedFeed", "SUSignedFeedFailureExpirationInterval", "SUPublicEDKey"] {
        var changed = info
        changed.removeValue(forKey: setting)
        check(!UpdatePolicy.configured(changed), "fail closed without " + setting)
    }
    var altered = info
    altered["SUEnableAutomaticChecks"] = true
    check(!UpdatePolicy.configured(altered), "no scheduled checks")
    let root = "https://github.com/icode100/Heady/releases/download/"
    let valid = root + "v0.0.3/Heady-v0.0.3-macOS-arm64.dmg"
    check(UpdatePolicy.trustedArchive(URL(string: valid)!), "signed disk image URL")
    check(UpdatePolicy.trustedArchive(URL(string: root + "v0.0.2-build.7/Heady-v0.0.2-build.7-macOS-arm64.dmg")!), "Sparkle migration build")
    check(UpdatePolicy.trustedArchive(URL(string: root + "v0.0.3-build.8/Heady-v0.0.3-build.8-macOS-arm64.dmg")!), "rebuild URL")
    for remote in [valid + ".zip",valid + "?q=1", valid.replacingOccurrences(of:"https:",with:"http:"),
                   valid.replacingOccurrences(of:"icode100",with:"other"),
                   valid.replacingOccurrences(of:"Heady-v0.0.3",with:"Heady-v0.0.1")] {
        check(!UpdatePolicy.trustedArchive(URL(string: remote)!), "reject untrusted archive")
    }
    check(UpdatePolicy.hasNotes("Fixed playback.",format:"plain-text"), "plain text notes")
    check(!UpdatePolicy.hasNotes(" ",format:"plain-text"), "empty release notes")
    check(!UpdatePolicy.hasNotes("Hi",format:"html"), "no remote or active content")
    check(!UpdatePolicy.hasNotes(String(repeating:"a",count:16385),format:"plain-text"), "cap release notes")
    check(UpdateBudget(size:0) == nil && UpdateBudget(size:UpdatePolicy.maximum + 1) == nil, "invalid package size")
    var budget = UpdateBudget(size:8)!
    check(budget.accept(3) && !budget.accept(.max) && budget.accept(5), "bounded chunk accounting")
    check(!budget.accept(1) && budget.received == 8, "reject excess bytes")
}
