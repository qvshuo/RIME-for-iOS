import SwiftUI
import UIKit
import RimeEngine

public struct KeyboardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let rimeContext: RimeContext
    let session: KeyboardSessionModel
    let onCommand: (InputCommand) -> Void

    private var resolvedTheme: Theme {
        colorScheme == .dark ? .dark : .light
    }

    public init(
        rimeContext: RimeContext,
        session: KeyboardSessionModel,
        onCommand: @escaping (InputCommand) -> Void
    ) {
        self.rimeContext = rimeContext
        self.session = session
        self.onCommand = onCommand
    }

    public var body: some View {
        let theme = resolvedTheme
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    if session.candidatesExpanded {
                        ExpandedCandidateGrid(
                            rimeContext: rimeContext,
                            theme: theme,
                            totalWidth: geometry.size.width,
                            onCollapse: { session.candidatesExpanded = false },
                            onSelect: selectAndCollapse
                        )
                        .transition(.opacity)
                    } else {
                        CandidatePanel(
                            candidates: rimeContext.candidates,
                            highlightedIndex: rimeContext.highlightedCandidateIndex,
                            theme: theme,
                            onExpand: {
                                rimeContext.loadExpandedCandidates()
                                session.candidatesExpanded = true
                            },
                            onSelect: selectAndCollapse
                        )
                        .disabled(session.isMaintenanceActive)
                        keyArea(theme: theme, in: geometry.size.width)
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: session.candidatesExpanded)
        }
        .frame(height: theme.totalHeight)
        .frame(maxWidth: .infinity)
        .onAppear {
            KeyboardFeedback.prepare()
        }
    }

    private func selectAndCollapse(_ index: Int) {
        guard !session.isMaintenanceActive else { return }
        session.candidatesExpanded = false
        onCommand(.selectCandidate(index))
    }

    private func keyArea(theme: Theme, in totalWidth: CGFloat) -> some View {
        let rows = session.currentRows
        return VStack(spacing: theme.rowSpacing) {
            ForEach(rows.indices, id: \.self) { index in
                KeyboardRowView(
                    row: rows[index],
                    rowIndex: index,
                    theme: theme,
                    totalWidth: totalWidth,
                    shiftState: session.shiftState,
                    rimeContext: rimeContext,
                    session: session,
                    onAction: handleAction
                )
            }
        }
        .padding(
            EdgeInsets(
                top: 0,
                leading: theme.keyboardPadding.leading,
                bottom: theme.keyboardPadding.bottom,
                trailing: theme.keyboardPadding.trailing
            )
        )
    }

    private func handleAction(_ action: KeyCapAction) {
        guard !session.isMaintenanceActive else { return }
        if let command = session.handle(action, rimeContext: rimeContext) {
            onCommand(command)
        }
    }
}

private struct KeyboardRowView: View {
    let row: RowDescriptor
    let rowIndex: Int
    let theme: Theme
    let totalWidth: CGFloat
    let shiftState: ShiftState
    let rimeContext: RimeContext
    let session: KeyboardSessionModel
    let onAction: (KeyCapAction) -> Void

    var body: some View {
        let hasReturn = row.keys.contains(where: \.action.isReturn)
        let hasPreedit = hasReturn && rimeContext.hasPreedit
        let highlightReturn = hasReturn && !hasPreedit && session.hasInputText
        let effectiveReturnLabel = hasReturn
            ? KeyboardSessionModel.effectiveReturnLabel(hasPreedit: hasPreedit, hostLabel: session.returnKeyLabel)
            : nil

        let layout = session.rowLayout(
            for: row,
            at: rowIndex,
            totalWidth: totalWidth,
            theme: theme,
            effectiveReturnLabel: effectiveReturnLabel
        )

        return HStack(spacing: 0) {
            ForEach(row.keys.indices, id: \.self) { index in
                if index > 0 {
                    Spacer().frame(width: layout.gaps[index - 1])
                }
                Key(
                    descriptor: effectiveDescriptor(
                        for: row.keys[index],
                        hasReturn: hasReturn,
                        effectiveReturnLabel: effectiveReturnLabel,
                        highlightReturn: highlightReturn
                    ),
                    theme: theme,
                    shiftState: shiftState,
                    edge: keyEdge(at: index, count: row.keys.count, sideInset: layout.sideInset),
                    action: onAction
                )
                .frame(width: layout.widths[index], height: theme.keyHeight)
            }
        }
        .padding(.horizontal, layout.sideInset)
        .transaction { $0.animation = nil }
    }

    private func keyEdge(at index: Int, count: Int, sideInset: CGFloat) -> KeyEdge {
        guard sideInset == 0, count == 10 else { return .middle }
        if index == 0 { return .leading }
        if index == count - 1 { return .trailing }
        return .middle
    }

    private func effectiveDescriptor(
        for key: KeyDescriptor,
        hasReturn: Bool,
        effectiveReturnLabel: String?,
        highlightReturn: Bool
    ) -> KeyDescriptor {
        guard hasReturn, key.action.isReturn else { return key }
        return key.with(label: effectiveReturnLabel ?? key.label, style: highlightReturn ? .confirm : key.style)
    }
}

private struct ExpandedCandidateGrid: View {
    let rimeContext: RimeContext
    let theme: Theme
    let totalWidth: CGFloat
    let onCollapse: () -> Void
    let onSelect: (Int) -> Void

    var body: some View {
        grid
            .onChange(of: rimeContext.candidates.isEmpty) { _, empty in
                if empty { onCollapse() }
            }
    }

    private var grid: some View {
        let barHeight = theme.candidateBarHeight + theme.keyboardPadding.top
        let gridPadding = theme.keyboardPadding.leading
        let trailingInset: CGFloat = 4
        let chevronWidth = theme.chevronWidth
        let list = rimeContext.candidates
        let innerWidth = max(0, totalWidth - chevronWidth - gridPadding - trailingInset)
        let metrics = CandidateGridLayout.measure(
            candidateTexts: list,
            highlightedIndex: rimeContext.highlightedCandidateIndex,
            in: innerWidth,
            font: UIFont.systemFont(ofSize: theme.candidateCellFontSize),
            barHeight: barHeight,
            selectionHeight: theme.candidateSelectionHeight,
            cellHeight: theme.candidateCellHeight
        )

        let highlighted = rimeContext.highlightedCandidateIndex
        return HStack(alignment: .top, spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    ForEach(metrics.rows.indices, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(metrics.rowStarts[row]..<metrics.rowStarts[row + 1], id: \.self) { index in
                                CandidateCellView(
                                    text: list[index],
                                    isHighlighted: index == highlighted,
                                    theme: theme,
                                    action: { onSelect(index) }
                                )
                                .frame(minWidth: metrics.minCellWidth, alignment: .leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.leading, gridPadding)
                .padding(.trailing, trailingInset)
                .padding(.bottom, gridPadding)
                .padding(.top, metrics.topInset)
            }
            .scrollEdgeEffectHidden(true, for: .all)

            CandidateChevronButton(
                isExpanded: true,
                height: barHeight,
                theme: theme,
                action: onCollapse
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
