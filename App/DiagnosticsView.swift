import RimeEngine
import SwiftUI
import UniformTypeIdentifiers

struct DiagnosticsView: View {
    @State private var session = ManagementSession()
    @State private var display: LogDisplay?
    @State private var message: FeedbackMessage?

    private var headerSubtitle: String? {
        if let activity = session.activeActivity {
            return activity
        }
        if let date = display?.snapshotDate {
            return "更新于 \(date.formatted(date: .abbreviated, time: .shortened))"
        }
        if display?.isEmpty == false {
            return "当前仅显示应用日志，轻点刷新以获取键盘日志。"
        }
        return nil
    }

    private var showPromptBar: Bool {
        session.prompt != nil || message != nil
    }

    private var showToolbarControls: Bool {
        display?.isEmpty == false || display?.snapshotDate != nil || session.isBusy || showPromptBar
    }

    var body: some View {
        Group {
            if let display {
                VStack(spacing: 0) {
                    if let headerSubtitle {
                        Text(headerSubtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        Divider()
                    }

                    if let prompt = session.prompt {
                        ManagementStatus(session: session, prompt: prompt)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        Divider()
                    } else if let message {
                        FeedbackFooterText(message: message)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        Divider()
                    }

                    if display.isEmpty {
                        if display.snapshotDate != nil {
                            ContentUnavailableView(
                                "暂无日志",
                                systemImage: "doc.text",
                                description: Text("目前没有可显示的诊断记录。")
                            )
                        } else {
                            ContentUnavailableView {
                                Label("暂无日志", systemImage: "doc.text")
                            } description: {
                                Text("轻点下方按钮获取键盘诊断日志。")
                            } actions: {
                                Button("获取日志", action: refresh)
                                    .buttonStyle(.bordered)
                                    .disabled(session.isBusy)
                            }
                        }
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(display.chunks) { chunk in
                                    Text(verbatim: chunk.text)
                                        .font(.system(.footnote, design: .monospaced))
                                        .lineSpacing(3)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(16)
                        }
                        .defaultScrollAnchor(.bottom, for: .initialOffset)
                        .id(display.version)
                        .accessibilityIdentifier("diagnostics-log")
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let data = display?.exportData, !data.isEmpty {
                ShareLink(
                    item: ManagementLogFile(data: data),
                    preview: SharePreview("RIMEForiOS-diagnostics.txt")
                )
                .accessibilityLabel("导出日志")
            }
            if showToolbarControls {
                if session.isBusy && session.prompt == nil {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在刷新日志")
                } else {
                    Button("刷新", systemImage: "arrow.clockwise", action: refresh)
                        .accessibilityLabel("刷新日志")
                        .disabled(session.isBusy)
                }
            }
        }
        .modifier(ManagementConnection(session: session))
        .task {
            let loaded = await Task.detached(priority: .userInitiated) {
                let cached = LogCache.load()
                let events = AppDiagnostics.currentEvents()
                return LogDisplay.build(snapshotData: cached.data, snapshotDate: cached.date, appEvents: events)
            }.value
            display = loaded
        }
    }

    private func refresh() {
        message = nil
        session.fetchLogs { result in
            Task { @MainActor in
                switch result {
                case .success(let data):
                    let date = Date.now
                    let saveFailed = await Task.detached(priority: .userInitiated) {
                        do {
                            try LogCache.save(data: data, date: date)
                            return false
                        } catch {
                            return true
                        }
                    }.value
                    let rebuilt = await Task.detached(priority: .userInitiated) {
                        let events = AppDiagnostics.currentEvents()
                        return LogDisplay.build(snapshotData: data, snapshotDate: date, appEvents: events)
                    }.value
                    display = rebuilt
                    if saveFailed {
                        message = FeedbackMessage("已获取最新日志，但未能缓存到本地。", tone: .warning)
                    }
                case .failure(let error):
                    let rebuilt = await Task.detached(priority: .userInitiated) {
                        let cached = LogCache.load()
                        let events = AppDiagnostics.currentEvents()
                        return LogDisplay.build(snapshotData: cached.data, snapshotDate: cached.date, appEvents: events)
                    }.value
                    display = rebuilt
                    message = FeedbackMessage(error.localizedDescription, tone: .error)
                }
            }
        }
    }
}

enum AppDiagnostics {
    private static let url = URL.cachesDirectory.appendingPathComponent("RIMEForiOS-app.log")
    private static let file = BoundedLogFile(url: url, limit: 32 * 1024)

    static func record(_ message: String) {
        try? file.append(Data("[\(Date.now.ISO8601Format())] \(message)\n".utf8))
    }

    static func currentEvents() -> Data {
        guard let events = try? Data(contentsOf: url), !events.isEmpty else { return Data() }
        var result = Data("--- app.log ---\n".utf8)
        result.append(events)
        return result
    }

    static func combine(snapshot: Data?, appEvents: Data) -> Data {
        let base = snapshot ?? Data()
        guard !appEvents.isEmpty else { return base }
        if base.isEmpty { return appEvents }
        var result = base
        result.append(contentsOf: "\n\n".utf8)
        result.append(appEvents)
        return result
    }
}

private struct LogChunk: Identifiable, Sendable {
    let id: Int
    let text: String

    static func split(_ data: Data) -> [Self] {
        guard !data.isEmpty else { return [] }
        let content = String(decoding: data, as: UTF8.self)
        guard !content.isEmpty else { return [] }

        let maxLines = 40
        let maxBytes = 4096
        var chunks: [Self] = []
        var chunkStart = content.startIndex
        var lineCount = 0
        var chunkBytes = 0

        func flush(to end: String.Index) {
            guard chunkStart < end else { return }
            var sliceEnd = end
            let previous = content.index(before: sliceEnd)
            if content[previous] == "\n" {
                sliceEnd = previous
            }
            if chunkStart < sliceEnd {
                chunks.append(Self(id: chunks.count, text: String(content[chunkStart..<sliceEnd])))
            }
            chunkStart = end
            lineCount = 0
            chunkBytes = 0
        }

        var index = content.startIndex
        while index < content.endIndex {
            let lineStart = index
            while index < content.endIndex, content[index] != "\n" {
                content.formIndex(after: &index)
            }
            if index < content.endIndex {
                content.formIndex(after: &index)
            }
            let lineEnd = index
            let lineBytes = content.utf8.distance(from: lineStart, to: lineEnd)

            if lineBytes > maxBytes {
                flush(to: lineStart)
                var partStart = lineStart
                var partBytes = 0
                var cursor = lineStart
                while cursor < lineEnd {
                    let next = content.index(after: cursor)
                    let charBytes = content.utf8.distance(from: cursor, to: next)
                    if partBytes > 0 && partBytes + charBytes > maxBytes {
                        chunks.append(Self(id: chunks.count, text: String(content[partStart..<cursor])))
                        partStart = cursor
                        partBytes = 0
                    }
                    partBytes += charBytes
                    cursor = next
                }
                if partStart < lineEnd {
                    var sliceEnd = lineEnd
                    let previous = content.index(before: sliceEnd)
                    if sliceEnd > partStart && content[previous] == "\n" {
                        sliceEnd = previous
                    }
                    if partStart < sliceEnd {
                        chunks.append(Self(id: chunks.count, text: String(content[partStart..<sliceEnd])))
                    }
                }
                chunkStart = lineEnd
                lineCount = 0
                chunkBytes = 0
                continue
            }

            if lineCount >= maxLines || (chunkBytes > 0 && chunkBytes + lineBytes > maxBytes) {
                flush(to: lineStart)
            }
            lineCount += 1
            chunkBytes += lineBytes
        }

        flush(to: content.endIndex)
        return chunks
    }
}

private struct LogDisplay: Sendable {
    let chunks: [LogChunk]
    let exportData: Data
    let snapshotDate: Date?
    let version: UUID

    var isEmpty: Bool { exportData.isEmpty }

    static func build(snapshotData: Data?, snapshotDate: Date?, appEvents: Data) -> Self {
        let exportData = AppDiagnostics.combine(snapshot: snapshotData, appEvents: appEvents)
        return Self(
            chunks: LogChunk.split(exportData),
            exportData: exportData,
            snapshotDate: snapshotDate,
            version: UUID()
        )
    }
}

private enum LogCache {
    private static let fileURL = URL.cachesDirectory.appendingPathComponent("RIMEForiOS-diagnostics.log")
    private static let dateKey = "RIME.logSnapshotDate"

    static func load() -> (data: Data?, date: Date?) {
        let date = UserDefaults.standard.object(forKey: dateKey) as? Date
        let data = try? Data(contentsOf: fileURL)
        return (data, data == nil ? nil : date)
    }

    static func save(data: Data, date: Date) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        UserDefaults.standard.set(date, forKey: dateKey)
    }
}

private struct ManagementLogFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { $0.data }
            .suggestedFileName("RIMEForiOS-diagnostics.txt")
    }
}
