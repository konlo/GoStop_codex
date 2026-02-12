import CoreEngine
import Foundation
import TestCLIKit

let args = CommandLine.arguments
let useSocket = args.contains("--socket")

if useSocket {
    do {
        let bridge = try TestBridgeV2(port: 8080)
        bridge.start()
        print("{\"status\":\"ready\",\"message\":\"GoStop Test Bridge V2 socket mode\"}")
        fflush(stdout)
        dispatchMain()
    } catch {
        print("{\"status\":\"error\",\"error\":\"\(error.localizedDescription)\"}")
        fflush(stdout)
        exit(1)
    }
} else {
    let gateway = APIGatewayV2()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]

    func printResponse(_ response: APIResponseV2) {
        if let data = try? encoder.encode(response),
           let json = String(data: data, encoding: .utf8) {
            print(json)
            fflush(stdout)
        }
    }

    let ready = APIResponseV2(
        status: "ready",
        message: "GoStop CLI Ready (stdin/stdout JSON)",
        error: nil,
        errorCode: nil,
        state: AgentStateDTO(from: gateway.engine.snapshot()),
        traceId: UUID().uuidString,
        timingMs: 0,
        deckValidation: nil,
        recentLogs: nil,
        artifactRootPath: gateway.artifactRootPath
    )
    printResponse(ready)

    while let line = readLine(), !line.isEmpty {
        guard let data = line.data(using: .utf8) else { continue }
        if line == "exit" {
            gateway.finalizeDebugReports(reason: "cli exit")
            break
        }

        do {
            let cmd = try JSONDecoder().decode(APICommandV2.self, from: data)
            let resp = gateway.handle(cmd)
            printResponse(resp)
        } catch {
            let resp = APIResponseV2(
                status: "error",
                message: nil,
                error: "Invalid JSON: \(error.localizedDescription)",
                errorCode: .internalError,
                state: AgentStateDTO(from: gateway.engine.snapshot()),
                traceId: UUID().uuidString,
                timingMs: 0,
                deckValidation: nil,
                recentLogs: nil,
                artifactRootPath: gateway.artifactRootPath
            )
            printResponse(resp)
        }
    }

    gateway.finalizeDebugReports(reason: "cli finished")
}
