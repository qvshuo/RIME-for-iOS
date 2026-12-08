import Foundation

extension RimeContext {
    func ensureInstallationInfo() throws {
        try lock.withLock {
            try rewriteInstallationInfo(syncDir: RimePaths.syncDirectory, installationID: nil)
        }
    }

    private func rewriteInstallationInfo(syncDir: URL, installationID: String?) throws {
        let dir = RimePaths.userDataDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: syncDir, withIntermediateDirectories: true)

        let file = dir.appendingPathComponent("installation.yaml")
        let existing = try? String(contentsOf: file, encoding: .utf8)
        var lines = (existing?.components(separatedBy: "\n") ?? [])
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        if let installationID {
            lines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("installation_id:") }
            lines.insert("installation_id: \(try yamlString(installationID))", at: 0)
        } else {
            let hasID = lines.contains { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("installation_id:") else { return false }
                let value = trimmed.dropFirst("installation_id:".count).trimmingCharacters(in: .whitespaces)
                return !value.isEmpty && value != "\"\"" && value != "''"
            }
            if !hasID {
                lines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("installation_id:") }
                lines.insert("installation_id: \(try yamlString("iPhone"))", at: 0)
            }
        }
        lines = lines.filter {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return !trimmed.hasPrefix("backup_config_files:") && !trimmed.hasPrefix("sync_dir:")
        }
        lines.append("backup_config_files: true")
        lines.append("sync_dir: \(try yamlString(syncDir.path))")
        let updated = lines.joined(separator: "\n")
        if updated != existing {
            try updated.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    private func yamlString(_ value: String) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    public func syncUserData(staging: URL, installationID: String) throws -> URL {
        try lock.withLock {
            guard isReady, let runTask = rimeAPI.run_task else { throw RimeError.syncFailed }
            try rewriteInstallationInfo(syncDir: staging, installationID: installationID)
            destroySession()
            let result = Result {
                let export = staging.appendingPathComponent(installationID, isDirectory: true)
                try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
                for task in ["installation_update", "backup_config_files", "user_dict_sync"] {
                    guard runTask(task) else {
                        log("librime 同步任务失败：\(task)")
                        throw RimeError.syncFailed
                    }
                }
                return export
            }
            try rewriteInstallationInfo(syncDir: RimePaths.syncDirectory, installationID: installationID)
            guard runTask("installation_update") else { throw RimeError.syncFailed }
            return try result.get()
        }
    }
}
