import CoreEngine
import TestCLIKit
import Testing

struct TestBridgeContractTests {
    @Test func stateAndStartContract() {
        let gateway = APIGatewayV2(engine: GoStopEngine(seed: 1234))

        let stateResp = gateway.handle(APICommandV2(action: "state", requestId: "r1"))
        #expect(stateResp.status == "ok")
        #expect(stateResp.traceId == "r1")
        #expect(stateResp.state != nil)
        #expect(stateResp.state?.gamePhase == "setup")
        #expect(stateResp.artifactRootPath != nil)

        let startResp = gateway.handle(APICommandV2(action: "start", requestId: "r2"))
        #expect(startResp.status == "ok")
        #expect(startResp.traceId == "r2")
        #expect(startResp.state?.gamePhase == "playing")
        #expect(startResp.artifactRootPath != nil)
    }

    @Test func unknownActionReturnsErrorCode() {
        let gateway = APIGatewayV2(engine: GoStopEngine(seed: 1))
        let resp = gateway.handle(APICommandV2(action: "something-else", requestId: "x"))
        #expect(resp.status == "error")
        #expect(resp.errorCode == .unknownAction)
        #expect(resp.traceId == "x")
        #expect(resp.artifactRootPath != nil)
    }

    @Test func debugDiffAndReplayExportActions() {
        let gateway = APIGatewayV2(engine: GoStopEngine(seed: 99))
        _ = gateway.handle(APICommandV2(action: "start", requestId: "s"))

        let diffResp = gateway.handle(APICommandV2(action: "debugDiff", requestId: "d"))
        #expect(diffResp.status == "ok")
        #expect(diffResp.traceId == "d")

        let replayResp = gateway.handle(APICommandV2(action: "replayExport", requestId: "r"))
        #expect(replayResp.status == "ok")
        #expect((replayResp.message ?? "").contains("replay"))
    }
}
