#if os(macOS) && FLAREMAIL_INTERNAL_FEATURE && FLAREMAIL_SELF_HOSTED && FLAREMAIL_REAL_V2
import Darwin
import Foundation
import Testing
@testable import FlareMailCore

// Optional host-native client ↔ actual local Workerd contract, with fixed
// synthetic credentials, no real URLSession, TLS, external origin, or provider.
// The backend owns fresh test-only bindings and validates its final counters.
private let contractOrigin = try! SelfHostedOrigin("https://native-contract.invalid:9443")
private let contractOwner = "synthetic-owner"
private let contractSubject = "Native contract draft"
private let contractInitial = "Synthetic native contract body."
private let contractEdited = "Synthetic native contract body.\nEdited explicitly."
private let contractTo = [Composition.Person(name:"Reader",email:"recipient@external.test")]
private let contractBcc = [Composition.Person(name:"Blind",email:"blind@external.test")]
private let contractFile = Data("Synthetic attachment through native.\n".utf8)
private let contractOptIn = ProcessInfo.processInfo.environment["FM_NATIVE_CONTRACT_STDIO"] == "1"

private enum ContractFailure: Error { case configuration, boundary, protocolFrame, timeout, process, unexpectedStatus(Int) }

/// Owns only the optional test subprocess and its two pipes. No ambient
/// environment variables, user auth state, or credentials reach the child.
/// The bridge receives exact native HTTP method/URL/headers/body bytes over
/// NDJSON. Network is enforced by the test runner's process sandbox, not by
/// trusting a configurable host; the only logical origin is the fixed one.
private actor NativeContractBridge {
    private static let prefix = Data("FM_CONTRACT_V1 ".utf8)
    private static let sizeLimit = 384 * 1024
    private let process: Process
    private let input, output: FileHandle
    private let overallEnd: UInt64
    private var buffered = Data()
    private var sequence = 0
    private var confirmAttempts = 0
    private var lostACK = false
    private var closed = false
    private var lastStage = "startup"

    init(backendRoot: String, scratch: URL) throws {
        guard contractOptIn, backendRoot.hasPrefix("/") else { throw ContractFailure.configuration }
        let root = URL(fileURLWithPath:backendRoot,isDirectory:true).standardizedFileURL.resolvingSymlinksInPath()
        let script = root.appending(path:"scripts/e2e/native-contract-stdio.mjs")
        let resource = try script.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        guard resource.isRegularFile == true, resource.isSymbolicLink != true,
              script.resolvingSymlinksInPath().path == script.path else { throw ContractFailure.configuration }
        let toChild = Pipe(), fromChild = Pipe(), child = Process()
        child.executableURL = URL(fileURLWithPath:"/usr/bin/env")
        child.arguments = ["node","scripts/e2e/native-contract-stdio.mjs"]
        child.currentDirectoryURL = root
        child.environment = ["PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin","HOME":scratch.path,"TMPDIR":scratch.path,
                             "CI":"1","NODE_ENV":"test","NO_COLOR":"1","FLAREMAIL_ACTUAL_CONTRACT":"1"]
        child.standardInput = toChild; child.standardOutput = fromChild; child.standardError = FileHandle.nullDevice
        input = toChild.fileHandleForWriting; output = fromChild.fileHandleForReading
        for handle in [input,output] {
            let fd = handle.fileDescriptor, flags = fcntl(fd,F_GETFL)
            guard flags >= 0, fcntl(fd,F_SETFL,flags | O_NONBLOCK) >= 0 else { throw ContractFailure.process }
        }
        guard fcntl(input.fileDescriptor,F_SETNOSIGPIPE,1) >= 0 else { throw ContractFailure.process }
        process = child
        overallEnd = DispatchTime.now().uptimeNanoseconds + 180_000_000_000
        try child.run()
        try? toChild.fileHandleForReading.close()
        try? fromChild.fileHandleForWriting.close()
    }

    private func deadline(seconds: UInt64 = 20) -> UInt64 {
        min(overallEnd,DispatchTime.now().uptimeNanoseconds + seconds*1_000_000_000)
    }
    private func waitFD(_ fd: Int32, events: Int16, until end: UInt64) throws {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < end else { throw ContractFailure.timeout }
            var descriptor = pollfd(fd:fd,events:events,revents:0)
            let ms = Int32(min((end-now+999_999)/1_000_000,UInt64(Int32.max)))
            let result = poll(&descriptor,1,ms)
            if result == 0 { throw ContractFailure.timeout }
            if result < 0 && errno == EINTR { continue }
            guard result > 0, descriptor.revents & events != 0 else { throw ContractFailure.process }
            return
        }
    }
    private func writeLine(_ fields: [String:Any], until end: UInt64) throws {
        var data = try JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys,.withoutEscapingSlashes])
        data.append(10)
        guard data.count <= Self.sizeLimit else { throw ContractFailure.boundary }
        let fd = input.fileDescriptor
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { throw ContractFailure.protocolFrame }
            var offset = 0
            while offset < raw.count {
                try waitFD(fd,events:Int16(POLLOUT),until:end)
                let written = Darwin.write(fd,base.advanced(by:offset),min(4096,raw.count-offset))
                if written < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard written > 0 else { throw ContractFailure.process }
                offset += written
            }
        }
    }
    private func readFrame(_ seq: Int, until end: UInt64) throws -> [String:Any] {
        let fd = output.fileDescriptor
        var line: Data
        while true {
            if let newline = buffered.firstIndex(of:10) {
                line = Data(buffered.prefix(upTo:newline))
                buffered.removeSubrange(...newline)
                break
            }
            guard buffered.count < Self.sizeLimit else { throw ContractFailure.boundary }
            try waitFD(fd,events:Int16(POLLIN),until:end)
            var chunk = [UInt8](repeating:0,count:4096)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress,$0.count) }
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count > 0 else { throw ContractFailure.process }
            buffered.append(contentsOf:chunk.prefix(count))
        }
        guard line.count <= Self.sizeLimit, line.starts(with:Self.prefix) else { throw ContractFailure.protocolFrame }
        let row = try strictWireObject(Data(line.dropFirst(Self.prefix.count)),limit:Self.sizeLimit)
        guard RealSendWire.integer(row["version"]) == 1, RealSendWire.integer(row["seq"]) == seq else { throw ContractFailure.protocolFrame }
        return row
    }
    func start() throws {
        let ready = try readFrame(0,until:deadline(seconds:45))
        guard Set(ready.keys) == ["version","seq","ready","ownerUserId"], RealSendWire.flag(ready["ready"],true),
              RealSendWire.equal(ready["ownerUserId"],contractOwner) else { throw ContractFailure.protocolFrame }
    }
    private func invoke(_ fields: [String:Any]) throws -> [String:Any] {
        guard !closed, sequence < 48 else { throw ContractFailure.boundary }
        sequence += 1
        let end = deadline()
        var row = fields; row["version"] = 1; row["seq"] = sequence
        try writeLine(row,until:end)
        return try readFrame(sequence,until:end)
    }
    func pruneCreateReceipt() throws {
        lastStage = "fixture-prune"
        let row = try invoke(["pruneCreateReceipt":true])
        guard Set(row.keys) == ["version","seq","pruned"], RealSendWire.flag(row["pruned"],true) else { throw ContractFailure.protocolFrame }
    }

    func exchange(_ request: URLRequest) throws -> PREPasswordSession.Reply {
        guard let url = request.url, contractOrigin.contains(url),
              let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              let method = request.httpMethod, request.httpBodyStream == nil else { throw ContractFailure.boundary }
        let path = parts.percentEncodedPath
        let v1 = "/api/workspace/composition/v1", v2 = "/api/workspace/composition/v2"
        let exact: [String:Set<String>] = ["/api/workspace/session":["GET","POST","DELETE"], "/api/workspace/mail-identities":["GET"],
            v1+"/create/senders":["GET"], v1+"/create":["POST"], v1+"/selection":["POST"], v1:["PATCH"],
            v1+"/attachments":["POST"], v1+"/attachments/export":["POST"], v2+"/draft-lineage":["POST"],
            v2+"/create/operation":["GET"], v2+"/send/preflight":["GET","POST"], v2+"/send":["GET","POST"]]
        guard exact[path]?.contains(method) == true,
              (path == v2+"/send" && method == "GET") || parts.percentEncodedQuery == nil else { throw ContractFailure.boundary }
        let grouped = Dictionary(grouping:request.allHTTPHeaderFields ?? [:],by:{$0.key.lowercased()})
        guard grouped.values.allSatisfy({ $0.count == 1 }) else { throw ContractFailure.boundary }
        let headers = grouped.mapValues { $0[0].value }
        let allowed: Set<String> = ["accept","accept-encoding","cache-control","content-type","origin","x-composition-operation-id","x-composition-request-sha256"]
        guard Set(headers.keys).isSubset(of:allowed), headers["origin"].map({ $0 == contractOrigin.url.absoluteString }) ?? true,
              request.httpBody.map({ $0.count <= 64 * 1024 }) ?? true else { throw ContractFailure.boundary }
        let limit: Int?
        if DraftLineageSessionTransport.handlesPath(path) {
            _ = try DraftLineageSessionTransport.inspect(request,origin:contractOrigin)
            limit = DraftLineageSessionTransport.limit
        } else if RealSendTransport.handlesPath(path) {
            let scope = try RealSendTransport.inspect(request,origin:contractOrigin)
            limit = scope.kind.limit
            if scope.kind == .confirmation {
                confirmAttempts += 1
                guard confirmAttempts == 1 else { throw ContractFailure.boundary }
            }
        } else { limit = nil }
        lastStage = method + " " + path // allowlisted path only, no query or payload
        let row = try invoke(["method":method,"url":url.absoluteString,"headers":headers,
                              "bodyBase64":request.httpBody.map { $0.base64EncodedString() } as Any? ?? NSNull()])
        guard Set(row.keys) == ["version","seq","status","headers","bodyBase64"],
              let status = RealSendWire.integer(row["status"]), (100...599).contains(status),
              let rawHeaders = row["headers"] as? [String:String], rawHeaders.count <= 64,
              rawHeaders.allSatisfy({ $0.key == $0.key.lowercased() && $0.value.utf8.count <= 4096 }),
              rawHeaders["set-cookie"] == nil, rawHeaders["authorization"] == nil,
              let b64 = row["bodyBase64"] as? String, let body = Data(base64Encoded:b64),
              body.base64EncodedString() == b64, body.count <= 128 * 1024 else { throw ContractFailure.protocolFrame }
        if let limit, status == 200 {
            guard let http = HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:rawHeaders),
                  body.count <= limit else { throw ContractFailure.boundary }
            try RealSendTransport.validateSuccess(http,request:request,limit:limit)
        }
        if path == v2+"/send", method == "POST" {
            guard status == 200, !lostACK else { throw ContractFailure.unexpectedStatus(status) }
            lostACK = true
            // Actual Worker reply arrived, but the native caller never gets
            // its body. Recovery must use only the write-ahead exact GET pin.
            throw URLError(.networkConnectionLost)
        }
        return .init(status:status,body:body,fileHeaders:rawHeaders)
    }

    func finish() throws {
        guard lostACK, confirmAttempts == 1 else { throw ContractFailure.boundary }
        lastStage = "finish"
        let row = try invoke(["finish":true])
        guard Set(row.keys) == ["version","seq","finished","providerCalls","confirmPosts","lookupGets","egress","accepted","lineage"],
              RealSendWire.flag(row["finished"],true), RealSendWire.integer(row["providerCalls"]) == 1,
              RealSendWire.integer(row["confirmPosts"]) == 1, RealSendWire.integer(row["lookupGets"]) == 1,
              RealSendWire.integer(row["egress"]) == 0, RealSendWire.flag(row["accepted"],true), RealSendWire.flag(row["lineage"],true)
        else { throw ContractFailure.protocolFrame }
        closeInput()
        let end = deadline(seconds:5)
        while process.isRunning, DispatchTime.now().uptimeNanoseconds < end { Thread.sleep(forTimeInterval:0.02) }
        guard !process.isRunning, process.terminationStatus == 0, buffered.isEmpty else { throw ContractFailure.process }
        try? output.close()
        print("Native Workerd contract: frames=\(sequence), providerCalls=1, confirmPosts=1, lookupGets=1, egress=0, accepted=true, lineage=true")
    }
    func progress() -> String { "frame \(sequence): \(lastStage)" }
    private func closeInput() { if !closed { closed = true; try? input.close() } }
    func stop() {
        closeInput()
        // EOF first gives the bridge a chance to dispose its own Workerd.
        let end = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
        while process.isRunning, DispatchTime.now().uptimeNanoseconds < end { Thread.sleep(forTimeInterval:0.02) }
        if process.isRunning {
            process.terminate()
            let further = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
            while process.isRunning, DispatchTime.now().uptimeNanoseconds < further { Thread.sleep(forTimeInterval:0.02) }
            if process.isRunning { _ = Darwin.kill(process.processIdentifier,SIGKILL) }
        }
        try? output.close()
    }
}

private func contractOperation() -> String { "\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString.lowercased())" }
private func contractOK(_ reply: PREPasswordSession.Reply) throws -> Data {
    guard reply.status == 200 else { throw ContractFailure.unexpectedStatus(reply.status) }
    return reply.body
}
private func signedContract(_ bridge: NativeContractBridge) async throws -> PREPasswordSession {
    let session = try PREPasswordSession(origin:contractOrigin.url) { try await bridge.exchange($0) }
    try await session.signIn(username:"syntheticowner",password:"synthetic-native-contract-only")
    return session
}
private func selectedContract(_ session: PREPasswordSession, directory: VerifiedCollection.Directory,
                              target: Organization.Target, option: IdentityCounts.Option, updatedAt: String) async throws -> Composition.Selection {
    let source = Composition.Source(target:target,owner:contractOwner,option:option,subject:contractSubject,date:updatedAt,
                                    archive:nil,messageID:nil,token:UUID(),page:UUID())
    let wire = try await session.compose(.selection(source.request()))
    return try Composition.Selection.parse(contractOK(wire),source:source,directory:directory,strictReply:true)
}

@Test(.enabled(if: contractOptIn, "Requires an explicit isolated backend stdio checkout and local-only OS network sandbox"))
@MainActor func nativeWorkerdRealV2LostConfirmationContract() async throws {
    guard let root = ProcessInfo.processInfo.environment["FM_NATIVE_CONTRACT_BACKEND_ROOT"] else { throw ContractFailure.configuration }
    let scratch = URL(fileURLWithPath:"/tmp",isDirectory:true).appending(path:"native-workerd-\(UUID().uuidString)",directoryHint:.isDirectory)
    try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer { try? FileManager.default.removeItem(at:scratch) }
    let bridge = try NativeContractBridge(backendRoot:root,scratch:scratch)
    do {
        try await bridge.start()
        let session = try await signedContract(bridge), epoch = try await session.realSendSessionEpoch()
        let directory = try await session.collectionDirectory()
        try #require(directory.owner == contractOwner)
        let option = try #require(directory.options.first(where: { $0.kind == .address && $0.key == "synthetic-address" }))
        try #require(option.domainID == "synthetic-domain" && option.name == "owner@native.test")
        var creation = DraftCreation(); creation.owner = directory.owner
        creation.senders = try DraftCreation.choices(contractOK(await session.compose(.createSenders)),directory:directory)
        var fields = DraftCreation.Fields(); fields.senderID = option.key; fields.subject = contractSubject; fields.body = contractInitial
        fields.to = contractTo; fields.bcc = contractBcc
        let create = try creation.freeze(fields), createLedger = try OperationLedger<CreateProof>(origin:contractOrigin.url,owner:contractOwner,root:scratch)
        try createLedger.reserve(create.proof)
        let created = try create.proof.committed(contractOK(await session.compose(.create(create))),owner:contractOwner)
        try await bridge.pruneCreateReceipt() // fixture-only removal of the transient V1 receipt, not a production action
        let createQuery = try DraftCreationRecoveryQuery(origin:contractOrigin,owner:contractOwner,generation:epoch,proof:create.proof)
        let durable = try await session.readDraftCreationRecovery(createQuery,currentProof:try #require(createLedger.load()),owner:contractOwner)
        try #require(durable.kind == .manual && durable.activeDraftID(origin:contractOrigin,owner:contractOwner,generation:epoch,proof:create.proof) == created.id)
        let target = Organization.Target(entityKind:"draft",id:created.id,folder:"drafts",addressId:option.key,domainId:option.domainID)
        let initial = try await selectedContract(session,directory:directory,target:target,option:option,updatedAt:created.date)
        let snapshot = DraftCreation.InitialSnapshot(subject:contractSubject,body:contractInitial,to:contractTo,cc:[],hasBcc:true)
        try #require(snapshot.matches(initial,sender:create.sender) && initial.bodyRevision == created.body && initial.attachmentRevision == 0)
        try createLedger.finish(create.proof)

        var edit = Composition.Edit(initial); edit.body = contractEdited
        let save = try Composition.Review(initial,edit:edit,operation:contractOperation())
        let saveLedger = try OperationLedger<CompositionProof>(origin:contractOrigin.url,owner:contractOwner,root:scratch)
        try saveLedger.reserve(save.proof)
        let saved = try #require(save.proof.committedReceipt(contractOK(await session.compose(.save(save))),owner:contractOwner))
        let edited = try await selectedContract(session,directory:directory,target:target,option:option,updatedAt:saved.updatedAt)
        try #require(edited.body == contractEdited && edited.hasBcc == true && edited.to == contractTo && edited.bodyRevision == saved.bodyRevision)
        try saveLedger.finish(save.proof)

        let fileReview = try DraftAttachments.Review(edited,change:.add("contract.txt","text/plain",contractFile),
            key:RealSendWire.scope(contractOrigin,contractOwner),operation:contractOperation())
        let fileLedger = try OperationLedger<FileProof>(origin:contractOrigin.url,owner:contractOwner,root:scratch)
        let readback = try DraftAttachmentReadback(fileReview,draft:edited)
        try fileLedger.reserve(fileReview.proof)
        let fileReceipt = try fileReview.proof.confirm(contractOK(await session.compose(.fileChange(fileReview))),owner:contractOwner)
        let complete = try await selectedContract(session,directory:directory,target:target,option:option,updatedAt:fileReceipt.updatedAt)
        try #require(readback.accepts(previous:edited,current:complete,receipt:fileReceipt))
        try fileLedger.finish(fileReview.proof)
        let export = try DraftFileExport(DraftFileSnapshot(complete),fileID:fileReceipt.attachmentId)
        let exported = try await session.draftTransfer(.export(export),expectedOrigin:contractOrigin)
        let verified = try export.verify(exported)
        #expect(verified.bytes == contractFile && verified.sha256 == CreateProof.sum(contractFile))

        let lineageQuery = try DraftLineageQuery(origin:contractOrigin,owner:contractOwner,generation:epoch,selection:complete)
        let lineage = try await session.readDraftLineage(lineageQuery,currentSelection:complete,owner:contractOwner)
        try #require(lineage.kind == .manual && lineage.allowsRealReview(origin:contractOrigin,owner:contractOwner,generation:epoch,selection:complete))
        let capability = try await session.realSendCapability(.init(origin:contractOrigin,owner:contractOwner,generation:epoch),owner:contractOwner)
        let store = try RealSendStore(origin:contractOrigin,owner:contractOwner,root:scratch)
        let command = try store.prepare(selection:complete,generation:epoch,capability:capability,bcc:contractBcc)
        let review = try await session.realSendPreflight(command,owner:contractOwner)
        guard review.subject == contractSubject, review.text == contractEdited + "\n\nSynthetic signature",
              review.to == contractTo, review.cc.isEmpty, review.bcc == contractBcc, review.attachments.count == 1,
              review.inReplyTo == nil, review.references == nil else { throw ContractFailure.boundary }
        let handoff = try store.reserve(review,currentSelection:complete,generation:epoch,bcc:contractBcc)
        do {
            _ = try await session.realSendConfirm(handoff,currentSelection:complete,generation:epoch,bcc:contractBcc,owner:contractOwner,isCurrent:{true})
            throw ContractFailure.boundary
        } catch let error as URLError {
            try #require(error.code == .networkConnectionLost)
        }
        try #require(store.pending() == review.proof)
        await #expect(throws:(any Error).self) { try await session.realSendConfirm(handoff,currentSelection:complete,generation:epoch,bcc:contractBcc,owner:contractOwner,isCurrent:{true}) }
        try await session.signOut()
        let fresh = try await signedContract(bridge), freshEpoch = try await fresh.realSendSessionEpoch()
        try #require(freshEpoch != epoch)
        let recoveredStore = try RealSendStore(origin:contractOrigin,owner:contractOwner,root:scratch)
        let pending = try #require(try recoveredStore.pending())
        try #require(pending == review.proof)
        let receipt = try await fresh.realSendLookup(pending,owner:contractOwner,generation:freshEpoch)
        let observed = try recoveredStore.observe(pending,reply:receipt)
        guard case .receipt(let accepted) = observed else { throw ContractFailure.boundary }
        try #require(accepted.outcome == .accepted && accepted.draftConsumed && accepted.handoffObserved && !accepted.retryAllowed)
        let remaining = try recoveredStore.pending(), historical = try recoveredStore.completedProof(draftID:created.id)
        #expect(remaining == nil && historical == pending)
        try await fresh.signOut()
        try await bridge.finish() // verifies actual backend one provider call, one confirm POST, exact one GET and zero egress
    } catch {
        let stage = await bridge.progress()
        Issue.record("Native Workerd contract stopped at \(stage)")
        await bridge.stop()
        throw error
    }
}
#endif
