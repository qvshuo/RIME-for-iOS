import Darwin
import Foundation
import Testing
import RimeEngineC
import UIKit
@testable import KeyboardUI
@testable import RimeEngine

@MainActor
@Suite(.serialized)
struct CompositionCommitTests {
    @Test("排队的旧引擎快照不能覆盖新组合")
    func queuedSnapshotIsDiscarded() async {
        let engine = RimeContext.shared
        let queued = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            engine.lock.lock()
            engine.setContext(candidates: ["旧"], preedit: "old", highlighted: 0)
            engine.lock.unlock()
            queued.signal()
        }
        func snapshotQueued() -> Bool { queued.wait(timeout: .now() + 2) == .success }
        #expect(snapshotQueued())
        engine.lock.withLock {
            engine.setContext(candidates: ["新"], preedit: "new", highlighted: 0)
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(engine.preedit == "new")
        #expect(engine.hasPreedit)
        #expect(engine.candidates == ["新"])
        engine.lock.withLock {
            engine.setContext(candidates: [], preedit: "", highlighted: 0)
        }
        #expect(!engine.hasPreedit)
    }

    @Test("词库更新后重新加载新候选，激活失败时保留旧词库与用户文件")
    func replacesDictionaryInRunningEngine() async throws {
        let stderrBeforeLoading = dup(STDERR_FILENO)
        try #require(stderrBeforeLoading >= 0)
        defer {
            _ = dup2(stderrBeforeLoading, STDERR_FILENO)
            close(stderrBeforeLoading)
        }
        let engine = RimeContext.shared
        let files = FileManager.default
        let active = RimePaths.dictionaryDirectory
        let user = RimePaths.userDataDirectory
        try #require(!files.fileExists(atPath: active.path))
        let userExisted = files.fileExists(atPath: user.path)
        let sentinel = user.appendingPathComponent(UUID().uuidString)
        let scratch = active.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer {
            engine.destroySession()
            if engine.isReady { engine.rimeAPI.finalize!() }
            engine.isReady = false
            try? files.removeItem(at: active)
            try? files.removeItem(at: scratch)
            if userExisted {
                try? files.removeItem(at: sentinel)
            } else {
                try? files.removeItem(at: user)
            }
        }

        func stage(_ name: String, candidate: String, schema: String = "luna_pinyin") throws -> URL {
            let directory = scratch.appendingPathComponent(name)
            let build = directory.appendingPathComponent("build")
            let lua = directory.appendingPathComponent("lua")
            try files.createDirectory(at: build, withIntermediateDirectories: true)
            try files.createDirectory(at: lua, withIntermediateDirectories: true)
            try "schema_list:\n  - schema: \(schema)\n".write(
                to: build.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
            try """
            schema:
              schema_id: \(schema)
              name: Fixture
              version: "1"
            engine:
              processors: [speller, express_editor]
              segmentors: [abc_segmentor, fallback_segmentor]
              translators: [lua_translator@*revision]
            speller:
              alphabet: abcdefghijklmnopqrstuvwxyz
            """.write(to: build.appendingPathComponent("luna_pinyin.schema.yaml"), atomically: true, encoding: .utf8)
            try """
            return function (input, segment)
              yield(Candidate("fixture", segment.start, segment._end, "\(candidate)", ""))
            end
            """.write(to: lua.appendingPathComponent("revision.lua"), atomically: true, encoding: .utf8)
            for artifact in ["luna_pinyin_extended.table.bin", "luna_pinyin_extended.prism.bin", "melt_eng.table.bin"] {
                try Data().write(to: build.appendingPathComponent(artifact))
            }
            return directory
        }

        func candidate(for key: Int32) -> String? {
            defer { engine.reset() }
            _ = engine.processKey(key)
            return engine.candidates.first
        }

        try files.createDirectory(at: user, withIntermediateDirectories: true)
        try Data([1]).write(to: sentinel)
        engine.setAsciiMode(false)
        try await engine.installDictionary(from: stage("old", candidate: "旧"))
        _ = dup2(stderrBeforeLoading, STDERR_FILENO)
        #expect(candidate(for: 110) == "旧")
        try await engine.installDictionary(from: stage("new", candidate: "新"))
        #expect(candidate(for: 110) == "新")
        let invalid = try stage("invalid", candidate: "无效", schema: "invalid")
        await #expect(throws: RimeContext.RimeError.self) {
            try await engine.installDictionary(from: invalid)
        }
        #expect(candidate(for: 110) == "新")
        #expect(try Data(contentsOf: sentinel) == Data([1]))
    }

    @Test("大写混合组合仅显式确认时提交，兼容原生 RIME")
    func literalCompositionAndNativeCommits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let build = root.appendingPathComponent("build")
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try "schema_list:\n  - schema: regression\n".write(
            to: build.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        try """
        schema:
          schema_id: regression
          name: Regression
          version: "1"
        engine:
          processors: [ascii_composer, recognizer, speller, express_editor]
          segmentors: [ascii_segmentor, matcher, abc_segmentor, fallback_segmentor]
          translators: [echo_translator]
        speller:
          alphabet: abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ
        recognizer:
          patterns:
            uppercase: "[A-Z][-_+.'0-9A-Za-z]*$"
        """.write(to: build.appendingPathComponent("regression.schema.yaml"), atomically: true, encoding: .utf8)

        let engine = RimeContext.shared
        engine.lock.lock()
        defer { engine.lock.unlock() }
        try root.path.withCString { rootPtr in
            try build.path.withCString { buildPtr in
                var traits = RimeTraits()
                rimeStructInit(&traits)
                traits.shared_data_dir = rootPtr
                traits.user_data_dir = rootPtr
                traits.prebuilt_data_dir = buildPtr
                traits.log_dir = rootPtr
                if !engine.isSetup {
                    engine.rimeAPI.setup!(&traits)
                    engine.isSetup = true
                }
                engine.rimeAPI.initialize!(&traits)
                engine.rimeAPI.deployer_initialize!(&traits)
            }
        }
        #expect(engine.rimeAPI.find_module!("lua") != nil)
        #expect(engine.rimeAPI.find_module!("octagram") != nil)
        engine.isReady = true
        engine.session = engine.rimeAPI.create_session!()
        defer {
            engine.destroySession()
            engine.isReady = false
            engine.commitText = ""
            engine.setContext(candidates: [], preedit: "", highlighted: 0)
            engine.rimeAPI.finalize!()
        }
        #expect(engine.rimeAPI.select_schema!(engine.session, "regression"))

        for text in ["A", "AB", "ABC"] {
            for character in text.utf8 {
                #expect(engine.processKey(Int32(character)))
            }
            #expect(engine.preedit == text)
            #expect(engine.hasActiveComposition)
            #expect(engine.pollCommit() == nil)
            #expect(engine.commitComposition())
            let committed = try #require(engine.pollCommit())
            #expect(committed == text)
            #expect(engine.preedit.isEmpty)
            #expect(engine.pollCommit() == nil)
            #expect(!engine.commitComposition())
        }

        #expect(engine.processKey(65))
        let languageSwitchProxy = TextViewProxy()
        languageSwitchProxy.setMarkedText("A", selectedRange: NSRange(location: 1, length: 0))
        MarkedTextWriter.finishComposition(from: engine, replacingMarkedText: true, to: languageSwitchProxy)
        engine.setAsciiMode(true)
        #expect(languageSwitchProxy.insertions == ["A"])
        #expect(engine.preedit.isEmpty)
        #expect(engine.pollCommit() == nil)
        engine.setAsciiMode(false)

        for locked in [false, true] {
            for language in [InputLanguage.chinese, .english] {
                for first in ["a", "1", "！"] {
                    let model = KeyboardSessionModel()
                    model.inputLanguage = language
                    _ = model.handle(.shift)
                    if locked { _ = model.handle(.shift) }
                    let proxy = TextViewProxy()
                    proxy.keepsCursorAtMarkedStart = true
                    var expected = ""
                    for character in [first, "2", "？", "b", "👩🏽‍💻"] {
                        _ = model.handle(character == "a" || character == "b" ? .letters : .numbers)
                        if character == "b" { model.shiftState = .lowercase }
                        let command = try #require(model.handle(.character(character), rimeContext: engine))
                        guard case .literalComposition(let text) = command else {
                            Issue.record("字符提前上屏: \(command)")
                            continue
                        }
                        expected += text
                        #expect(engine.appendLiteralInput(text))
                        #expect(engine.preedit == expected)
                        #expect(engine.candidates == [expected])
                        #expect(engine.pollCommit() == nil)
                        proxy.setMarkedText(expected, selectedRange: NSRange(location: expected.utf16.count, length: 0))
                        #expect(proxy.insertions.isEmpty)
                    }
                    let session = engine.session
                    engine.recreateSession()
                    #expect(engine.session == session)
                    #expect(engine.preedit == expected)
                    #expect(engine.processKey(XK_BackSpace))
                    expected.removeLast()
                    #expect(engine.preedit == expected)
                    if first == "a" {
                        #expect(model.handle(.space, rimeContext: engine) == .space(language))
                        #expect(engine.processKey(XK_space))
                    } else if first == "1" {
                        #expect(engine.processKey(XK_Return))
                    } else {
                        engine.selectCandidate(at: 0)
                    }
                    let commit = try #require(engine.pollCommit())
                    #expect(commit == expected)
                    MarkedTextWriter.commit(commit, replacingMarkedText: true, to: proxy)
                    #expect(proxy.textView.text == expected)
                    #expect(proxy.insertions == [expected])
                    #expect(proxy.textView.markedTextRange == nil)
                    #expect(engine.preedit.isEmpty)
                    #expect(!engine.isLiteralComposition)
                    #expect(engine.pollCommit() == nil)
                }
            }
        }
        let automaticEnglish = KeyboardSessionModel()
        _ = automaticEnglish.handle(.toggleLanguage)
        #expect(automaticEnglish.handle(.character("a"), rimeContext: engine) == .rimeCharacter("A"))
        let lockedModel = KeyboardSessionModel()
        _ = lockedModel.handle(.shift)
        _ = lockedModel.handle(.shift)
        #expect(lockedModel.handle(.character("a"), rimeContext: engine) == .literalComposition("A"))
        #expect(engine.appendLiteralInput("A"))
        #expect(engine.commitComposition())
        #expect(engine.pollCommit() == "A")
        #expect(lockedModel.handle(.character("b"), rimeContext: engine) == .literalComposition("B"))
        #expect(engine.appendLiteralInput("B"))
        engine.reset()
        #expect(engine.processKey(65))
        #expect(engine.appendLiteralInput("！"))
        #expect(engine.preedit == "A！")
        engine.reset()
        #expect(engine.appendLiteralInput("A"))
        #expect(engine.processKey(XK_BackSpace))
        #expect(engine.preedit.isEmpty)
        #expect(!engine.isLiteralComposition)
        #expect(engine.appendLiteralInput("B"))
        engine.reset()
        #expect(!engine.isLiteralComposition)
        #expect(!engine.hasActiveComposition)
        #expect(engine.preedit.isEmpty)
        #expect(engine.pollCommit() == nil)

        #expect(engine.rimeAPI.find_module!("levers") != nil)
        engine.destroySession()
        for task in ["installation_update", "backup_config_files", "user_dict_sync"] {
            #expect(engine.rimeAPI.run_task!(task))
        }
    }
}
