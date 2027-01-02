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

/// No live network. The oversized responses deliberately stay open, so success
/// depends on cancelling at the headers or during the body, before EOF.
private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let test = url.lastPathComponent
        if test == "redirect" || test == "blocked" {
            let host = test == "redirect" ? "release-assets.githubusercontent.com" : "example.invalid"
            let next = URLRequest(url: URL(string: "https://" + host + "/exact")!)
            let redirect = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location":next.url!.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: redirect)
            return
        }
        var headers = ["Content-Type":"application/octet-stream","X-Content-Type-Options":"nosniff"]
        headers["Content-Length"] = ["declared":"9", "short-header":"3", "exact":"8"][test]
        let response = HTTPURLResponse(url: url, statusCode: test == "rate" ? 429 : 200,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if ["declared","rate","stall"].contains(test) { return }
        client?.urlProtocol(self, didLoad: Data([1,2,3,4]))
        client?.urlProtocol(self, didLoad: Data([5,6,7,8]))
        if test == "unknown" || test == "short-header" {
            client?.urlProtocol(self, didLoad: Data([9]))
            return
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

func transferChecks() async throws {
    @Sendable func fetch(_ name: String) async throws -> Data {
        try await UpdateClient().fetch(HeadyRelease.latest.appendingPathComponent(name),
                                       maximum: 8, protocolClasses: [FixtureProtocol.self])
    }
    for fixture in ["exact", "no-header", "redirect"] {
        let received = try await fetch(fixture)
        check(received == Data(1...8), "accept exact limit with or without a length")
    }
    for fixture in ["declared", "unknown", "short-header"] {
        do { _ = try await fetch(fixture); fatalError("accepted oversized response") }
        catch UpdateError.limit { check(true, "cancel oversized " + fixture) }
    }
    do { _ = try await fetch("rate"); fatalError("accepted rate limit") }
    catch UpdateError.rateLimit { check(true, "rate limit error preserved") }
    do { _ = try await fetch("blocked"); fatalError("allowed untrusted redirect") }
    catch UpdateError.unavailable { check(true, "reject untrusted redirect") }
    for url in ["http://github.com/file", "https://example.invalid/file", "https://github.com:9999/file"] {
        do {
            _ = try await UpdateClient().fetch(URL(string: url)!, maximum: 8, protocolClasses: [FixtureProtocol.self])
            fatalError("untrusted endpoint accepted")
        } catch UpdateError.unavailable { check(true, "reject unexpected update destination") }
    }
    for delay in [0, 30] {
        let task = Task { try await fetch("stall") }
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        task.cancel()
        do { _ = try await task.value; fatalError("ignored cancellation") }
        catch is CancellationError { check(true, "cancelled task") }
        catch let e as URLError where e.code == .cancelled { check(true, "cancelled transfer") }
    }
}
