//
//  PluginConnection.swift
//  CodeDraft — Plugin system (PRP 32)
//
//  One JSON-RPC 2.0 connection to a running plugin process. Owns the framed
//  stdio loop, correlates host→plugin requests by id (with timeouts), services
//  plugin→host requests via `PluginHost` (capability-checked), and performs the
//  `initialize`/`initialized` handshake. An actor, so all protocol state and
//  writes are serialized without locks.
//

import Foundation

enum PluginConnectionError: LocalizedError {
    case interpreterNotFound(String)
    case launchFailed(String)
    case handshakeFailed(String)
    case timedOut(String)
    case closed

    var errorDescription: String? {
        switch self {
            case .interpreterNotFound(let name):
                return "Could not find the plugin interpreter \"\(name)\" on your PATH."
            case .launchFailed(let reason):
                return "Failed to launch the plugin process: \(reason)"
            case .handshakeFailed(let reason):
                return "Plugin handshake failed: \(reason)"
            case .timedOut(let method):
                return "The plugin did not respond to \"\(method)\" in time."
            case .closed:
                return "The plugin connection is closed."
        }
    }
}

actor PluginConnection {

    private enum State { case idle, ready, closed }

    private let manifest: PluginManifest
    private let folder: URL
    private let host: PluginHost
    private let hostVersion: String

    private var process: PluginProcess?
    private let frameReader = Framing.FrameReader()
    private var pending: [JSONRPCID: CheckedContinuation<JSONValue, Error>] = [:]
    private var nextRequestID = 1
    private var state: State = .idle
    private var readTask: Task<Void, Never>?
    private var startTask: Task<Void, Error>?

    init(manifest: PluginManifest, folder: URL, host: PluginHost, hostVersion: String) {
        self.manifest = manifest
        self.folder = folder
        self.host = host
        self.hostVersion = hostVersion
    }

    // MARK: - Lifecycle

    /// Spawns the process and completes the handshake if not already running.
    /// Concurrent callers share a single in-flight start.
    func ensureReady() async throws {
        switch self.state {
            case .ready: return
            case .closed: throw PluginConnectionError.closed
            case .idle: break
        }
        if let startTask { try await startTask.value; return }
        let task = Task { try await self.start() }
        self.startTask = task
        do {
            try await task.value
        } catch {
            self.startTask = nil
            throw error
        }
    }

    private func start() async throws {
        guard let resolved = await PluginProcess.resolveInterpreter(self.manifest.entry.interpreter) else {
            throw PluginConnectionError.interpreterNotFound(self.manifest.entry.interpreter)
        }

        let process = PluginProcess(
            executableURL: resolved.executable,
            arguments: self.manifest.entry.args,
            currentDirectoryURL: self.folder,
            environment: resolved.environment
        )
        let pluginName = self.manifest.name
        process.onStderr = { line in
            NSLog("[Plugin:%@] %@", pluginName, line)
        }

        do {
            try process.launch()
        } catch {
            throw PluginConnectionError.launchFailed(error.localizedDescription)
        }
        self.process = process

        // Consume stdout frames on a dedicated task.
        self.readTask = Task { [weak self] in
            guard let stream = process.stdoutChunks else { return }
            for await chunk in stream {
                await self?.ingest(chunk)
            }
            await self?.handleStreamClosed()
        }

        // Handshake: initialize → reply → initialized.
        let capabilities = self.manifest.capabilities ?? PluginManifest.Capabilities()
        let initParams: JSONValue = .object([
            "protocolVersion": .string(PluginProtocol.version),
            "hostVersion": .string(self.hostVersion),
            "capabilities": PluginProtocol.encode(capabilities),
        ])
        do {
            _ = try await self.request("initialize", initParams, timeout: 5)
        } catch {
            throw PluginConnectionError.handshakeFailed(error.localizedDescription)
        }
        try self.notify("initialized", nil)

        self.state = .ready
    }

    /// Runs a contributed command and returns the plugin's result.
    func executeCommand(_ commandID: String, documentURI: String) async throws -> JSONValue {
        try await self.ensureReady()
        let params: JSONValue = .object([
            "commandId": .string(commandID),
            "args": .object(["uri": .string(documentURI)]),
        ])
        return try await self.request("command/execute", params, timeout: 60)
    }

    /// Gracefully shuts the plugin down, then force-terminates.
    func close() {
        guard self.state != .closed else { return }
        self.state = .closed
        try? self.notify("shutdown", nil)
        self.readTask?.cancel()
        self.process?.terminate()
        self.process = nil
        for (_, continuation) in self.pending {
            continuation.resume(throwing: PluginConnectionError.closed)
        }
        self.pending.removeAll()
    }

    // MARK: - Outgoing (host → plugin)

    private func request(_ method: String, _ params: JSONValue?, timeout: Double) async throws -> JSONValue {
        let id = JSONRPCID.int(self.nextRequestID)
        self.nextRequestID += 1
        let payload = try JSONEncoder().encode(JSONRPCRequest(id: id, method: method, params: params))

        return try await withCheckedThrowingContinuation { continuation in
            self.pending[id] = continuation
            do {
                try self.process?.sendFrame(payload)
            } catch {
                self.pending.removeValue(forKey: id)
                continuation.resume(throwing: PluginConnectionError.launchFailed(error.localizedDescription))
                return
            }
            // Per-request timeout — actor isolation makes the removeValue race-free.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                await self?.failIfPending(id, method: method)
            }
        }
    }

    private func failIfPending(_ id: JSONRPCID, method: String) {
        if let continuation = self.pending.removeValue(forKey: id) {
            continuation.resume(throwing: PluginConnectionError.timedOut(method))
        }
    }

    private func notify(_ method: String, _ params: JSONValue?) throws {
        let payload = try JSONEncoder().encode(JSONRPCNotification(method: method, params: params))
        try self.process?.sendFrame(payload)
    }

    private func respond(_ response: JSONRPCResponse) {
        guard let payload = try? JSONEncoder().encode(response) else { return }
        try? self.process?.sendFrame(payload)
    }

    // MARK: - Incoming

    private func ingest(_ chunk: Data) {
        self.frameReader.append(chunk)
        while let body = self.frameReader.next() {
            self.route(body)
        }
    }

    private func route(_ body: Data) {
        guard let message = try? JSONRPCMessage.decode(body) else {
            NSLog("[Plugin:%@] dropped malformed frame", self.manifest.name)
            return
        }
        switch message {
            case .response(let response):
                if let continuation = self.pending.removeValue(forKey: response.id) {
                    if let error = response.error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: response.result ?? .null)
                    }
                }
            case .request(let request):
                Task { await self.service(request) }
            case .notification:
                break   // Plugins emit no host-bound notifications in v1.
        }
    }

    private func service(_ request: JSONRPCRequest) async {
        let capabilities = self.manifest.capabilities ?? PluginManifest.Capabilities()
        do {
            let result = try await self.host.handle(
                method: request.method,
                params: request.params,
                capabilities: capabilities,
                pluginName: self.manifest.name
            )
            self.respond(JSONRPCResponse(id: request.id, result: result))
        } catch let error as JSONRPCError {
            self.respond(JSONRPCResponse(id: request.id, error: error))
        } catch {
            self.respond(JSONRPCResponse(
                id: request.id,
                error: JSONRPCError(code: JSONRPCError.internalError, message: error.localizedDescription)
            ))
        }
    }

    private func handleStreamClosed() {
        guard self.state != .closed else { return }
        self.state = .closed
        for (_, continuation) in self.pending {
            continuation.resume(throwing: PluginConnectionError.closed)
        }
        self.pending.removeAll()
    }
}

// MARK: - Protocol constants

enum PluginProtocol {
    static let version = "1.0"

    /// Encodes the granted capability set into the handshake payload.
    static func encode(_ capabilities: PluginManifest.Capabilities) -> JSONValue {
        .object([
            "readBuffer": .bool(capabilities.readBuffer),
            "modifyBuffer": .bool(capabilities.modifyBuffer),
            "panel": .bool(capabilities.panel),
            "process": .bool(capabilities.process),
            "filesystem": .string(capabilities.filesystem.rawValue),
            "network": .array(capabilities.network.map(JSONValue.string)),
        ])
    }
}
