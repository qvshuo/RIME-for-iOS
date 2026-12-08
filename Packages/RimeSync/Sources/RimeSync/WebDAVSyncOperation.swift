import Foundation
import RimeEngine

protocol WebDAVTransport: Sendable {
    func listDirectory(relativePath: String) async throws -> [WebDAVClient.Entry]
    func download(relativePath: String, to file: URL) async throws
    func upload(relativePath: String, file: URL) async throws
    func createDirectory(relativePath: String) async throws
}

extension WebDAVClient: WebDAVTransport {}

public struct WebDAVSyncOperation: Sendable {
    let client: any WebDAVTransport
    let root: String
    let installationID: String

    public init(credentials: WebDAVCredentials) throws {
        let saved = try credentials.validated()
        self.init(client: WebDAVClient(credentials: saved, requestTimeout: 15, resourceTimeout: 60),
                  root: saved.resolvedSyncPath, installationID: saved.resolvedInstallationID)
    }

    init(client: any WebDAVTransport, root: String, installationID: String) {
        self.client = client
        self.root = root
        self.installationID = installationID
    }

    public func download(to staging: URL) async throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let devices: [String]
        do {
            devices = try await client.listDirectory(relativePath: root)
                .filter { $0.isDirectory && $0.name != installationID }
                .map(\.name).sorted()
        } catch WebDAVClient.WebDAVError.serverError(let code) where code == 404 {
            devices = []
        }
        guard devices.allSatisfy({ RimeSyncFiles.isInstallationID($0) }) else {
            throw WebDAVClient.WebDAVError.invalidResponse
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            var iterator = devices.makeIterator()
            for _ in 0..<2 {
                if let device = iterator.next() { group.addTask { try await download(device, to: staging) } }
            }
            while try await group.next() != nil {
                if let device = iterator.next() { group.addTask { try await download(device, to: staging) } }
            }
        }
        try Task.checkCancellation()
    }

    public func upload(from directory: URL) async throws {
        try Task.checkCancellation()
        let exports = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { RimeSyncFiles.names.contains($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !exports.isEmpty else { return }

        do {
            try await uploadFiles(exports)
        } catch WebDAVClient.WebDAVError.serverError(let code) where code == 404 || code == 409 {
            var parent = ""
            for component in root.split(separator: "/") {
                parent = parent.isEmpty ? String(component) : parent + "/" + component
                try await client.createDirectory(relativePath: parent)
            }
            try await client.createDirectory(relativePath: "\(root)/\(installationID)")
            try await uploadFiles(exports)
        }
    }

    private func uploadFiles(_ files: [URL]) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for file in files {
                group.addTask {
                    try Task.checkCancellation()
                    try await client.upload(relativePath: "\(root)/\(installationID)/\(file.lastPathComponent)", file: file)
                }
            }
            try await group.waitForAll()
        }
    }

    private func download(_ device: String, to staging: URL) async throws {
        let remote = "\(root)/\(device)"
        let entries = try await client.listDirectory(relativePath: remote)
            .filter { !$0.isDirectory && RimeSyncFiles.names.contains($0.name) }
        guard !entries.isEmpty else { return }
        let folder = staging.appendingPathComponent(device)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for file in entries {
                group.addTask {
                    try Task.checkCancellation()
                    try await client.download(relativePath: "\(remote)/\(file.name)", to: folder.appendingPathComponent(file.name))
                }
            }
            try await group.waitForAll()
        }
    }
}
