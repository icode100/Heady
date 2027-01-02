import Foundation
import HeadyKit

func controlLimitChecks() {
    var queue = ControlQueue()
    let user = Packet(1, [42])
    let replies = (0..<64).map { Packet(2, [UInt8($0)]) }
    check(queue.enqueue([user]), "queue a user change")
    check(queue.enqueue(Array(replies.prefix(63)), priority: true), "fill with urgent replies")
    check(!queue.enqueue([user], priority: true) && queue.count == 64, "cap urgent work")
    check(!queue.enqueue([user]) && queue.bytes == 64, "cap ordinary work")
    for i in 0..<3 { check(queue.next() == replies[i], "ordered priority replies") }
    check(queue.next() == user, "user command gets a turn")
    while queue.next() != nil {}
    check(queue.bytes == 0 && queue.count == 0, "packet budget recovers")
    let full = [Packet](repeating: Packet(3, [UInt8](repeating: 0, count: 4096)), count: 8)
    check(!queue.enqueue([user] + full) && queue.count == 0, "no partial packet batch")
    check(queue.enqueue(full) && !queue.enqueue([user]), "packet byte budget")
    queue = ControlQueue()
    check(queue.next() == nil && queue.bytes == 0, "link reset clears queue")

    var fragments = FragmentQueue()
    check(!fragments.enqueue([0], size: 0), "reject unavailable transport")
    check(fragments.enqueue([1,2,3], size: 2), "fragment packet")
    check(!fragments.enqueue([UInt8](repeating: 0, count: 127), size: 1), "cap pending fragments")
    check(fragments.bytes == 3 && fragments.next() == Data([1,2]) && fragments.next() == Data([3]),
          "failed batch leaves original fragments intact")
    check(fragments.enqueue([UInt8](repeating: 0, count: 16384), size: 128), "full stalled transport")
    check(!fragments.enqueue([1], size: 1), "prevent further writes during stall")
    check(fragments.next()?.count == 128 && !fragments.enqueue([UInt8](repeating: 0, count: 129), size: 256),
          "byte budget checked independently")
    check(fragments.enqueue([1], size: 1), "resume after peripheral accepts writes")
    fragments = FragmentQueue()
    check(fragments.next() == nil && fragments.bytes == 0, "transport reset clears fragments")

    let first = UUID(), other = UUID()
    let saved = ["selected":first.uuidString]
    func match(_ candidates: [UUID], connected: [String] = ["selected"],
               links: [String:String] = [:]) -> PeripheralMatch {
        .resolve(address: "selected", connected: connected, candidates: candidates, bindings: links)
    }
    let request = LinkConfirmation(address: "selected", peripheral: first)
    check(match([first]) == .confirm(request), "unique name alone never authorizes writes")
    check(match([other]) != .confirm(request), "changing peers invalidates a pending confirmation")
    check(match([first], links: saved) == .trusted(first), "confirmed peer reconnects")
    check(match([other], links: saved) == .conflict, "no automatic rebinding by name")
    check(match([first], links: ["another":first.uuidString]) == .conflict, "no shared binding")
    check(match([first,other], links: saved) == .unavailable, "ambiguous services")
    check(match([first], connected: ["selected","another"]) == .unavailable, "ambiguous classic devices")
    check(match([first], connected: ["another"]) == .unavailable, "selected device offline")
    check(match([]) == .unavailable, "no service available")
}
