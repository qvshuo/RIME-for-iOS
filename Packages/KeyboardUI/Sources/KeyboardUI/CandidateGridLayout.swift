import Foundation
import UIKit
import Synchronization

enum CandidateGridLayout {
    private struct WidthKey: Hashable {
        let fontName: String
        let size: CGFloat
        let text: String
    }

    private static let widthCache = Mutex<[WidthKey: CGFloat]>([:])
    private static let widthCacheLimit = 512

    static func rowCounts(
        candidateTexts: [String],
        in width: CGFloat,
        minCellWidth: CGFloat,
        font: UIFont
    ) -> [Int] {
        var rows: [Int] = []
        var currentCount = 0
        var currentWidth: CGFloat = 0
        let fontName = font.fontDescriptor.postscriptName
        let fontSize = font.pointSize
        let attributes: [NSAttributedString.Key: Any] = [.font: font]

        widthCache.withLock { cache in
            if cache.count >= widthCacheLimit {
                cache.removeAll(keepingCapacity: true)
            }
            for text in candidateTexts {
                let key = WidthKey(fontName: fontName, size: fontSize, text: text)
                let textWidth: CGFloat
                if let cached = cache[key] {
                    textWidth = cached
                } else {
                    let measured = (text as NSString).size(withAttributes: attributes).width
                    cache[key] = measured
                    textWidth = measured
                }
                let itemWidth = max(textWidth + 2 * Theme.candidateHorizontalPadding, minCellWidth)
                if currentWidth + itemWidth <= width + 0.5 {
                    currentWidth += itemWidth
                    currentCount += 1
                } else {
                    if currentCount > 0 {
                        rows.append(currentCount)
                    }
                    currentCount = 1
                    currentWidth = itemWidth
                }
            }
        }
        if currentCount > 0 {
            rows.append(currentCount)
        }
        return rows
    }

    static func rowStartIndices(for rows: [Int]) -> [Int] {
        rows.reduce(into: [0]) { starts, count in
            starts.append(starts[starts.count - 1] + count)
        }
    }

    struct Metrics {
        let rows: [Int]
        let rowStarts: [Int]
        let topInset: CGFloat
        let minCellWidth: CGFloat
    }

    static func measure(
        candidateTexts: [String],
        highlightedIndex: Int,
        in innerWidth: CGFloat,
        font: UIFont,
        barHeight: CGFloat,
        selectionHeight: CGFloat,
        cellHeight: CGFloat
    ) -> Metrics {
        let minCellWidth = max(0, (innerWidth - 1) / 6)
        let rows = rowCounts(
            candidateTexts: candidateTexts,
            in: innerWidth,
            minCellWidth: minCellWidth,
            font: font
        )
        let rowStarts = rowStartIndices(for: rows)
        let row0Count = rows.first ?? 0
        let row0Height = (highlightedIndex >= 0 && highlightedIndex < row0Count) ? selectionHeight : cellHeight
        let topInset = max(0, barHeight / 2 - row0Height / 2)
        return Metrics(
            rows: rows,
            rowStarts: rowStarts,
            topInset: topInset,
            minCellWidth: minCellWidth
        )
    }
}
