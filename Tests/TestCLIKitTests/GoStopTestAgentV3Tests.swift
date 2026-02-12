import Foundation
import TestCLIKit
import Testing

#if canImport(Darwin)
import Darwin
#endif

struct GoStopTestAgentV3Tests {
    @Test func inProcessRunProducesArtifacts() throws {
        let artifactBase = tempArtifactBase("inproc")
        let config = AgentRunConfig(
            mode: .inProcess,
            rounds: 3,
            pollIntervalMs: 10,
            stepTimeoutMs: 4_000,
            seedBase: 100,
            runID: "test-agent-inproc",
            artifactBasePath: artifactBase.path
        )

        let result = GoStopTestAgentV3(config: config).run()
        #expect(result.success)
        #expect(result.roundsCompleted == 3)
        #expect(result.checks["state_polling_available"] == true)
        #expect(result.checks["decision_reachability"] == true)

        let artifactRoot = result.artifactRootPath ?? ""
        #expect(FileManager.default.fileExists(atPath: artifactRoot + "/replay.json"))
        #expect(FileManager.default.fileExists(atPath: artifactRoot + "/rule_checklist_report.md"))
    }

    @Test func socketAndInProcessCheckParity() throws {
        let base = tempArtifactBase("parity")
        let inprocConfig = AgentRunConfig(
            mode: .inProcess,
            rounds: 2,
            pollIntervalMs: 10,
            stepTimeoutMs: 4_000,
            seedBase: 333,
            runID: "test-agent-parity-inproc",
            artifactBasePath: base.path
        )
        let socketConfig = AgentRunConfig(
            mode: .socket,
            rounds: 2,
            pollIntervalMs: 10,
            stepTimeoutMs: 4_000,
            seedBase: 333,
            host: "127.0.0.1",
            port: freePort(),
            runID: "test-agent-parity-socket",
            artifactBasePath: base.path
        )

        let inproc = GoStopTestAgentV3(config: inprocConfig).run()
        let socket = GoStopTestAgentV3(config: socketConfig).run()

        #expect(inproc.success)
        #expect(socket.success)
        #expect(inproc.checks == socket.checks)
    }

    private func tempArtifactBase(_ suffix: String) -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("gostop-agent-v3-\(suffix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private func freePort() -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 {
            return 28080
        }
        defer { _ = Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.bind(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindResult != 0 {
            return 28080
        }

        var name = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &name) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.getsockname(fd, sockaddrPtr, &len)
            }
        }
        if result != 0 {
            return 28080
        }

        return UInt16(bigEndian: name.sin_port)
    }
}
