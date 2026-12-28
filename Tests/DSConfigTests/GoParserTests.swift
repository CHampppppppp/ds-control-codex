import XCTest
@testable import DSConfig

/// GO-2: the `dsctl go` grammar. Every verb, every block, every kind of error,
/// and the rule that a wrong line fails alone: what comes before it is kept.
final class GoParserTests: XCTestCase {
    private func program(_ text: String) -> GoProgram { GoParser.parse(text) }

    /// The one action of a one-line program (fails the test when there is none).
    private func action(_ line: String, file: StaticString = #filePath, lineNo: UInt = #line) -> GoAction? {
        let p = program(line)
        XCTAssertNil(p.failure, "\(line): \(p.failure.map { $0.code + " " + $0.reason } ?? "")", file: file, line: lineNo)
        guard p.statements.count == 1, case .action(let a) = p.statements[0].kind else {
            XCTFail("\(line): no single action", file: file, line: lineNo)
            return nil
        }
        return a
    }

    /// The failure of a program whose line `line` is wrong.
    private func failure(_ text: String, file: StaticString = #filePath, lineNo: UInt = #line) -> GoFailure? {
        let p = program(text)
        XCTAssertNotNil(p.failure, "\(text) parsed", file: file, line: lineNo)
        return p.failure
    }

    private func code(_ text: String) -> String? { program(text).failure?.code }

    private let save = GoName(label: "保存")

    // MARK: Targets

    func testTargetsShortFullAndNamed() {
        XCTAssertEqual(action("7"), .element(.index(7), action: "press", text: nil))
        XCTAssertEqual(action("0"), .element(.index(0), action: "press", text: nil))
        XCTAssertEqual(action("3:7"), .element(.element("3:7"), action: "press", text: nil))
        XCTAssertEqual(action(#""保存""#), .element(.name(save), action: "press", text: nil))
        XCTAssertEqual(action(#"button "保存" @tr"#),
                       .element(.name(GoName(kind: "button", label: "保存", position: "top-right")), action: "press", text: nil))
        XCTAssertEqual(action(#"p "说 \"好\"" @c"#), .element(.name(GoName(label: #"说 "好""#, position: "center")), action: "press", text: nil))
        XCTAssertEqual(GoTarget.index(7).elementID(lastGeneration: 3), "3:7")
        XCTAssertEqual(GoTarget.element("2:1").elementID(lastGeneration: 3), "2:1")
        XCTAssertNil(GoTarget.name(save).elementID(lastGeneration: 3))
    }

    func testEveryPositionCell() {
        for (cell, position) in GoRegistry.positions {
            XCTAssertEqual(action(#"p "x" @"# + cell), .element(.name(GoName(label: "x", position: position)), action: "press", text: nil))
        }
    }

    func testTargetErrors() {
        XCTAssertEqual(code("p 保存"), "BAD_TARGET")
        XCTAssertEqual(code("p button 保存"), "BAD_TARGET")
        XCTAssertEqual(code("p"), "USAGE")
        XCTAssertEqual(code("p 07"), "USAGE")
        XCTAssertEqual(code("p 0:1"), "USAGE")
        XCTAssertEqual(code("07"), "USAGE")
        XCTAssertEqual(code(#"p "保存"#), "USAGE")
        XCTAssertEqual(code(#"p """#), "USAGE")
        XCTAssertEqual(code(#"p "x" @middle"#), "BAD_VALUE")
        XCTAssertEqual(code("p \"" + String(repeating: "x", count: GoRegistry.maxNameChars + 1) + "\""), "TOO_LONG")
        XCTAssertEqual(code("p 7 8"), "USAGE")
        XCTAssertEqual(failure("p 保存")?.hint.contains(#""保存""#), true)
    }

    // MARK: Verbs

    func testElementVerbs() {
        XCTAssertEqual(action("p 7"), .element(.index(7), action: "press", text: nil))
        XCTAssertEqual(action("m 7"), .element(.index(7), action: "menu", text: nil))
        XCTAssertEqual(action("o 2:4"), .element(.element("2:4"), action: "new-tab", text: nil))
        XCTAssertEqual(action("+ 7"), .element(.index(7), action: "increment", text: nil))
        XCTAssertEqual(action("- 7"), .element(.index(7), action: "decrement", text: nil))
        XCTAssertEqual(action("f 7 季度报告"), .element(.index(7), action: "fill", text: "季度报告"))
        XCTAssertEqual(action("i 7 two words"), .element(.index(7), action: "insert", text: "two words"))
    }

    /// Text goes to the end of the line as written: quotes, semicolons and `#` kept.
    func testTextRunsToTheEndOfTheLine() {
        XCTAssertEqual(action(#"f 7 他说 "好"; 再见 # 不是注释"#), .element(.index(7), action: "fill", text: #"他说 "好"; 再见 # 不是注释"#))
        XCTAssertEqual(action(#"f "名字" @t 文字"#), .element(.name(GoName(label: "名字", position: "top")), action: "fill", text: "文字"))
        XCTAssertEqual(action("t hello   world"), .input(.type("hello   world")))
        XCTAssertEqual(action("c 复制这段 #1"), .input(.clipboard("复制这段 #1")))
        XCTAssertEqual(code("f 7"), "USAGE")
        XCTAssertEqual(code("i 7"), "USAGE")
        XCTAssertEqual(code("t"), "USAGE")
        XCTAssertEqual(code("c"), "USAGE")
        XCTAssertEqual(code("t a\tb"), "BAD_VALUE")
        XCTAssertEqual(code("f 7 " + String(repeating: "x", count: PickRegistry.maxInputChars + 1)), "TOO_LONG")
        XCTAssertEqual(failure("f 7")?.hint, GoParser.shapeHint("f"))
    }

    func testKeysWithSkyDiveNames() {
        XCTAssertEqual(action("k cmd+a command+c"), .input(.keys([[55, 0], [55, 8]])))
        XCTAssertEqual(action("k esc escape return enter"), .input(.keys([[53], [53], [36], [36]])))
        XCTAssertEqual(action("k option+left alt+right ctrl+e control+a"), .input(.keys([[58, 123], [58, 124], [59, 14], [59, 0]])))
        XCTAssertEqual(action("k right_cmd+left_bracket right_command+right_bracket"), .input(.keys([[54, 33], [54, 30]])))
        XCTAssertEqual(action("k right_shift+tab right_option+apostrophe right_ctrl+f1 right_control+f12"),
                       .input(.keys([[60, 48], [61, 39], [62, 122], [62, 111]])))
        XCTAssertEqual(action("k pageup pagedown home end backspace delete space"), .input(.keys([[116], [121], [115], [119], [51], [51], [49]])))
        XCTAssertEqual(action("k equal minus semicolon backslash comma slash period grave"),
                       .input(.keys([[24], [27], [41], [42], [43], [44], [47], [50]])))
        XCTAssertEqual(action("k return # 存"), .input(.keys([[36]])))
        XCTAssertEqual(code("k"), "USAGE")
        XCTAssertEqual(code("k a b c d e f g h i"), "TOO_LONG")
        XCTAssertEqual(code("k cmd+bogus"), "BAD_VALUE")
        XCTAssertEqual(code("k cmd+shift"), "BAD_VALUE")
        XCTAssertEqual(code("k cmd+space"), "SYSTEM_SHORTCUT")
    }

    func testDrag() {
        XCTAssertEqual(action("d 7 12"), .drag(.index(7), to: .target(.index(12)), speed: .balanced))
        XCTAssertEqual(action(#"d "报告.pdf" "归档" fast"#), .drag(.name(GoName(label: "报告.pdf")), to: .target(.name(GoName(label: "归档"))), speed: .fast))
        XCTAssertEqual(action("d 7 +240,0"), .drag(.index(7), to: .offset(dx: 240, dy: 0), speed: .balanced))
        XCTAssertEqual(action("d 7 +-30,15 deliberate"), .drag(.index(7), to: .offset(dx: -30, dy: 15), speed: .deliberate))
        XCTAssertEqual(action("d 7 -30,0 Fast"), .drag(.index(7), to: .offset(dx: -30, dy: 0), speed: .fast))
        XCTAssertEqual(action("d 3:7 3:8 balanced"), .drag(.element("3:7"), to: .target(.element("3:8")), speed: .balanced))
        XCTAssertEqual(code("d 7"), "USAGE")
        XCTAssertEqual(code("d"), "USAGE")
        XCTAssertEqual(code("d 7 12 slow"), "BAD_VALUE")
        XCTAssertEqual(code("d 7 12 instant"), "BAD_VALUE")
        XCTAssertEqual(code("d 7 +240"), "BAD_VALUE")
        XCTAssertEqual(code("d 7 +a,b"), "BAD_VALUE")
        XCTAssertEqual(code("d 7 +0,0"), "BAD_VALUE")
        XCTAssertEqual(code("d 7 +20000,0"), "BAD_VALUE")
        XCTAssertEqual(code("d 7 7"), "BAD_VALUE")
        XCTAssertEqual(code("d 7 12 fast extra"), "USAGE")
    }

    func testDragSpeedsHaveAShortestAndLongestTime() {
        XCTAssertEqual(GoDragSpeed.fast.seconds(distance: 10), 0.3)
        XCTAssertEqual(GoDragSpeed.balanced.seconds(distance: 10), 0.5)
        XCTAssertEqual(GoDragSpeed.deliberate.seconds(distance: 10), 0.8)
        XCTAssertEqual(GoDragSpeed.balanced.seconds(distance: 1000), 1.0)
        XCTAssertEqual(GoDragSpeed.deliberate.seconds(distance: 100_000), 3.0)
    }

    func testScroll() {
        XCTAssertEqual(action("s"), .scroll(direction: "down", pages: 1, within: nil))
        XCTAssertEqual(action("s d"), .scroll(direction: "down", pages: 1, within: nil))
        XCTAssertEqual(action("s u 3"), .scroll(direction: "up", pages: 3, within: nil))
        XCTAssertEqual(action("s l"), .scroll(direction: "left", pages: 1, within: nil))
        XCTAssertEqual(action("s r 2 in 4"), .scroll(direction: "right", pages: 2, within: .index(4)))
        XCTAssertEqual(action("s 2"), .scroll(direction: "down", pages: 2, within: nil))
        XCTAssertEqual(action(#"s in "列表""#), .scroll(direction: "down", pages: 1, within: .name(GoName(label: "列表"))))
        XCTAssertEqual(code("s x"), "BAD_VALUE")
        XCTAssertEqual(code("s d 9"), "BAD_VALUE")
        XCTAssertEqual(code("s d 0"), "BAD_VALUE")
        XCTAssertEqual(code("s d 2 more"), "USAGE")
        XCTAssertEqual(code("s in"), "USAGE")
    }

    func testWaitPauseAndLook() {
        XCTAssertEqual(action(#"w "已保存""#), .wait(.name(GoName(label: "已保存")), timeout: PickRegistry.defaultWaitTimeout))
        XCTAssertEqual(action(#"w "导出完成" 10"#), .wait(.name(GoName(label: "导出完成")), timeout: 10))
        XCTAssertEqual(action("w 7 1.5s"), .wait(.index(7), timeout: 1.5))
        XCTAssertEqual(code(#"w "x" 30"#), "BAD_VALUE")
        XCTAssertEqual(code(#"w "x" 0.1"#), "BAD_VALUE")
        XCTAssertEqual(code("w"), "USAGE")
        XCTAssertEqual(action("z 250"), .pause(milliseconds: 250))
        XCTAssertEqual(action("z 2000"), .pause(milliseconds: 2000))
        XCTAssertEqual(code("z 2001"), "BAD_VALUE")
        XCTAssertEqual(code("z 0"), "BAD_VALUE")
        XCTAssertEqual(code("z"), "USAGE")
        XCTAssertEqual(action("?"), .look)
        XCTAssertEqual(code("? now"), "USAGE")
        XCTAssertTrue([GoAction.look, .pause(milliseconds: 1), .scroll(direction: "down", pages: 1, within: nil)].allSatisfy(\.readOnly))
        XCTAssertFalse(GoAction.element(.index(1), action: "press", text: nil).readOnly)
    }

    func testWhy() {
        let p = program("why 导出季度报告\np 7")
        XCTAssertNil(p.failure)
        XCTAssertEqual(p.statements.map(\.why), ["导出季度报告"])
        XCTAssertEqual(code("why"), "USAGE")
        XCTAssertEqual(code("why " + String(repeating: "x", count: PickRegistry.maxWhyChars + 1)), "TOO_LONG")
        XCTAssertEqual(code("~ why a"), "USAGE")
    }

    /// GO-8: a `why` holds for the lines written below it, blocks included, until the next one.
    func testEveryWhyHoldsUntilTheNextInWrittenOrder() {
        let (_, steps, _) = CLIGo.prepare(lines: ["p 1", "why 填表", "f 2 甲", "if \"提示\"", "why 关提示", "p 3", "end", "p 4", "why 提交", "p 5"])
        var byRaw: [String: String?] = [:]
        for step in steps { byRaw[step.raw] = step.why }
        XCTAssertEqual(byRaw["p 1"], .some(nil), "nothing above it")
        XCTAssertEqual(byRaw["f 2 甲"], "填表")
        XCTAssertEqual(byRaw["p 3"], "关提示")
        XCTAssertEqual(byRaw["p 4"], "关提示", "written order, not the block it is in")
        XCTAssertEqual(byRaw["p 5"], "提交")
    }

    func testUnknownVerb() {
        let f = failure("x 7")
        XCTAssertEqual(f?.code, "BAD_VERB")
        XCTAssertEqual(f?.subject, "x")
        XCTAssertEqual(code("press 7"), "BAD_VERB")
        XCTAssertEqual(code("~"), "USAGE")
    }

    // MARK: Lines

    func testCommentsBlanksOptionalAndLineNumbers() {
        let p = program("""
        # 保存报告

        5
          f 7 季度报告
        ~ p "不允许"
        ~k esc
        k return # 存
        """)
        XCTAssertNil(p.failure)
        XCTAssertEqual(p.lineCount, 5)
        XCTAssertEqual(p.statements.map(\.line), [3, 4, 5, 6, 7])
        XCTAssertEqual(p.statements.map(\.optional), [false, false, true, true, false])
        XCTAssertEqual(p.statements[1].raw, "f 7 季度报告")
        XCTAssertEqual(p.statements[1].kind, .action(.element(.index(7), action: "fill", text: "季度报告")))
        XCTAssertEqual(p.statements[2].raw, #"~ p "不允许""#)
        XCTAssertEqual(GoParser.parse("a\r\np 1").failure?.line, 1)
    }

    func testEmptyProgram() {
        let f = failure("# only a comment\n\n")
        XCTAssertEqual(f?.code, "USAGE")
        XCTAssertEqual(f?.line, 0)
    }

    /// A wrong line fails alone: the lines before it are kept, those after it are not read.
    func testAWrongLineKeepsWhatCameBefore() {
        let p = program("p 1\n\np 2\nx 3\np 4")
        XCTAssertEqual(p.statements.map(\.line), [1, 3])
        XCTAssertEqual(p.failure?.line, 4)
        XCTAssertEqual(p.failure?.raw, "x 3")
        XCTAssertEqual(p.failure?.code, "BAD_VERB")
        XCTAssertEqual(p.lineCount, 4)
    }

    func testMostLines() {
        let ok = program(Array(repeating: "p 1", count: GoRegistry.maxLines).joined(separator: "\n"))
        XCTAssertNil(ok.failure)
        let long = program((["# head"] + Array(repeating: "p 1", count: GoRegistry.maxLines + 2)).joined(separator: "\n"))
        XCTAssertEqual(long.failure?.code, "TOO_LONG")
        XCTAssertEqual(long.failure?.line, GoRegistry.maxLines + 2)
        XCTAssertEqual(long.statements.count, GoRegistry.maxLines)
        XCTAssertEqual(long.lineCount, GoRegistry.maxLines + 2)
    }

    // MARK: Blocks

    func testIfElse() {
        let p = program("""
        if "导出"
          p "导出"
        else
          fail 找不到导出按钮
        end
        if !"弹窗"
          stop
        end
        """)
        XCTAssertNil(p.failure)
        XCTAssertEqual(p.statements.count, 2)
        XCTAssertEqual(p.statements[0], GoStatement(line: 1, raw: #"if "导出""#, kind: .ifBlock(.shown(GoName(label: "导出")), then: [
            GoStatement(line: 2, raw: #"p "导出""#, kind: .action(.element(.name(GoName(label: "导出")), action: "press", text: nil))),
        ], otherwise: [GoStatement(line: 4, raw: "fail 找不到导出按钮", kind: .fail("找不到导出按钮"))], elseLine: 3, endLine: 5)))
        XCTAssertEqual(p.statements[1].kind, .ifBlock(.notShown(GoName(label: "弹窗")), then: [
            GoStatement(line: 7, raw: "stop", kind: .stop(nil)),
        ], otherwise: nil, elseLine: nil, endLine: 8))
    }

    func testRepeatUntilOnAndTheDesignExample() {
        let p = program("""
        on "允许通知"
          p "不允许"
        end
        until "没有更多了" 30
          s d
          ~ p "展开全部"
        end
        repeat 3
          k down
        end
        if !"导出"
          fail 找不到导出按钮
        end
        p "导出"
        w "导出完成" 10
        stop 导出完成
        """)
        XCTAssertNil(p.failure, p.failure?.reason ?? "")
        XCTAssertEqual(p.statements.count, 7)
        XCTAssertEqual(p.rules.count, 1)
        guard case .rule(let cond, let body, let end) = p.statements[0].kind else { return XCTFail("rule") }
        XCTAssertEqual(cond, .shown(GoName(label: "允许通知")))
        XCTAssertEqual(body.count, 1)
        XCTAssertEqual(end, 3)
        guard case .untilBlock(let until, let rounds, let loop, _) = p.statements[1].kind else { return XCTFail("until") }
        XCTAssertEqual(until, .shown(GoName(label: "没有更多了")))
        XCTAssertEqual(rounds, 30)
        XCTAssertEqual(loop.map(\.optional), [false, true])
        guard case .repeatBlock(let times, let repeated, let repeatEnd) = p.statements[2].kind else { return XCTFail("repeat") }
        XCTAssertEqual(times, 3)
        XCTAssertEqual(repeated.count, 1)
        XCTAssertEqual(repeatEnd, 10)
        XCTAssertEqual(p.statements[6].kind, .stop("导出完成"))
    }

    func testNestedBlocks() {
        let p = program("repeat 2\n  until \"完\"\n    if 3:1 checked\n      p 1\n    end\n  end\nend")
        XCTAssertNil(p.failure)
        guard case .repeatBlock(_, let outer, 7) = p.statements[0].kind,
              case .untilBlock(_, let rounds, let inner, 6) = outer[0].kind,
              case .ifBlock(.state(.element("3:1"), "checked"), let then, nil, nil, 5) = inner[0].kind else {
            return XCTFail("nesting: \(p.statements)")
        }
        XCTAssertEqual(rounds, GoRegistry.defaultUntilRounds)
        XCTAssertEqual(then.count, 1)
    }

    func testConditions() {
        func condition(_ line: String) -> GoCondition? {
            let p = program(line + "\nend")
            guard p.failure == nil, let first = p.statements.first else { XCTFail("\(line): \(p.failure?.reason ?? "")"); return nil }
            switch first.kind {
            case .ifBlock(let c, _, _, _, _), .untilBlock(let c, _, _, _), .rule(let c, _, _): return c
            default: return nil
            }
        }
        XCTAssertEqual(condition(#"if "保存""#), .shown(save))
        XCTAssertEqual(condition(#"if button "保存" @br"#), .shown(GoName(kind: "button", label: "保存", position: "bottom-right")))
        XCTAssertEqual(condition(#"if !"保存""#), .notShown(save))
        XCTAssertEqual(condition(#"if ! "保存""#), .notShown(save))
        XCTAssertEqual(condition(#"if !toggle "订阅" @l"#), .notShown(GoName(kind: "toggle", label: "订阅", position: "left")))
        for state in PickRegistry.states { XCTAssertEqual(condition("if 7 " + state), .state(.index(7), state)) }
        XCTAssertEqual(condition("if app Safari"), .app("Safari"))
        XCTAssertEqual(condition("if app Final Cut Pro"), .app("Final Cut Pro"))
        XCTAssertEqual(condition("if page github.com/issues"), .page("github.com/issues"))
        XCTAssertEqual(condition(#"on page "收件箱""#), .page("收件箱"))
        XCTAssertEqual(condition("until app Xcode"), .app("Xcode"))
    }

    func testUntilRoundsAfterEveryKindOfCondition() {
        func rounds(_ line: String) -> Int? {
            guard case .untilBlock(_, let n, _, _)? = program(line + "\nend").statements.first?.kind else { return nil }
            return n
        }
        XCTAssertEqual(rounds(#"until "完成""#), GoRegistry.defaultUntilRounds)
        XCTAssertEqual(rounds(#"until "完成" 30"#), 30)
        XCTAssertEqual(rounds(#"until !"加载中" 5"#), 5)
        XCTAssertEqual(rounds("until 7 checked 4"), 4)
        XCTAssertEqual(rounds("until app Xcode 12"), 12)
        XCTAssertEqual(rounds(#"until app "Xcode 16" 12"#), 12)
        XCTAssertEqual(rounds(#"until app "Xcode 16""#), GoRegistry.defaultUntilRounds)
        XCTAssertEqual(code(#"until "完成" 51"#), "BAD_VALUE")
        XCTAssertEqual(code(#"until "完成" 0"#), "BAD_VALUE")
        XCTAssertEqual(code("until app Xcode 99"), "BAD_VALUE")
    }

    func testConditionErrors() {
        XCTAssertEqual(code("if\nend"), "USAGE")
        XCTAssertEqual(code("if 保存\nend"), "BAD_VALUE")
        XCTAssertEqual(code("if !7\nend"), "BAD_VALUE")
        XCTAssertEqual(code("if !\nend"), "BAD_VALUE")
        XCTAssertEqual(code("if 7\nend"), "USAGE")
        XCTAssertEqual(code("if 7 open\nend"), "BAD_VALUE")
        XCTAssertEqual(code("if app\nend"), "USAGE")
        XCTAssertEqual(code("if page\nend"), "USAGE")
        XCTAssertEqual(code(#"if "x" 3"#), "USAGE")
        XCTAssertEqual(code(#"on "x" 3"#), "USAGE")
        XCTAssertEqual(failure("if 保存\nend")?.line, 1)
    }

    func testRepeatErrors() {
        XCTAssertEqual(code("repeat\nend"), "USAGE")
        XCTAssertEqual(code("repeat 0\nend"), "BAD_VALUE")
        XCTAssertEqual(code("repeat 51\nend"), "BAD_VALUE")
        XCTAssertEqual(code("repeat many\nend"), "BAD_VALUE")
        XCTAssertNil(program("repeat 50\nend").failure)
    }

    func testStopAndFail() {
        XCTAssertEqual(program("stop").statements.first?.kind, .stop(nil))
        XCTAssertEqual(program("stop 已经是最新").statements.first?.kind, .stop("已经是最新"))
        XCTAssertEqual(program("fail 找不到按钮").statements.first?.kind, .fail("找不到按钮"))
        XCTAssertEqual(code("fail"), "USAGE")
        XCTAssertEqual(code("~ stop"), "USAGE")
        XCTAssertEqual(code("fail " + String(repeating: "x", count: GoRegistry.maxConditionChars + 1)), "TOO_LONG")
    }

    // MARK: Block errors land on their line

    func testStrayElseAndEnd() {
        let end = program("p 1\nend\np 2")
        XCTAssertEqual(end.failure?.code, "STRAY_END")
        XCTAssertEqual(end.failure?.line, 2)
        XCTAssertEqual(end.statements.map(\.line), [1])
        XCTAssertEqual(code("else"), "STRAY_ELSE")
        XCTAssertEqual(code("repeat 2\nelse\nend"), "STRAY_ELSE")
        let twice = program("if \"x\"\np 1\nelse\np 2\nelse\nend")
        XCTAssertEqual(twice.failure?.code, "STRAY_ELSE")
        XCTAssertEqual(twice.failure?.line, 5)
        XCTAssertEqual(code("end now"), "USAGE")
        XCTAssertEqual(code("if \"x\"\nelse now\nend"), "USAGE")
    }

    /// A block with no `end` fails on its own line, and none of it runs.
    func testUnclosedBlock() {
        let p = program("p 1\nuntil \"完\" 5\n  s d\np 2")
        XCTAssertEqual(p.failure?.code, "UNCLOSED_BLOCK")
        XCTAssertEqual(p.failure?.line, 2)
        XCTAssertEqual(p.failure?.subject, "until")
        XCTAssertEqual(p.statements.map(\.line), [1])
        let inner = program("repeat 2\n  if \"x\"\n    p 1\nend")
        XCTAssertEqual(inner.failure?.code, "UNCLOSED_BLOCK")
        XCTAssertEqual(inner.failure?.line, 1)
        XCTAssertTrue(inner.statements.isEmpty)
    }

    /// A wrong line inside a block fails on its line; the block is left out whole.
    func testAWrongLineInsideABlockDropsTheBlock() {
        let p = program("p 1\nrepeat 3\n  p 2\n  x 3\nend\np 4")
        XCTAssertEqual(p.failure?.line, 4)
        XCTAssertEqual(p.failure?.code, "BAD_VERB")
        XCTAssertEqual(p.statements.map(\.line), [1])
        let after = program("repeat 2\n  p 2\nend\nx")
        XCTAssertEqual(after.failure?.line, 4)
        XCTAssertEqual(after.statements.count, 1)
    }

    func testOptionalMarkOnlyOnActions() {
        for word in ["if \"x\"", "repeat 2", "until \"x\"", "on \"x\"", "else", "end", "fail x"] {
            XCTAssertEqual(code("~ " + word), "USAGE", word)
        }
    }

    // MARK: Rules

    func testRuleLimits() {
        let four = (1...4).map { "on \"r\($0)\"\n  p 1\nend" }.joined(separator: "\n")
        XCTAssertNil(program(four).failure)
        let five = program(four + "\non \"r5\"\n  p 1\nend")
        XCTAssertEqual(five.failure?.code, "TOO_MANY_RULES")
        XCTAssertEqual(five.failure?.line, 13)
        XCTAssertEqual(five.rules.count, 4)
    }

    func testRulesHoldNoRulesOrLoopsAndStayAtTheTop() {
        XCTAssertEqual(code("on \"a\"\n  on \"b\"\n  end\nend"), "BAD_RULE")
        XCTAssertEqual(code("on \"a\"\n  repeat 2\n  end\nend"), "BAD_RULE")
        XCTAssertEqual(code("on \"a\"\n  if \"b\"\n    until \"c\"\n    end\n  end\nend"), "BAD_RULE")
        XCTAssertEqual(code("repeat 2\n  on \"a\"\n  end\nend"), "BAD_RULE")
        XCTAssertEqual(code("if \"x\"\n  on \"a\"\n  end\nend"), "BAD_RULE")
        let ok = program("on \"a\"\n  if \"b\"\n    p 1\n  else\n    k esc\n  end\nend")
        XCTAssertNil(ok.failure)
        let wrong = program("on \"a\"\n  repeat 2\n  end\nend")
        XCTAssertEqual(wrong.failure?.line, 2)
    }

    // MARK: ASCII

    /// Every word a program is written with is ASCII; only names and text to enter may be in another script. (`·` and
    /// `…` only separate and shorten the shapes in hints.)
    func testEveryKeywordIsASCII() {
        let words = GoRegistry.verbs + GoRegistry.blockWords + Array(GoRegistry.scrollDirections.keys) + Array(GoRegistry.positions.keys)
            + GoDragSpeed.allCases.map(\.rawValue) + [GoRegistry.appWord, GoRegistry.pageWord, GoRegistry.scrollAreaWord]
            + PickRegistry.kinds + PickRegistry.states + Array(GoRegistry.shapes.values)
        for word in words { XCTAssertTrue(word.allSatisfy { $0.isASCII || "…·".contains($0) }, word) }
    }

    /// Every error a program can produce has a reason and a next step from the dictionary, never a bare key.
    func testErrorsReadAsText() {
        let wrong = ["x", "p 保存", "p", "d 7 12 slow", "s x", "z 0", "w \"x\" 99", "if 保存\nend", "end", "else", "repeat 0\nend",
                     "on \"a\"\n repeat 2\n end\nend", "if \"x\"", "~", "~ end", "why\n", "d 7 +a,b", "p \"x\" @mid", "if 7 open\nend",
                     "fail", "k bogus", "p \"x"]
        for text in wrong {
            guard let f = program(text).failure else { XCTFail(text); continue }
            XCTAssertFalse(f.reason.hasPrefix("cli."), "\(text): \(f.reason)")
            XCTAssertFalse(f.hint.hasPrefix("cli."), "\(text): \(f.hint)")
            XCTAssertFalse(f.reason.isEmpty, text)
            XCTAssertFalse(f.hint.isEmpty, text)
        }
    }
}
