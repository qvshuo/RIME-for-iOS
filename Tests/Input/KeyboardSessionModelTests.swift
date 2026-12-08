import Testing
import UIKit
@testable import KeyboardUI

@MainActor
struct KeyboardSessionModelTests {
    @Test("布局切换只消耗数字/符号页的一次大写")
    func layoutSwitches() {
        for (action, expected) in [(KeyCapAction.numbers, KeyboardLayout.numbers), (.symbols, .symbols), (.letters, .qwerty)] {
            let model = KeyboardSessionModel()
            model.shiftState = .uppercaseOnce
            #expect(model.handle(action) == nil)
            #expect(model.currentLayout == expected)
            #expect(model.shiftState == (action == .letters ? .uppercaseOnce : .lowercase))
        }
    }

    @Test("字母消耗一次大写，锁定保留；编辑草稿不启动组合")
    func characterCase() {
        for state in [ShiftState.uppercaseOnce, .uppercaseLocked] {
            let model = KeyboardSessionModel()
            model.shiftState = state
            #expect(model.handle(.character("a")) == .rimeCharacter("A"))
            #expect(model.shiftState == (state == .uppercaseLocked ? .uppercaseLocked : .lowercase))
        }
    }

    @Test("符号输入消耗一次大写，句末符号返回字母页")
    func symbolRouting() {
        for symbol in ["。", "←"] {
            let model = KeyboardSessionModel()
            model.currentLayout = .symbols
            model.shiftState = .uppercaseOnce
            #expect(model.handle(.character(symbol)) == .directText(symbol))
            #expect(model.shiftState == .lowercase)
            #expect(model.currentLayout == (symbol == "。" ? .qwerty : .symbols))
        }
    }

    @Test("所有布局的空格按语言透传，空格和退格保留一次大写")
    func nonCharacterRouting() {
        let model = KeyboardSessionModel()
        for language in [InputLanguage.chinese, .english] {
            model.inputLanguage = language
            for layout in KeyboardLayout.allCases {
                model.currentLayout = layout
                model.shiftState = .uppercaseOnce
                #expect(model.handle(.space) == .space(language))
                #expect(model.shiftState == .uppercaseOnce)
                #expect(model.handle(.backspace) == .backspace)
                #expect(model.shiftState == .uppercaseOnce)
            }
        }
    }

    @Test("切换语言更新大小写，字段类型改变时返回字母页，相同类型不覆盖用户状态")
    func languageAndHostContext() {
        let model = KeyboardSessionModel()
        #expect(model.handle(.toggleLanguage) == .languageChanged(.english))
        #expect(model.inputLanguage == .english && model.shiftState == .uppercaseOnce)
        #expect(model.handle(.toggleLanguage) == .languageChanged(.chinese))
        #expect(model.inputLanguage == .chinese && model.shiftState == .lowercase)
        #expect(model.handleKeyboardTypeChange(.asciiCapable))
        #expect(model.inputLanguage == .english && model.shiftState == .uppercaseOnce)
        model.currentLayout = .symbols
        #expect(model.handleKeyboardTypeChange(.default))
        #expect(model.currentLayout == .qwerty && model.inputLanguage == .chinese && model.shiftState == .lowercase)
        model.currentLayout = .symbols
        model.shiftState = .uppercaseLocked
        #expect(!model.handleKeyboardTypeChange(.default))
        #expect(model.currentLayout == .symbols && model.shiftState == .uppercaseLocked)
    }

    @Test("文档切换重置未开始的字面组合标记与候选展开状态")
    func documentResetClearsPendingShiftComposition() {
        let model = KeyboardSessionModel()
        _ = model.handle(.shift)
        model.candidatesExpanded = true
        model.resetForDocumentChange()
        #expect(!model.candidatesExpanded)
        #expect(model.handle(.character("a")) == .rimeCharacter("A"))
    }

    @Test("回车显示宿主语义，组合期统一显示确认符号")
    func returnLabels() {
        let model = KeyboardSessionModel()
        let cases: [(UIReturnKeyType, String)] = [(.go, "前往"), (.search, "搜索"), (.send, "发送"), (.next, "下一步"), (.done, "完成"), (.emergencyCall, "紧急呼叫"), (.continue, "继续"), (.default, "换行")]
        for (type, label) in cases {
            model.handleReturnKeyType(type)
            #expect(model.returnKeyLabel == label)
            #expect(KeyboardSessionModel.effectiveReturnLabel(hasPreedit: true, hostLabel: label) == "⏎")
            #expect(KeyboardSessionModel.effectiveReturnLabel(hasPreedit: false, hostLabel: label) == label)
        }
    }
}
