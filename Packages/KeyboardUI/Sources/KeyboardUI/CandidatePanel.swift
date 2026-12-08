import SwiftUI

struct CandidatePanel: View {
    let candidates: [String]
    let highlightedIndex: Int
    let theme: Theme
    let onExpand: () -> Void
    let onSelect: (Int) -> Void

    private var barHeight: CGFloat {
        theme.candidateBarHeight + theme.keyboardPadding.top
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(candidates.indices, id: \.self) { index in
                        CandidateCellView(
                            text: candidates[index],
                            isHighlighted: index == highlightedIndex,
                            theme: theme,
                            action: { onSelect(index) }
                        )
                        .frame(height: barHeight, alignment: .center)
                    }
                }
                .padding(.leading, theme.keyboardPadding.leading)
                .padding(.trailing, 4)
                .frame(height: barHeight)
            }
            .scrollEdgeEffectHidden(true, for: .all)

            if !candidates.isEmpty {
                CandidateChevronButton(isExpanded: false, height: barHeight, theme: theme, action: onExpand)
            }
        }
        .frame(height: barHeight)
    }
}

struct CandidateCellView: View {
    let text: String
    let isHighlighted: Bool
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(theme.candidateFont)
                .foregroundStyle(.primary)
                .padding(.horizontal, isHighlighted ? theme.candidateSelectionHPadding : Theme.candidateHorizontalPadding)
                .frame(height: isHighlighted ? theme.candidateSelectionHeight : theme.candidateCellHeight)
                .background {
                    if isHighlighted {
                        RoundedRectangle(cornerRadius: theme.candidateSelectionCornerRadius, style: .continuous)
                            .fill(theme.candidateSelectionFill)
                    }
                }
        }
        .buttonStyle(CandidateFeedbackButtonStyle())
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .accessibilityLabel(text)
        .accessibilityHint("上屏")
    }
}

struct CandidateChevronButton: View {
    let isExpanded: Bool
    let height: CGFloat
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: theme.chevronIconFontSize, weight: .regular))
                .foregroundStyle(theme.keyForeground)
                .frame(width: theme.chevronWidth, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(theme.candidateDivider)
                .frame(width: 0.5, height: theme.candidateDividerHeight)
        }
        .accessibilityLabel(isExpanded ? "收起候选" : "展开候选")
    }
}

struct CandidateFeedbackButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed {
                    KeyboardFeedback.play()
                }
            }
    }
}
