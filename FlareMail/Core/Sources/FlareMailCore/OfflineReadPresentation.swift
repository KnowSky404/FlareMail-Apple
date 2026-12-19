import Foundation

/// In-memory presentation prototype for a fixture-backed read client. This is
/// intentionally not wired into the app and does not provision an executor.
@MainActor
final class OfflineReadPresentation {
    enum State {
        case idle
        case loading
        case ready
        case failed(ReadOnlyClient.Failure)
        case signedOut
    }

    private let client: ReadOnlyClient
    private let beforeApply: (@MainActor () async -> Void)?
    private var request = UUID()
    private var closed = false

    private(set) var state: State = .idle
    private(set) var page: ReadOnlyClient.Page?
    private(set) var selection: Int?
    private(set) var body: String?

    init(client: ReadOnlyClient, beforeApply: (@MainActor () async -> Void)? = nil) {
        self.client = client
        self.beforeApply = beforeApply
    }

    func load(_ folder: ReadOnlyClient.Mailbox, query: String? = nil) async {
        guard !closed, !Task.isCancelled else { return }
        let token = begin()
        page = nil
        selection = nil
        do {
            let result = try await client.mailbox(folder, query: query)
            if let beforeApply { await beforeApply() }
            guard accept(token) else { return }
            page = result
            state = .ready
        } catch {
            await finish(error, token: token)
        }
    }

    func open(row index: Int) async {
        guard !closed, !Task.isCancelled, let page,
              page.messages.indices.contains(index) else { return }
        let token = begin()
        selection = index
        do {
            let row = page.messages[index]
            let text: String
            switch row.source {
            case .inbound: text = try await client.inboundDetail(for: row).body
            case .workspace: text = try await client.sentBody(for: row).body
            }
            if let beforeApply { await beforeApply() }
            guard accept(token) else { return }
            body = text
            state = .ready
        } catch {
            await finish(error, token: token)
        }
    }

    func signOut() async {
        guard !closed else { return }
        closed = true
        request = UUID()
        page = nil
        selection = nil
        body = nil
        state = .signedOut
        await client.invalidate()
    }

    private func begin() -> UUID {
        request = UUID()
        state = .loading
        body = nil
        return request
    }

    private func accept(_ token: UUID) -> Bool {
        guard !closed, request == token else { return false }
        guard !Task.isCancelled else {
            settleCancellation()
            return false
        }
        return true
    }

    private func settleCancellation() {
        selection = nil
        state = page == nil ? .idle : .ready
    }

    private func finish(_ error: ReadOnlyClient.Failure, token: UUID) async {
        // A session failure is global, even if selection has changed. Never
        // retain a body already shown by another request in the retired session.
        if error == .authorizationRequired {
            await signOut()
        } else if !closed && request == token {
            if error == .cancelled || Task.isCancelled {
                settleCancellation()
            } else {
                state = .failed(error)
            }
        }
    }
}
