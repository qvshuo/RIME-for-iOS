import Foundation
import Network
import Observation

enum ManagementSyncExchange {
    case exported(phraseConflict: Bool)
    case running
    case interrupted
    case unknown
    case error(String)
}

enum ManagementCallError: Error, LocalizedError {
    case remote(String)
    case unexpectedReply

    var errorDescription: String? {
        switch self {
        case .remote(let message): message
        case .unexpectedReply: "未能完成操作，请重试。"
        }
    }
}

@MainActor
@Observable
final class ManagementSession {
    enum Prompt: Equatable {
        case awaitingSwitch
        case permissionDenied
        case timedOut
        case error(String)
    }

    private struct Operation {
        let activity: String
        let request: ManagementRequest
        let input: URL?
        let output: URL?
        let onDispatch: @MainActor () throws -> Void
        let onReply: @MainActor (ManagementReply) -> Void
    }

    private enum Phase {
        case idle(Prompt?)
        case connecting(Operation, invitation: String?, awaitingSwitch: Bool)
        case exchanging(invitation: String, activity: String)
        case connectionTimedOut(Operation)
    }

    private var phase: Phase = .idle(nil)
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var switchPromptTask: Task<Void, Never>?
    @ObservationIgnored private var exchangeTask: Task<Void, Never>?

    var invitation: String? {
        switch phase {
        case .connecting(_, let invitation, _): invitation
        case .exchanging(let invitation, _): invitation
        default: nil
        }
    }

    var isBusy: Bool {
        switch phase {
        case .connecting, .exchanging: true
        default: false
        }
    }

    var activeActivity: String? {
        switch phase {
        case .connecting(let operation, _, false): operation.activity
        case .exchanging(_, let activity): activity
        default: nil
        }
    }

    var prompt: Prompt? {
        switch phase {
        case .connecting(_, _, true): .awaitingSwitch
        case .connectionTimedOut: .timedOut
        case .idle(let prompt): prompt
        default: nil
        }
    }

    func retry() {
        guard case .connectionTimedOut(let operation) = phase else { return }
        connect(operation)
    }

    func fetchDictionaryStatus(onComplete: @escaping @MainActor (Result<String?, ManagementCallError>) -> Void) {
        enqueueDecoded(activity: "正在检查词库…", .dictionaryStatus, onComplete: onComplete) { reply in
            if case .dictionaryInstalled(let commit) = reply { return commit }
            return nil
        }
    }

    func installDictionary(commit: String, from directory: URL,
                           onComplete: @escaping @MainActor (Result<String?, ManagementCallError>) -> Void) {
        enqueueDecoded(activity: "正在安装词库…", .installDictionary(commit: commit), input: directory, onComplete: onComplete) { reply in
            if case .dictionaryInstalled(let active) = reply { return active }
            return nil
        }
    }

    func fetchLogs(onComplete: @escaping @MainActor (Result<Data, ManagementCallError>) -> Void) {
        enqueueDecoded(activity: "正在获取日志…", .logs, onComplete: onComplete) { reply in
            if case .logs(let data) = reply { return data }
            return nil
        }
    }

    func runSync(id: UUID, installationID: String, input: URL, output: URL,
                 onDispatch: @escaping @MainActor () throws -> Void,
                 onResult: @escaping @MainActor (ManagementSyncExchange) -> Void) {
        enqueue(activity: "正在合并词库…", .sync(id, installationID: installationID), input: input, output: output, onDispatch: onDispatch) {
            onResult(Self.mapSyncReply($0))
        }
    }

    func querySyncStatus(id: UUID, output: URL, onResult: @escaping @MainActor (ManagementSyncExchange) -> Void) {
        enqueue(activity: "正在查询同步状态…", .syncStatus(id), output: output) {
            onResult(Self.mapSyncReply($0))
        }
    }

    private func enqueueDecoded<Value>(
        activity: String,
        _ request: ManagementRequest,
        input: URL? = nil,
        onComplete: @escaping @MainActor (Result<Value, ManagementCallError>) -> Void,
        decode: @escaping @MainActor (ManagementReply) -> Value?
    ) {
        enqueue(activity: activity, request, input: input) { reply in
            if case .error(let message) = reply {
                onComplete(.failure(.remote(message)))
            } else if let value = decode(reply) {
                onComplete(.success(value))
            } else {
                onComplete(.failure(.unexpectedReply))
            }
        }
    }

    private static func mapSyncReply(_ reply: ManagementReply) -> ManagementSyncExchange {
        switch reply {
        case .syncExport(let conflict): .exported(phraseConflict: conflict)
        case .sync(.running): .running
        case .sync(.interrupted): .interrupted
        case .sync(.unknown): .unknown
        case .error(let message): .error(message)
        default: .error(ManagementCallError.unexpectedReply.localizedDescription)
        }
    }

    private func enqueue(activity: String, _ request: ManagementRequest, input: URL? = nil, output: URL? = nil,
                         onDispatch: @escaping @MainActor () throws -> Void = {},
                         onReply: @escaping @MainActor (ManagementReply) -> Void) {
        guard !isBusy else { return }
        connect(Operation(activity: activity, request: request, input: input, output: output, onDispatch: onDispatch, onReply: onReply))
    }

    func receiveFieldReply(_ text: String) {
        guard case .connecting(_, let invitation?, _) = phase,
              text == ManagementAccess.deniedReply(to: invitation) else { return }
        transitionToEnd(.idle(.permissionDenied))
    }

    func finish(_ errorMessage: String? = nil) {
        transitionToEnd(.idle(errorMessage.map { .error($0) }))
    }

    private func connect(_ operation: Operation) {
        phase = .connecting(operation, invitation: nil, awaitingSwitch: false)
        let nonce = UUID()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: ManagementWire.address, port: .any)
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener,
                          case .connecting(let operation, _, _) = self.phase else { return }
                    switch state {
                    case .ready:
                        guard let port = listener.port else { return }
                        self.phase = .connecting(
                            operation,
                            invitation: ManagementInvitation(port: port, nonce: nonce).text(key: ManagementIdentity.key),
                            awaitingSwitch: false
                        )
                        self.scheduleSwitchPrompt()
                    case .failed:
                        self.finish("无法连接到 RIME 键盘，请重试。")
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener, self.connection == nil else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection)
                }
            }
            listener.start(queue: ManagementWire.queue)
            scheduleTimeout(.seconds(45), endingIn: .connectionTimedOut(operation))
        } catch {
            finish("无法连接到 RIME 键盘，请重试。")
        }
    }

    private func scheduleSwitchPrompt() {
        switchPromptTask?.cancel()
        switchPromptTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(1200))
                guard let self, case .connecting(let operation, let invitation, false) = self.phase else { return }
                self.phase = .connecting(operation, invitation: invitation, awaitingSwitch: true)
            } catch {}
        }
    }

    private func transitionToEnd(_ end: Phase) {
        let connection = self.connection
        let listener = self.listener
        self.connection = nil
        self.listener = nil
        exchangeTask?.cancel()
        exchangeTask = nil
        switchPromptTask?.cancel()
        switchPromptTask = nil
        timeout?.cancel()
        timeout = nil
        phase = end
        connection?.cancel()
        listener?.cancel()
    }

    private func accept(_ connection: NWConnection) {
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                switch state {
                case .ready:
                    guard case .connecting(let operation, let text?, _) = self.phase,
                          let invitation = ManagementInvitation.verified(text, key: ManagementIdentity.key) else {
                        self.connection = nil
                        connection.cancel()
                        return
                    }
                    self.authenticateAndRun(operation, invitation: invitation, text: text, connection: connection)
                case .failed, .cancelled:
                    self.connection = nil
                    connection.cancel()
                    if case .exchanging = self.phase {
                        self.finish("与键盘的连接已中断，请重试。")
                    }
                default: break
                }
            }
        }
        connection.start(queue: ManagementWire.queue)
    }

    private func authenticateAndRun(_ operation: Operation, invitation: ManagementInvitation, text: String, connection: NWConnection) {
        exchangeTask = Task {
            let handshakeDeadline = Task {
                try await Task.sleep(for: .seconds(3))
                connection.cancel()
            }
            do {
                let proof = try await ManagementWire.read(32, on: connection)
                handshakeDeadline.cancel()
                guard self.connection === connection,
                      case .connecting = self.phase,
                      invitation.accepts(proof, from: .keyboard, key: ManagementIdentity.key) else {
                    if self.connection === connection { self.connection = nil }
                    connection.cancel()
                    return
                }
                try await ManagementWire.sendBytes(invitation.proof(for: .app, key: ManagementIdentity.key), on: connection)
                guard self.connection === connection, case .connecting = self.phase else {
                    if self.connection === connection { self.connection = nil }
                    connection.cancel()
                    return
                }
                switchPromptTask?.cancel()
                switchPromptTask = nil
                self.listener?.cancel()
                self.listener = nil
                phase = .exchanging(invitation: text, activity: operation.activity)
                scheduleTimeout(.seconds(operation.input == nil && operation.output == nil ? 90 : 180),
                                endingIn: .idle(.error("操作超时，请稍后再试。")))
            } catch {
                handshakeDeadline.cancel()
                if self.connection === connection { self.connection = nil }
                connection.cancel()
                return
            }

            do {
                try operation.onDispatch()
            } catch {
                guard self.connection === connection else { return }
                finish(error.localizedDescription)
                return
            }

            do {
                try await ManagementWire.send(operation.request, on: connection)
                var reply = try await ManagementWire.receive(ManagementReply.self, on: connection)
                switch reply {
                case .dictionaryTransfer, .syncInput:
                    guard let input = operation.input else { throw CocoaError(.coderReadCorrupt) }
                    let content: ManagementFileTransfer.Content = if case .dictionaryTransfer = reply { .dictionary } else { .syncInput }
                    try await ManagementFileTransfer.send(directory: input, content: content, on: connection)
                    reply = try await ManagementWire.receive(ManagementReply.self, on: connection)
                default: break
                }
                if case .syncExport = reply {
                    guard let output = operation.output else { throw CocoaError(.coderReadCorrupt) }
                    try await ManagementFileTransfer.receive(at: output, content: .syncExport, on: connection)
                }
                try Task.checkCancellation()
                guard self.connection === connection else { return }
                finish()
                operation.onReply(reply)
            } catch {
                guard self.connection === connection else { return }
                finish("与键盘的连接已中断，请重试。")
            }
        }
    }

    private func scheduleTimeout(_ duration: Duration, endingIn end: Phase) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do {
                try await Task.sleep(for: duration)
                self?.transitionToEnd(end)
            } catch {}
        }
    }
}
