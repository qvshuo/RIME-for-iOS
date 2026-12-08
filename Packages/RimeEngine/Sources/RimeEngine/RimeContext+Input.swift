import Foundation
@preconcurrency import RimeEngineC

extension RimeContext {
    public var isLiteralComposition: Bool {
        lock.withLock { literalComposition != nil }
    }

    public var hasActiveComposition: Bool {
        lock.withLock { hasActiveCompositionUnlocked }
    }

    var hasActiveCompositionUnlocked: Bool {
        if !commitText.isEmpty || literalComposition != nil { return true }
        guard isReady, session != 0 else { return false }
        return (rimeAPI.get_input!(session)?.pointee ?? 0) != 0
    }

    @discardableResult
    public func appendLiteralInput(_ text: String) -> Bool {
        lock.withLock {
            guard isReady else { return false }
            createSessionIfNeeded()
            guard session != 0 else { return false }
            let composition = literalComposition ?? stringOrNil(rimeAPI.get_input!(session)) ?? ""
            if literalComposition == nil { rimeAPI.clear_composition!(session) }
            literalComposition = composition + text
            refreshContext()
            return true
        }
    }

    private func commitLiteralComposition() -> Bool {
        guard let text = literalComposition else { return false }
        literalComposition = nil
        commitText = text
        setContext(candidates: [], preedit: "", highlighted: 0)
        return !text.isEmpty
    }

    @discardableResult
    public func processKey(_ keyCode: Int32, modifier: Int32 = 0) -> Bool {
        lock.withLock {
            guard isReady else { return false }
            createSessionIfNeeded()
            guard session != 0 else { return false }

            if var text = literalComposition {
                switch keyCode {
                case XK_BackSpace:
                    if !text.isEmpty { text.removeLast() }
                    literalComposition = text.isEmpty ? nil : text
                    refreshContext()
                    return true
                case XK_Return, XK_space:
                    return commitLiteralComposition()
                default:
                    return false
                }
            }
            let handled = rimeAPI.process_key!(session, keyCode, modifier)
            if handled {
                refreshContext(verifySession: false)
            }
            return handled
        }
    }

    @discardableResult
    public func commitComposition() -> Bool {
        lock.withLock {
            guard isReady, session != 0, rimeAPI.find_session!(session) else { return false }
            if literalComposition != nil { return commitLiteralComposition() }
            let committed = rimeAPI.commit_composition!(session)
            refreshContext()
            return committed
        }
    }

    public func loadExpandedCandidates() {
        lock.withLock {
            guard isReady, session != 0, rimeAPI.find_session!(session) else { return }
            refreshContext(loadAll: true)
        }
    }

    public func selectCandidate(at index: Int) {
        lock.withLock {
            guard isReady, session != 0 else { return }
            if literalComposition != nil {
                if index == 0 { _ = commitLiteralComposition() }
                return
            }
            if !rimeAPI.select_candidate!(session, max(0, index)) {
                log("selectCandidate(\(index)) failed")
            }
            refreshContext()
        }
    }

    public func reset() {
        lock.withLock {
            guard isReady, session != 0 else { return }
            literalComposition = nil
            rimeAPI.clear_composition!(session)
            commitText = ""
            refreshContext()
        }
    }

    func readSchemaList() -> [String] {
        lock.withLock {
            guard isReady else { return [] }
            var list = RimeSchemaList()
            memset(&list, 0, MemoryLayout<RimeSchemaList>.size)
            guard rimeAPI.get_schema_list!(&list) else { return [] }
            var result: [String] = []
            if let items = list.list {
                for i in 0..<list.size {
                    result.append(stringOrNil(items[i].schema_id) ?? "")
                }
            }
            rimeAPI.free_schema_list!(&list)
            return result
        }
    }

    public func setAsciiMode(_ value: Bool) {
        lock.withLock {
            pendingAsciiMode = value
            guard isReady, session != 0 else { return }
            rimeAPI.set_option!(session, "ascii_mode", value)
            refreshContext()
        }
    }

    public func pollCommit() -> String? {
        lock.withLock {
            let text = commitText
            commitText = ""
            return text.isEmpty ? nil : text
        }
    }

    func refreshContext(loadAll: Bool = false, verifySession: Bool = true) {
        if let text = literalComposition {
            setContext(candidates: text.isEmpty ? [] : [text], preedit: text, highlighted: 0)
            return
        }
        guard isReady, session != 0, (!verifySession || rimeAPI.find_session!(session)) else {
            setContext(candidates: [], preedit: "", highlighted: 0)
            return
        }

        var commit = RimeCommit()
        rimeStructInit(&commit)
        if rimeAPI.get_commit!(session, &commit), let text = stringOrNil(commit.text), !text.isEmpty {
            commitText = text
            _ = rimeAPI.free_commit!(&commit)
            rimeAPI.clear_composition!(session)
            setContext(candidates: [], preedit: "", highlighted: 0)
            return
        }
        _ = rimeAPI.free_commit!(&commit)

        var ctx = RimeContext_stdbool()
        rimeStructInit(&ctx)
        guard rimeAPI.get_context!(session, &ctx) else {
            setContext(candidates: [], preedit: "", highlighted: 0)
            return
        }

        let preeditText = stringOrNil(ctx.composition.preedit) ?? ""
        let highlighted = Int(ctx.menu.highlighted_candidate_index)

        var batch: [String] = []
        if let list = ctx.menu.candidates {
            let count = Int(ctx.menu.num_candidates)
            batch.reserveCapacity(count)
            for i in 0..<count {
                batch.append(stringOrNil(list[i].text) ?? "")
            }
        }
        _ = rimeAPI.free_context!(&ctx)

        if loadAll, batch.count < candidateBatchSize, session != 0 {
            batch.append(contentsOf: candidateList(from: batch.count, count: candidateBatchSize - batch.count))
        }
        setContext(candidates: batch, preedit: preeditText, highlighted: highlighted)
    }

    func setContext(candidates: [String], preedit: String, highlighted: Int) {
        let revision = contextRevision.withLock { $0 &+= 1; return $0 }
        let action = {
            guard self.contextRevision.withLock({ $0 == revision }) else { return }
            if self.candidates != candidates { self.candidates = candidates }
            if self.preedit != preedit {
                self.preedit = preedit
                let hasPreedit = !preedit.isEmpty
                if self.hasPreedit != hasPreedit { self.hasPreedit = hasPreedit }
            }
            if self.highlightedCandidateIndex != highlighted { self.highlightedCandidateIndex = highlighted }
        }
        if Thread.isMainThread {
            action()
        } else {
            DispatchQueue.main.async {
                action()
            }
        }
    }

    private func candidateList(from index: Int, count: Int) -> [String] {
        guard count > 0, session != 0 else { return [] }
        var iterator = RimeCandidateListIterator(ptr: nil, index: 0,
                                                 candidate: RimeCandidate(text: nil, comment: nil, reserved: nil))
        guard rimeAPI.candidate_list_from_index!(session, &iterator, Int32(index)) else { return [] }

        var result: [String] = []
        let maxIndex = index + count
        while rimeAPI.candidate_list_next!(&iterator) {
            if iterator.index >= Int32(maxIndex) { break }
            result.append(stringOrNil(iterator.candidate.text) ?? "")
        }
        rimeAPI.candidate_list_end!(&iterator)
        return result
    }
}
