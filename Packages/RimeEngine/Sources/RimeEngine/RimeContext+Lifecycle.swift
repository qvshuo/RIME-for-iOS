import Foundation
@preconcurrency import RimeEngineC

extension RimeContext {
    @MainActor
    public func start() async {
        if let startup {
            await startup.value
            return
        }
        if lock.withLock({ isReady }) {
            createSessionIfNeeded()
            return
        }
        let startup = Task {
            await initializeEngine()
            self.startup = nil
        }
        self.startup = startup
        await startup.value
    }

    @MainActor
    private func initializeEngine() async {
        redirectStderrToLogFile()
        let started = ContinuousClock.now
        log("引擎初始化开始")

        do {
            try await Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                try self.lock.withLock {
                    try self.prepareUserDirectory()
                    try self.initializeFromDisk()
                    self.isReady = true
                }
            }.value
            createSessionIfNeeded()
            log("引擎初始化完成，耗时 \(started.duration(to: .now))")
        } catch {
            log("引擎初始化失败：\(error.localizedDescription)")
        }
    }

    func prepareUserDirectory() throws {
        try FileManager.default.createDirectory(at: RimePaths.userDataDirectory, withIntermediateDirectories: true)
        try ensureInstallationInfo()
    }

    private func initializeFromDisk() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isReady else { return }
        guard let sharedDir = RimePaths.sharedSupportDirectory else {
            log("引擎数据目录不可用：预编译资源=false")
            throw RimeError.missingDictionary
        }
        let shared = sharedDir.path
        let user = RimePaths.userDataDirectory.path
        let prebuilt = sharedDir.appendingPathComponent("build", isDirectory: true).path

        log("加载预编译资源")
        withTraits(shared: shared, user: user, prebuilt: prebuilt) { traits in
            if !isSetup {
                rimeAPI.setup!(&traits)
                isSetup = true
            }
            rimeAPI.initialize!(&traits)
            rimeAPI.deployer_initialize!(&traits)
        }

        log("librime 和同步模块已初始化")
    }

    private func withTraits(shared: String, user: String, prebuilt: String, body: (inout RimeTraits) -> Void) {
        shared.withCString { sharedPtr in
            user.withCString { userPtr in
                prebuilt.withCString { prebuiltPtr in
                    "".withCString { emptyPtr in
                        "RIME for iOS".withCString { distNamePtr in
                            "rime-ios".withCString { distCodePtr in
                                "rime.ios".withCString { appNamePtr in
                                    var traits = RimeTraits()
                                    rimeStructInit(&traits)
                                    traits.shared_data_dir = sharedPtr
                                    traits.user_data_dir = userPtr
                                    traits.prebuilt_data_dir = prebuiltPtr
                                    traits.min_log_level = 1
                                    traits.log_dir = emptyPtr
                                    traits.distribution_name = distNamePtr
                                    traits.distribution_code_name = distCodePtr
                                    traits.app_name = appNamePtr
                                    body(&traits)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @MainActor
    public func activeDictionaryCommit() async -> String? {
        guard RimePaths.sharedSupportDirectory != nil else { return nil }
        await start()
        return lock.withLock {
            currentSessionUsesLunaPinyin ? RimePaths.dictionaryCommit(at: RimePaths.dictionaryDirectory) : nil
        }
    }

    private var currentSessionUsesLunaPinyin: Bool {
        guard isReady, session != 0 else { return false }
        var schema = [CChar](repeating: 0, count: 64)
        return schema.withUnsafeMutableBufferPointer {
            rimeAPI.get_current_schema!(session, $0.baseAddress, $0.count) && stringOrNil($0.baseAddress) == "luna_pinyin"
        }
    }

    @MainActor
    public func installDictionary(from staging: URL) async throws {
        if let startup { await startup.value }
        try await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            try self.lock.withLock {
                guard !self.hasActiveCompositionUnlocked else {
                    try? FileManager.default.removeItem(at: staging)
                    throw RimeError.dictionaryInUse
                }
                do {
                    try Task.checkCancellation()
                    if !self.isSetup {
                        self.redirectStderrToLogFile()
                        try self.prepareUserDirectory()
                    }
                } catch {
                    try? FileManager.default.removeItem(at: staging)
                    throw error
                }
                self.stopForDictionaryReplacement()
                do {
                    try DictionaryReplacement.install(from: staging, to: RimePaths.dictionaryDirectory) {
                        try self.initializeFromDisk()
                        self.isReady = true
                        self.createSessionIfNeeded()
                        guard self.currentSessionUsesLunaPinyin else {
                            self.stopForDictionaryReplacement()
                            throw RimeError.dictionaryLoadFailed
                        }
                    }
                } catch {
                    if !self.isReady, RimePaths.sharedSupportDirectory != nil {
                        if (try? self.initializeFromDisk()) != nil {
                            self.isReady = true
                            self.createSessionIfNeeded()
                        }
                    }
                    throw error
                }
            }
        }.value
    }

    private func stopForDictionaryReplacement() {
        guard isReady else { return }
        destroySession()
        rimeAPI.finalize!()
        isReady = false
    }

    func createSessionIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard isReady else { return }
        if session == 0 {
            createSession()
        } else if !rimeAPI.find_session!(session) {
            log("stale session detected, recreating")
            destroySession()
            createSession()
        }
    }

    private func createSession() {
        session = rimeAPI.create_session!()
        log(session == 0 ? "输入会话创建失败" : "输入会话已创建")
        selectDefaultSchema()
    }

    private func selectDefaultSchema() {
        guard session != 0 else { return }
        let schemas = readSchemaList()

        let preferred = "luna_pinyin"
        let schema = schemas.contains(preferred) ? preferred : schemas.first
        if let schema, rimeAPI.select_schema!(session, schema) {
            log("已选用方案：\(schema)")
        } else {
            log("输入方案选择失败，可用方案数：\(schemas.count)")
        }

        rimeAPI.set_option!(session, "ascii_mode", pendingAsciiMode)
    }

    public func destroySession() {
        lock.lock()
        defer { lock.unlock() }
        literalComposition = nil
        commitText = ""
        setContext(candidates: [], preedit: "", highlighted: 0)
        guard session != 0 else { return }
        _ = rimeAPI.destroy_session!(session)
        session = 0
        log("session destroyed")
    }

    public func recreateSession() {
        lock.lock()
        defer { lock.unlock() }
        guard isReady, !hasActiveCompositionUnlocked else { return }
        destroySession()
        createSessionIfNeeded()
    }
}
