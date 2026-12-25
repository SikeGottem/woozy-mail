// Tests mail.looseEnds and mail.setLetGo over JSON-RPC against the demo service: nothing is claimed before a look, letting go is undoable, and answering or archiving takes a thread off.
import Foundation
import Testing
@testable import WoozyMailBridge
import WoozyMailCore

private func demoServer() async -> BridgeServer {
    let server = BridgeServer(config: BridgeConfig(isDemo: true, demoScenario: "standard")) { _ in }
    await server.start()
    return server
}

private func call(_ server: BridgeServer, _ method: String, _ params: [String: AnyCodable] = [:]) async -> RPCResponse {
    await server.handle(RPCRequest(jsonrpc: "2.0", id: .int(1), method: method, params: .object(params)))
}

private func ids(_ response: RPCResponse, _ list: String) -> [String] {
    (response.result?[list]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue }
}

@Suite("Anything left? over the bridge")
struct LooseEndsBridgeTests {
    private let jonah = "\(DemoMailService.personal.id)/sent-saltline"
    private let maren = "\(DemoMailService.freelance.id)/sent-fernhill"

    @Test func beforeALookItSaysNothingWasChecked() async throws {
        let server = await demoServer()
        let first = await call(server, "mail.looseEnds")
        #expect(first.error == nil)
        #expect(first.result?["lookedAt"]?.isNull == true)
        #expect(first.result?["checked"]?.arrayValue?.isEmpty == true)
        #expect(!ids(first, "owed").isEmpty, "the inbox here counts at once")
        #expect(ids(first, "silent").isEmpty)

        let looked = await call(server, "mail.looseEnds", ["look": .bool(true)])
        #expect(looked.result?["lookedAt"]?.isNull == false)
        #expect(looked.result?["checked"]?.arrayValue?.count == 4, "every account that is shown")
        #expect(ids(looked, "silent") == [jonah], "a reminder still waiting keeps Maren's invoice out")
        #expect(!ids(looked, "silent").contains(maren))
        #expect(ids(looked, "drafts").count == 1)
        await server.shutdown()
    }

    @Test func lettingGoTakesItOffAndUndoPutsItBack() async throws {
        let server = await demoServer()
        let looked = await call(server, "mail.looseEnds", ["look": .bool(true)])
        let draft = try #require(ids(looked, "drafts").first)
        for key in [jonah, draft] {
            #expect(await call(server, "mail.setLetGo", ["key": .string(key), "on": .bool(true)]).error == nil)
        }
        let after = await call(server, "mail.looseEnds")
        #expect(ids(after, "silent").isEmpty && ids(after, "drafts").isEmpty)
        #expect(ids(await call(server, "mail.looseEnds", ["look": .bool(true)]), "drafts").isEmpty, "kept past the next look")
        _ = await call(server, "mail.setLetGo", ["key": .string(jonah), "on": .bool(false)])
        #expect(ids(await call(server, "mail.looseEnds"), "silent") == [jonah])
        #expect(await call(server, "mail.setLetGo", ["key": .string("nobody/none"), "on": .bool(true)]).error != nil)
        await server.shutdown()
    }

    @Test func archivingOrMarkingHandledTakesAnOwedThreadOff() async throws {
        let server = await demoServer()
        let owed = ids(await call(server, "mail.looseEnds", ["look": .bool(true)]), "owed")
        try #require(owed.count >= 2)
        _ = await call(server, "mail.archive", ["threadKey": .string(owed[0])])
        _ = await call(server, "mail.markHandled", ["threadKey": .string(owed[1]), "handled": .bool(true)])
        let left = ids(await call(server, "mail.looseEnds"), "owed")
        #expect(!left.contains(owed[0]) && !left.contains(owed[1]))
        await server.shutdown()
    }

    @Test func aFoundThreadCanBeOpened() async throws {
        let server = await demoServer()
        _ = await call(server, "mail.looseEnds", ["look": .bool(true)])
        #expect(await call(server, "mail.thread", ["threadKey": .string(jonah), "readBriefIfMissing": .bool(false)]).error == nil)
        await server.shutdown()
    }
}
