#if DEBUG && FLAREMAIL_DRAFT_SIMULATION && FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE && !FLAREMAIL_INTERNAL_OUTBOUND && (targetEnvironment(simulator) || os(macOS))
import Foundation
import Testing
@testable import FlareMailCore

@Test func simulationLocalRoutesOnly() throws {
    for s in ["https://localhost:9000","https://127.0.0.2:9000","https://127.0.0.1",
              "http://127.0.0.1:9000","https://127.0.0.1:443","https://127.0.0.1:9000/",
              "https://127.0.0.1:9000?user=a","https://user@127.0.0.1:9000","https://synthetic.example:9000"] {
        #expect(!SimulationTrust.permits(try #require(URL(string:s))))
    }
    let local = "https://127.0.0.1:9000"
    func allows(_ path: String, _ method: String) throws -> Bool {
        var request = URLRequest(url:try #require(URL(string:local+path)))
        request.httpMethod = method
        return SimulationTrust.allows(request)
    }
    #expect(try allows("/api/workspace/composition/v1/send/preflight","POST"))
    #expect(try allows("/api/workspace/composition/v1/send","POST"))
    #expect(try allows("/api/workspace/composition/v1/send?entityKind=draft&folder=drafts&id=d1","GET"))
    for path in ["/api/send","/api/workspace/mailbox/mutate","/api/workspace/drafts",
                 "/api/workspace/composition/v1/send?retry=1","/api/workspace/composition/v1/send/retry"] {
        #expect(try !allows(path,"POST"))
    }
    let url = try #require(URL(string:local))
    #expect(throws:(any Error).self) { try PREPasswordSession.isolated(origin:url,allowedOrigin:url) }
    #expect(throws:(any Error).self) { try PREPasswordSession.simulation(origin:url,leaf:Data([1])) }
}

@Test @MainActor func simulationExclusiveIntentSurvivesRestart() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let url = try #require(URL(string:"https://127.0.0.1:9999"))
    let a = SimulationStore(origin:url,owner:"owner",root:folder)
    let b = SimulationStore(origin:url,owner:"owner",root:folder)
    let other = SimulationStore(origin:url,owner:"another",root:folder)
    let proof = SimulationProof(operation:"confirmed-v1.12345678-1234-4abc-8def-123456789abc",
        hash:String(repeating:"a",count:64),draftID:"d1",previewHash:String(repeating:"b",count:64),
        owner:"owner",addressID:"addr",domainID:"zone")
    var original = DraftSimulation()
    var unrelated = DraftSimulation()
    let epoch = b.gate.epoch
    try a.reserve(proof)
    try original.bind(proof)
    #expect(original.ownsPending(b))
    #expect(!unrelated.ownsPending(b))
    #expect(epoch != b.gate.epoch)
    #expect(throws:(any Error).self) { try b.reserve(proof) }
    #expect(try other.pending() == nil)
    #expect(throws:(any Error).self) { try other.reserve(proof) }
    let fresh = SimulationStore(origin:url,owner:"owner",root:folder)
    let wire = #"{"ok":true,"requestId":"test","data":{"operation":{"version":1,"action":"send","simulation":true,"entityKind":"draft","folder":"drafts","ownerUserId":"owner","operationId":"\#(proof.operation)","id":"d1","requestSha256":"\#(proof.hash)","previewSha256":"\#(proof.previewHash)","outcome":"accepted","claimedAt":"2026-09-05T10:10:10.001Z","completedAt":"2026-09-05T10:10:10.002Z","messageId":"d1","retryAllowed":false}}}"#
    for status in [400,401,403,404,409,410,429,503] {
        #expect(throws:(any Error).self) {
            try fresh.reconcile(proof,reply:.init(status:status,body:Data(wire.utf8)))
        }
        #expect(try fresh.pending() == proof)
    }
    for bad in ["{}",wire.replacingOccurrences(of:"owner\"",with:"foreign\""),
                wire.replacingOccurrences(of:proof.hash,with:proof.previewHash)] {
        #expect(throws:(any Error).self) {
            try fresh.reconcile(proof,reply:.init(status:200,body:Data(bad.utf8)))
        }
    }
    let unresolved = wire.replacingOccurrences(of:"accepted",with:"unknown")
        .replacingOccurrences(of:#""2026-09-05T10:10:10.002Z""#,with:"null")
    #expect(try fresh.reconcile(proof,reply:.init(status:200,body:Data(unresolved.utf8))) == .unknown)
    #expect(try fresh.pending() == proof)
    #expect(try fresh.reconcile(proof,reply:.init(status:200,body:Data(wire.utf8))) == .accepted)
    #expect(try a.pending() == nil)
    #expect(throws:(any Error).self) { try a.reserve(proof) }
    #expect(throws:(any Error).self) { try b.reconcile(proof,reply:.init(status:200,body:Data(wire.utf8))) }
    try b.requireFree("unrelated")
    let next = SimulationProof(operation:"confirmed-v1.22345678-1234-4abc-8def-123456789abc",
        hash:String(repeating:"c",count:64),draftID:"d2",previewHash:String(repeating:"d",count:64),
        owner:"owner",addressID:"addr",domainID:"zone")
    let collision = SimulationProof(operation:proof.operation,hash:next.hash,draftID:next.draftID,
                                    previewHash:next.previewHash,owner:"owner",addressID:"addr",domainID:"zone")
    #expect(throws:(any Error).self) { try b.reserve(collision) }
    try b.reserve(next)
    try unrelated.bind(next)
    #expect(unrelated.ownsPending(a))
    #expect(!original.ownsPending(a))
    #expect(throws:(any Error).self) { try original.bind(next) }
    #expect(try a.pending() == next)
}
#endif
