#if DEBUG && FLAREMAIL_DRAFT_SIMULATION && FLAREMAIL_SELF_HOSTED && FLAREMAIL_INTERNAL_FEATURE && !FLAREMAIL_INTERNAL_OUTBOUND && (targetEnvironment(simulator) || os(macOS))
import Foundation
import Observation

/// The scope digest prevents a valid marker copied from another origin
/// being treated as local. No session, address, subject, payload or file.
struct SimulationReservation: LedgerProof {
    static let namespace = SimulationProof.namespace
    static let fixture = SimulationProof.fixture
    let scope: String
    let proof: SimulationProof
    var valid: Bool { scope.wholeMatch(of: #/[0-9a-f]{64}/#) != nil && proof.valid }
    static func decodeStored(_ data: Data) throws -> Self {
        let raw = try checkedWireObject(data,limit:4096)
        guard Set(raw.keys) == ["scope","proof"], let map = raw["proof"] as? [String:Any],
              let scope = raw["scope"] as? String else { throw PREPasswordSession.Failure.invalidResponse }
        let proof = try SimulationProof.decodeStored(JSONSerialization.data(withJSONObject:map))
        return Self(scope:scope,proof:proof)
    }
}

@Observable @MainActor final class SimulationGate {
    var epoch = UUID()
    private static var gates = [String:SimulationGate]()
    static func shared(_ key: String) -> SimulationGate {
        if let gate = gates[key] { return gate }
        let gate = SimulationGate()
        gates[key] = gate
        return gate
    }
}

/// Only a terminal, verified receipt moves a claim out of the exclusive
/// slot. A permanently consumed draft retains its own non-replayable pin.
@MainActor struct SimulationStore {
    let origin: URL
    let owner: String
    let root: URL?
    var key: String { CreateProof.sum(Data((origin.absoluteString + "\n" + owner).utf8)) }
    var gate: SimulationGate { .shared(key) }
    private func ledger(_ draft: String? = nil) throws -> OperationLedger<SimulationReservation> {
        try OperationLedger(origin:origin,owner:owner + (draft.map { "\nconsumed\n" + $0 } ?? ""),root:root)
    }
    private func operation(_ id: String) throws -> OperationLedger<SimulationReservation> {
        try OperationLedger(origin:origin,owner:owner + "\noperation\n" + id,root:root)
    }
    func pending() throws -> SimulationProof? {
        guard let stored = try ledger().load() else { return nil }
        guard stored.scope == key, stored.proof.owner == owner else { throw PREPasswordSession.Failure.denied }
        return stored.proof
    }
    func requireFree(_ draft: String?) throws {
        guard try pending() == nil else { throw PREPasswordSession.Failure.denied }
        if let draft, try ledger(draft).load() != nil { throw PREPasswordSession.Failure.denied }
    }
    func reserve(_ proof: SimulationProof) throws {
        guard proof.owner == owner, proof.valid, try operation(proof.operation).load() == nil
        else { throw PREPasswordSession.Failure.denied }
        try requireFree(proof.draftID)
        defer { gate.epoch = UUID() }
        try ledger().reserve(.init(scope:key,proof:proof))
    }
    func reconcile(_ proof: SimulationProof, reply: PREPasswordSession.Reply) throws -> SimulationOutcome {
        guard reply.status == 200, try pending() == proof else { throw PREPasswordSession.Failure.denied }
        let outcome = try proof.receipt(reply.body)
        guard outcome != .unknown else { return .unknown }
        let item = SimulationReservation(scope:key,proof:proof)
        // Keep the exclusive slot until both indices are durable. An
        // interrupted move is repairable only by reading the original claim.
        for history in try [ledger(proof.draftID),operation(proof.operation)] {
            if try history.load() == nil { try history.reserve(item) }
            guard try history.load() == item else { throw PREPasswordSession.Failure.denied }
        }
        try ledger().finish(item)
        gate.epoch = UUID()
        return outcome
    }
}

public struct DraftSimulation {
    public enum Phase { case idle, loading, input, review, claiming, unknown, finished, blocked }
    public let id = UUID()
    public internal(set) var phase = Phase.idle
    public internal(set) var outcome: SimulationOutcome?
    var source: Composition.Source?
    var command: SimulationCommand?
    var frozen: SimulationReview?
    private(set) var reservation: SimulationProof?

    mutating func bind(_ proof: SimulationProof) throws {
        guard reservation == nil || reservation == proof else { throw PREPasswordSession.Failure.denied }
        reservation = proof
    }

    @MainActor func ownsPending(_ store: SimulationStore) -> Bool {
        guard let reservation else { return false }
        return (try? store.pending()) == reservation
    }

    var epoch: UUID?
    var deadline: ContinuousClock.Instant?
}
#endif
