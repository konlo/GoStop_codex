import Foundation
import TestCLIKit

private enum RunnerError: Error, CustomStringConvertible {
    case missingValue(String)
    case invalidValue(flag: String, value: String)
    case scriptNotFound(String)
    case processLaunch(String)

    var description: String {
        switch self {
        case let .missingValue(flag):
            return "Missing value for \(flag)"
        case let .invalidValue(flag, value):
            return "Invalid value for \(flag): \(value)"
        case let .scriptNotFound(path):
            return "Worktree script not found: \(path)"
        case let .processLaunch(message):
            return "Failed to launch process: \(message)"
        }
    }
}

private enum WorktreeMode: String {
    case off
    case auto
    case path
}

private enum WorktreeKeep: String {
    case never
    case onFailure = "on-failure"
    case always
}

private struct RunnerOptions {
    var mode: AgentTransport = .inProcess
    var rounds: Int = 100
    var pollMs: Int = 250
    var stepTimeoutMs: Int = 12_000
    var seedBase: UInt64?
    var host: String = "127.0.0.1"
    var port: UInt16 = 8080
    var worktreeMode: WorktreeMode = .auto
    var worktreePath: String
    var worktreeKeep: WorktreeKeep = .onFailure
    var stopOnFailure = true
    var watch = false

    init() {
        let cwd = FileManager.default.currentDirectoryPath
        self.worktreePath = "\(cwd)/.worktrees"
    }
}

private func usage() -> String {
    [
        "GoStopAgentRunner options:",
        "  --mode in-process|socket",
        "  --rounds <int>",
        "  --poll-ms <int>",
        "  --step-timeout <int>",
        "  --seed-base <uint64>",
        "  --host <string>",
        "  --port <uint16>",
        "  --worktree off|auto|path",
        "  --worktree-path <abs-path>",
        "  --worktree-keep never|on-failure|always",
        "  --stop-on-failure true|false",
        "  --watch true|false",
        "  --help"
    ].joined(separator: "\n")
}

private func parseOptions(arguments: [String]) throws -> RunnerOptions {
    var options = RunnerOptions()
    var index = 0

    func readValue(for flag: String) throws -> String {
        index += 1
        guard index < arguments.count else {
            throw RunnerError.missingValue(flag)
        }
        return arguments[index]
    }

    while index < arguments.count {
        let flag = arguments[index]
        switch flag {
        case "--help", "-h":
            print(usage())
            exit(0)
        case "--mode":
            let value = try readValue(for: flag)
            guard let parsed = AgentTransport(rawValue: value) else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.mode = parsed
        case "--rounds":
            let value = try readValue(for: flag)
            guard let parsed = Int(value), parsed > 0 else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.rounds = parsed
        case "--poll-ms":
            let value = try readValue(for: flag)
            guard let parsed = Int(value), parsed > 0 else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.pollMs = parsed
        case "--step-timeout":
            let value = try readValue(for: flag)
            guard let parsed = Int(value), parsed > 0 else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.stepTimeoutMs = parsed
        case "--seed-base":
            let value = try readValue(for: flag)
            guard let parsed = UInt64(value) else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.seedBase = parsed
        case "--host":
            options.host = try readValue(for: flag)
        case "--port":
            let value = try readValue(for: flag)
            guard let parsed = UInt16(value) else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.port = parsed
        case "--worktree":
            let value = try readValue(for: flag)
            guard let parsed = WorktreeMode(rawValue: value) else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.worktreeMode = parsed
        case "--worktree-path":
            let value = try readValue(for: flag)
            guard value.hasPrefix("/") else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.worktreePath = value
        case "--worktree-keep":
            let value = try readValue(for: flag)
            guard let parsed = WorktreeKeep(rawValue: value) else {
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
            options.worktreeKeep = parsed
        case "--stop-on-failure":
            let value = try readValue(for: flag)
            switch value {
            case "true":
                options.stopOnFailure = true
            case "false":
                options.stopOnFailure = false
            default:
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
        case "--watch":
            let value = try readValue(for: flag)
            switch value {
            case "true":
                options.watch = true
            case "false":
                options.watch = false
            default:
                throw RunnerError.invalidValue(flag: flag, value: value)
            }
        default:
            throw RunnerError.invalidValue(flag: "argument", value: flag)
        }
        index += 1
    }

    return options
}

private func runViaWorktreeScript(_ options: RunnerOptions) throws -> Int32 {
    let cwd = FileManager.default.currentDirectoryPath
    let scriptPath = "\(cwd)/TestCLI/scripts/run_test_agent_in_worktree.sh"
    guard FileManager.default.fileExists(atPath: scriptPath) else {
        throw RunnerError.scriptNotFound(scriptPath)
    }

    var args: [String] = [
        "bash", scriptPath,
        "--mode", options.mode.rawValue,
        "--rounds", String(options.rounds),
        "--poll-ms", String(options.pollMs),
        "--step-timeout", String(options.stepTimeoutMs),
        "--host", options.host,
        "--port", String(options.port),
        "--worktree-mode", options.worktreeMode.rawValue,
        "--worktree-path", options.worktreePath,
        "--worktree-keep", options.worktreeKeep.rawValue,
        "--stop-on-failure", options.stopOnFailure ? "true" : "false",
        "--watch", options.watch ? "true" : "false"
    ]

    if let seedBase = options.seedBase {
        args.append(contentsOf: ["--seed-base", String(seedBase)])
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = args
    process.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)

    do {
        try process.run()
    } catch {
        throw RunnerError.processLaunch(error.localizedDescription)
    }
    process.waitUntilExit()
    return process.terminationStatus
}

do {
    let options = try parseOptions(arguments: Array(CommandLine.arguments.dropFirst()))
    let environment = ProcessInfo.processInfo.environment
    let worktreeActive = environment["GOSTOP_WORKTREE_ACTIVE"] == "1"

    if options.worktreeMode != .off, !worktreeActive {
        let status = try runViaWorktreeScript(options)
        exit(status)
    }

    let runID = environment["GOSTOP_RUN_ID"] ?? UUID().uuidString.lowercased()
    let artifactBasePath = environment["GOSTOP_ARTIFACT_BASE"]
    let config = AgentRunConfig(
        mode: options.mode,
        rounds: options.rounds,
        pollIntervalMs: options.pollMs,
        stepTimeoutMs: options.stepTimeoutMs,
        seedBase: options.seedBase,
        host: options.host,
        port: options.port,
        stopOnFailure: options.stopOnFailure,
        runID: runID,
        artifactBasePath: artifactBasePath,
        manageSocketBridge: true,
        watch: options.watch
    )

    let result = GoStopTestAgentV3(config: config).run()

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(result)
    if let json = String(data: data, encoding: .utf8) {
        print(json)
    }

    exit(result.success ? 0 : 1)
} catch {
    fputs("GoStopAgentRunner error: \(error)\n", stderr)
    fputs(usage() + "\n", stderr)
    exit(2)
}
