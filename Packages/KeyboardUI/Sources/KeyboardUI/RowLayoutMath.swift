import Foundation
import UIKit

@MainActor
enum ReturnLabelWidth {
    private static var cache: [String: CGFloat] = [:]

    static func measure(_ label: String, fontSize: CGFloat) -> CGFloat {
        let key = "\(fontSize)|\(label)"
        if let width = cache[key] { return width }
        let width = (label as NSString)
            .size(withAttributes: [.font: UIFont.systemFont(ofSize: fontSize)]).width + 12
        cache[key] = width
        return width
    }
}

struct RowLayout: Equatable {
    let widths: [CGFloat]
    let gaps: [CGFloat]
    let sideInset: CGFloat
}

enum RowLayoutMath {
    static func layout(
        keys: [KeyDescriptor],
        totalWidth: CGFloat,
        sideInset: CGFloat = 0,
        keyboardLeading: CGFloat = 7,
        keyboardTrailing: CGFloat = 7,
        keySpacing: CGFloat = 6,
        keyHeight: CGFloat = 45,
        minSpaceWidth: CGFloat = 90,
        returnLabelWidth: CGFloat = 0
    ) -> RowLayout {
        let gridWidth = totalWidth - keyboardLeading - keyboardTrailing
        let letter = max(0, (gridWidth - 9 * keySpacing) / 10)

        if keys.contains(where: \.action.isSpace) {
            return bottomRow(
                keys: keys, gridWidth: gridWidth, sideInset: sideInset,
                keySpacing: keySpacing, keyHeight: keyHeight,
                minSpaceWidth: minSpaceWidth, returnLabelWidth: returnLabelWidth
            )
        }
        if keys.contains(where: \.action.isShift) {
            return shiftRow(keys: keys, gridWidth: gridWidth, letter: letter, square: keyHeight, keySpacing: keySpacing)
        }
        if keys.contains(where: \.action.isToggle), keys.contains(where: \.action.isBackspace) {
            return toggleRow(keys: keys, gridWidth: gridWidth, square: keyHeight, keySpacing: keySpacing)
        }
        if keys.allSatisfy(\.action.isCharacter) {
            return letterRow(keys: keys, letter: letter, keySpacing: keySpacing, sideInset: sideInset)
        }
        return weightedRow(keys: keys, gridWidth: gridWidth, sideInset: sideInset, keySpacing: keySpacing)
    }

    private static func bottomRow(
        keys: [KeyDescriptor], gridWidth: CGFloat, sideInset: CGFloat,
        keySpacing: CGFloat, keyHeight: CGFloat, minSpaceWidth: CGFloat, returnLabelWidth: CGFloat
    ) -> RowLayout {
        guard let spaceIndex = keys.firstIndex(where: \.action.isSpace),
              let returnIndex = keys.firstIndex(where: \.action.isReturn),
              spaceIndex != returnIndex else {
            return weightedRow(keys: keys, gridWidth: gridWidth, sideInset: sideInset, keySpacing: keySpacing)
        }

        var otherFixed: CGFloat = 0
        for i in keys.indices where i != spaceIndex && i != returnIndex {
            guard let fixed = keys[i].fixedWidth else {
                return weightedRow(keys: keys, gridWidth: gridWidth, sideInset: sideInset, keySpacing: keySpacing)
            }
            otherFixed += fixed
        }

        let spacingTotal = CGFloat(keys.count - 1) * keySpacing
        let returnMin = keys[returnIndex].fixedWidth ?? keyHeight * 1.5
        let maxReturn = max(0, gridWidth - spacingTotal - otherFixed - minSpaceWidth)
        let returnWidth = min(max(returnMin, returnLabelWidth), maxReturn)
        let spaceWidth = max(0, gridWidth - spacingTotal - otherFixed - returnWidth)

        let widths = keys.indices.map { i -> CGFloat in
            if i == spaceIndex { return spaceWidth }
            if i == returnIndex { return returnWidth }
            return keys[i].fixedWidth ?? 0
        }
        return RowLayout(widths: widths, gaps: Array(repeating: keySpacing, count: max(0, keys.count - 1)), sideInset: sideInset)
    }

    private static func shiftRow(
        keys: [KeyDescriptor], gridWidth: CGFloat, letter: CGFloat, square: CGFloat, keySpacing: CGFloat
    ) -> RowLayout {
        guard let shiftIndex = keys.firstIndex(where: \.action.isShift),
              let backspaceIndex = keys.firstIndex(where: \.action.isBackspace),
              shiftIndex == 0, backspaceIndex == keys.count - 1, shiftIndex != backspaceIndex else {
            return weightedRow(keys: keys, gridWidth: gridWidth, sideInset: 0, keySpacing: keySpacing)
        }
        let middleCount = keys.count - 2
        let shiftWidth = keys[shiftIndex].fixedWidth ?? square
        let backspaceWidth = keys[backspaceIndex].fixedWidth ?? square
        let letterGaps = CGFloat(max(0, middleCount - 1)) * keySpacing
        let gap = max(0, (gridWidth - shiftWidth - backspaceWidth - CGFloat(middleCount) * letter - letterGaps) / 2)
        var widths = [CGFloat](repeating: letter, count: keys.count)
        widths[shiftIndex] = shiftWidth
        widths[backspaceIndex] = backspaceWidth
        var gaps = [CGFloat](repeating: keySpacing, count: max(0, keys.count - 1))
        gaps[shiftIndex] = gap
        if backspaceIndex - 1 >= 0 { gaps[backspaceIndex - 1] = gap }
        return RowLayout(widths: widths, gaps: gaps, sideInset: 0)
    }

    private static func toggleRow(
        keys: [KeyDescriptor], gridWidth: CGFloat, square: CGFloat, keySpacing: CGFloat
    ) -> RowLayout {
        let specials = keys.indices.filter { keys[$0].action.isToggle || keys[$0].action.isBackspace }
        guard specials.count == 2 else {
            return weightedRow(keys: keys, gridWidth: gridWidth, sideInset: 0, keySpacing: keySpacing)
        }
        var widths = [CGFloat](repeating: 0, count: keys.count)
        var fixedSum: CGFloat = 0
        for i in specials {
            let fixed = keys[i].fixedWidth ?? square
            widths[i] = fixed
            fixedSum += fixed
        }
        let middleCount = keys.count - specials.count
        let middleWidth = middleCount > 0
            ? max(0, (gridWidth - fixedSum - CGFloat(keys.count - 1) * keySpacing) / CGFloat(middleCount))
            : 0
        for i in keys.indices where !specials.contains(i) {
            widths[i] = middleWidth
        }
        return RowLayout(widths: widths, gaps: Array(repeating: keySpacing, count: max(0, keys.count - 1)), sideInset: 0)
    }

    private static func letterRow(
        keys: [KeyDescriptor], letter: CGFloat, keySpacing: CGFloat, sideInset: CGFloat
    ) -> RowLayout {
        let padding = switch keys.count {
        case 10: CGFloat(0)
        case 9: (letter + keySpacing) / 2
        default: sideInset
        }
        return RowLayout(
            widths: Array(repeating: letter, count: keys.count),
            gaps: Array(repeating: keySpacing, count: max(0, keys.count - 1)),
            sideInset: padding
        )
    }

    private static func weightedRow(
        keys: [KeyDescriptor], gridWidth: CGFloat, sideInset: CGFloat, keySpacing: CGFloat
    ) -> RowLayout {
        let keyUnit = max(0, gridWidth - sideInset * 2 - CGFloat(keys.count - 1) * keySpacing)
        let totalWeight = keys.reduce(0) { $0 + $1.width }
        let widths: [CGFloat]
        if totalWeight > 0 {
            widths = keys.map { keyUnit * $0.width / totalWeight }
        } else {
            let equalWidth = keys.isEmpty ? 0 : keyUnit / CGFloat(keys.count)
            widths = Array(repeating: equalWidth, count: keys.count)
        }
        return RowLayout(widths: widths, gaps: Array(repeating: keySpacing, count: max(0, keys.count - 1)), sideInset: sideInset)
    }
}
