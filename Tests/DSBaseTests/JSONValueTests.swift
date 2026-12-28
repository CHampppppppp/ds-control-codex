import DSBase
import Foundation
import XCTest

/// The strict JSON reader, the canonical form and the boolean test (XP-103). The pinned canonical forms and hashes
/// were worked out by a second implementation in another language, not copied from this one's output.
final class JSONValueTests: XCTestCase {
    /// The repository: the nearest folder above this file that holds `Package.swift`.
    static let root: URL = {
        var folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: folder.appendingPathComponent("Package.swift").path) {
            let parent = folder.deletingLastPathComponent()
            if parent.path == folder.path { break }
            folder = parent
        }
        return folder
    }()

    private func kind(_ bytes: [UInt8], depth: Int = JSONValue.usualDepth) -> (JSONValue.SyntaxError.Kind, String, Int)? {
        do { _ = try JSONValue.parse(bytes, depth: depth); return nil } catch let error as JSONValue.SyntaxError {
            return (error.kind, error.path, error.offset)
        } catch { XCTFail("\(error)"); return nil }
    }

    // MARK: Reading

    func testReadsEveryKindOfValue() throws {
        XCTAssertEqual(try JSONValue.parse(#" { "a" : [ 1 , -2.50 , 3e2 , true , false , null , "x" ] , "b" : { } , " c" : [ ] } "#),
                       .object(["a": .array([.number("1"), .number("-2.50"), .number("3e2"), .bool(true), .bool(false), .null, .string("x")]),
                                "b": .object([:]), " c": .array([])]))
        XCTAssertEqual(try JSONValue.parse("\t\r\n 0 \n"), .number("0"))
        for spelling in ["0", "-0", "7", "-12", "0.5", "-0.0", "10.25", "1e5", "1E5", "1e+5", "1e-5", "1.5E-10", "123456789012345678901234567890", "0e0"] {
            XCTAssertEqual(try JSONValue.parse(spelling), .number(spelling), "a number keeps its spelling")
        }
        XCTAssertEqual(try JSONValue.parse("true").flag, true)
        XCTAssertEqual(try JSONValue.parse("null"), .null)
        XCTAssertEqual(try JSONValue.parse(#""""#).text, "")
        XCTAssertEqual(try JSONValue.parse(#"{"a":{"b":[{"c":1}]}}"#).fields?["a"]?.fields?["b"]?.items?.first?.fields?["c"], .number("1"))
        XCTAssertNotEqual(try JSONValue.parse("1.0"), try JSONValue.parse("1"), "equal as numbers, not as written")
    }

    func testReadsStrings() throws {
        XCTAssertEqual(try JSONValue.parse(#""\"\\\/\b\f\n\r\t""#).text, "\"\\/\u{08}\u{0c}\n\r\t")
        XCTAssertEqual(try JSONValue.parse(#""é中A\u007f""#).text, "é中A\u{7f}")
        XCTAssertEqual(try JSONValue.parse(#""😀 😀""#).text, "😀 😀", "a surrogate pair is one character")
        XCTAssertEqual(try JSONValue.parse(#""\u0000""#).text, "\u{0}")
        XCTAssertEqual(try JSONValue.parse(#""é 中 😀 / ' \#u{7f}""#).text, "é 中 😀 / ' \u{7f}", "anything from a space up may be written bare")
        XCTAssertEqual(try JSONValue.parse(#""￿􏿿""#).text, "\u{ffff}\u{10ffff}")
        XCTAssertEqual(try JSONValue.parse(#"{"a\nb":"\\u0041"}"#), .object(["a\nb": .string("\\u0041")]))
    }

    func testDepth() throws {
        func nested(_ levels: Int) -> String { String(repeating: "[", count: levels) + "1" + String(repeating: "]", count: levels) }
        XCTAssertNoThrow(try JSONValue.parse(nested(16)), "the outermost value is level 0, so 16 arrays put the number on level 16")
        XCTAssertEqual(kind(Array(nested(17).utf8))?.0, .depth)
        XCTAssertEqual(kind(Array(nested(17).utf8))?.1, "$" + String(repeating: "[0]", count: 17))
        XCTAssertNoThrow(try JSONValue.parse(nested(40), depth: 40))
        XCTAssertEqual(kind(Array(nested(3).utf8), depth: 2)?.0, .depth)
        XCTAssertNoThrow(try JSONValue.parse(String(repeating: "[", count: 17) + String(repeating: "]", count: 17)), "an empty array has nothing on the next level")
        XCTAssertEqual(kind(Array((String(repeating: #"{"k":"#, count: 17) + "1" + String(repeating: "}", count: 17)).utf8))?.0, .depth)
    }

    func testRefusesWhatIsNotJSON() {
        let cases: [(String, JSONValue.SyntaxError.Kind, String)] = [
            ("", .cut, "$"), ("  \n", .cut, "$"), ("[", .cut, "$[0]"), (#"{"a":"#, .cut, "$.a"), ("[1,", .cut, "$[1]"),
            ("{", .stringExpected, "$"), ("{a:1}", .stringExpected, "$"), (#"{"a":1,}"#, .stringExpected, "$"), ("{1:2}", .stringExpected, "$"),
            (#"{"a"}"#, .colon, "$"), (#"{"a" 1}"#, .colon, "$"),
            (#"{"a":1 "b":2}"#, .comma, "$"), ("[1 2]", .comma, "$"), ("[1", .comma, "$"), (#"{"a":1"#, .comma, "$"), (#"{"a":[1;2]}"#, .comma, "$.a"),
            (#"{"a":1,"a":2}"#, .duplicate, "$.a"), (#"{"x":{"a":1,"b":2,"a":3}}"#, .duplicate, "$.x.a"), (#"{"a":1,"a":2}"#, .duplicate, "$.a"),
            (#"{"a":}"#, .value, "$.a"), ("[1,]", .value, "$[1]"), ("[,1]", .value, "$[0]"), ("nul", .value, "$"), ("tru", .value, "$"), ("True", .value, "$"),
            ("'a'", .value, "$"), ("/*c*/1", .value, "$"), ("NaN", .value, "$"), ("Infinity", .value, "$"), ("-Infinity", .value, "$"), ("+1", .value, "$"),
            (".5", .value, "$"), ("-x", .value, "$"), ("]", .value, "$"), (#"{"a":[1,{"b":?}]}"#, .value, "$.a[1].b"),
            ("-", .number, "$"), ("1.", .fraction, "$"), ("1.e3", .fraction, "$"), ("-0.x", .fraction, "$"), ("1e", .exponent, "$"), ("1e+", .exponent, "$"),
            ("1E-x", .exponent, "$"), ("[2.]", .fraction, "$[0]"),
            ("1 2", .trailing, "$"), ("01", .trailing, "$"), ("0x10", .trailing, "$"), ("[1,2]]", .trailing, "$"), ("{}{}", .trailing, "$"), ("truex", .trailing, "$"),
            ("null,", .trailing, "$"), ("1.5.2", .trailing, "$"), ("-01", .trailing, "$"),
            (#""abc"#, .stringCut, "$"), ("\"abc\\", .stringCut, "$"), (#""a\""#, .stringCut, "$"), (#"{"a"#, .stringCut, "$"), (#"["x","y"#, .stringCut, "$[1]"),
            (#""\x""#, .string, "$"), (#""\u12""#, .string, "$"), (#""\u12G4""#, .string, "$"), (#""\U0041""#, .string, "$"), (#""\'""#, .string, "$"),
            (#""\ud83d""#, .string, "$"), (#""\ude00""#, .string, "$"), (#""\ud83dA""#, .string, "$"), (#""\ud83dx""#, .string, "$"),
            (#""\ud83d\ud83d""#, .string, "$"), (#""\ude00\ud83d""#, .string, "$"),
            ("\"a\nb\"", .string, "$"), ("\"a\tb\"", .string, "$"), ("\"\u{01}\"", .string, "$"), ("\"\u{1f}\"", .string, "$"),
            (#"{"a":{"b":[1,{"c":"\q"}]}}"#, .string, "$.a.b[1].c"), (#"{"\q":1}"#, .string, "$"),
        ]
        for (text, expected, path) in cases {
            let found = kind(Array(text.utf8))
            XCTAssertEqual(found?.0, expected, "\(text.debugDescription)")
            XCTAssertEqual(found?.1, path, "\(text.debugDescription)")
        }
        // Where the reader had got to.
        XCTAssertEqual(kind(Array(#"[1, 2 3]"#.utf8))?.2, 6)
        XCTAssertEqual(kind(Array(#"{"a":1,"a":2}"#.utf8))?.2, 10)
    }

    func testRefusesBytesThatAreNotUTF8() {
        let quote: UInt8 = 0x22
        let bad: [([UInt8], Int)] = [
            ([0xff], 0), ([quote, 0xc0, 0x80, quote], 1), ([quote, 0xc1, 0xbf, quote], 1), ([quote, 0x80, quote], 1), ([quote, 0xe4, 0xb8, quote], 1),
            ([quote, 0xed, 0xa0, 0x80, quote], 1), ([quote, 0xed, 0xbf, 0xbf, quote], 1), ([quote, 0xe0, 0x9f, 0xbf, quote], 1),
            ([quote, 0xf0, 0x8f, 0xbf, 0xbf, quote], 1), ([quote, 0xf4, 0x90, 0x80, 0x80, quote], 1), ([quote, 0xf5, 0x80, 0x80, 0x80, quote], 1),
            ([quote, 0x61, 0xc3], 2), ([quote, 0xf0, 0x9f, 0x98], 1), ([0x31, 0x20, 0xfe], 2), ([quote, 0xe4, 0xb8, 0x41, quote], 1),
        ]
        for (bytes, offset) in bad {
            XCTAssertEqual(JSONValue.firstByteNotUTF8(bytes), offset, "\(bytes)")
            let found = kind(bytes)
            XCTAssertEqual(found?.0, .utf8, "\(bytes)")
            XCTAssertEqual(found?.2, offset, "\(bytes)")
        }
        for text in ["", "abc", "é", "中", "😀", "\u{7f}\u{80}\u{7ff}\u{800}\u{d7ff}\u{e000}\u{ffff}\u{10000}\u{10ffff}"] {
            XCTAssertNil(JSONValue.firstByteNotUTF8(Array(text.utf8)), text.debugDescription)
        }
        // A byte order mark is UTF-8, and it is not the start of a value.
        XCTAssertEqual(kind([0xef, 0xbb, 0xbf, 0x31])?.0, .value)
    }

    // MARK: The canonical form

    /// The literal `TransactionTests.testHashesAreStableAcrossProcesses` has held `CanonicalJSON` to on macOS.
    func testCanonicalFormOfTheValueTheConfigurationTestsPin() throws {
        let pinned = #"{"a":[true,1.5,"x\n",2,null],"b":1,"é":{"Z":-3,"z":0}}"#
        XCTAssertEqual(JSONValue.canonical(["b": 1, "a": [true, 1.5, "x\n", 2.0, NSNull()], "é": ["z": 0, "Z": -3]] as [String: Any]), pinned)
        XCTAssertEqual(try JSONValue.parse(#"{ "b": 1, "a": [true, 1.5, "x\n", 2.0, null], "é": {"z": 0, "Z": -3} }"#).canonical, pinned)
        XCTAssertEqual(try JSONValue.parse(pinned).canonical, pinned, "the canonical form reads back as itself")
        XCTAssertEqual(JSONValue.canonicalHash(["b": 1, "a": [true, 1.5, "x\n", 2.0, NSNull()], "é": ["z": 0, "Z": -3]] as [String: Any]),
                       SHA256.hex(Array(pinned.utf8)))
        XCTAssertEqual(try JSONValue.parse(pinned).canonicalHash, SHA256.hex(Array(pinned.utf8)))
    }

    /// Booleans beside 0 and 1, minus zero, a number too big to be written whole, control characters, an emoji and
    /// Chinese member names: 359 bytes, as a Python rewrite of the rules gives them.
    func testCanonicalFormOfAwkwardValues() throws {
        let awkward: [String: Any] = [
            "bools": [true, false], "ints": [0, 1, -1, 1_000_000, 123_456_789_012], "wholeDoubles": [1.0, -0.0, 2e3, 1e14],
            "doubles": [0.1, 0.30000000000000004, 1.5, -2.5e-7, 3.141592653589793, 0.92, 1e21],
            "text": "引号\" 反斜杠\\ 换行\n 回车\r 制表\t 控制\u{01}\u{1f} 斜杠/ é 😀", "空": NSNull(),
            "键 b": 1, "键 a": 2, "Z": 3, "a": 4, "é": 5, "nested": ["b": [["y": 1, "x": 2]], "a": [:] as [String: Any]],
        ]
        let expected = #"{"Z":3,"a":4,"bools":[true,false],"doubles":[0.1,0.30000000000000004,1.5,-2.5e-07,3.141592653589793,0.92,1e+21],"ints":[0,1,-1,1000000,123456789012],"nested":{"a":{},"b":[{"x":2,"y":1}]},"text":"引号\" 反斜杠\\ 换行\n 回车\r 制表\t 控制\u0001\u001f 斜杠/ é 😀","wholeDoubles":[1,0,2000,100000000000000],"é":5,"空":null,"键 a":2,"键 b":1}"#
        XCTAssertEqual(JSONValue.canonical(awkward), expected)
        XCTAssertEqual(expected.utf8.count, 359)
        XCTAssertEqual(JSONValue.canonicalHash(awkward), "4c7adeb837fe28ba68ed7d38427d07bb2a6a83055ef89fd96ce34dc8b0df8605")
        // The same document as text, with the numbers spelled other ways.
        let text = #"""
        {"键 b": 1, "键 a": 2.0, "Z": 3, "a": 0.4e1, "é": 5,
         "bools": [true, false], "ints": [0, 1, -1, 1e6, 123456789012], "wholeDoubles": [1.0, -0.0, 2e3, 100000000000000.0],
         "doubles": [0.1, 0.30000000000000004, 1.50, -2.5E-7, 3.141592653589793, 0.92, 1e21],
         "text": "引号\" 反斜杠\\ 换行\n 回车\r 制表\t 控制\u0001\u001F 斜杠\/ é 😀", "空": null,
         "nested": {"b": [{"y": 1, "x": 2}], "a": {}}}
        """#
        XCTAssertEqual(try JSONValue.parse(text).canonical, expected)
        XCTAssertEqual(try JSONValue.parse(text).canonicalHash, "4c7adeb837fe28ba68ed7d38427d07bb2a6a83055ef89fd96ce34dc8b0df8605")
    }

    func testMembersAreOrderedByTheBytesOfTheirNames() throws {
        // By UTF-8 bytes U+FFFF comes before U+10000. By UTF-16 units, which is how strings compare in some places, it would come after.
        let value: [String: Any] = ["\u{ffff}": 1, "\u{10000}": 2, "z": 3, "Z": 4, "é": 5, "": 6, "a": 7, "aa": 8]
        let expected = "{\"\":6,\"Z\":4,\"a\":7,\"aa\":8,\"z\":3,\"é\":5,\"\u{ffff}\":1,\"\u{10000}\":2}"
        XCTAssertEqual(JSONValue.canonical(value), expected)
        XCTAssertEqual(try JSONValue.parse(#"{"￿":1,"𐀀":2,"z":3,"Z":4,"é":5,"":6,"a":7,"aa":8}"#).canonical, expected)
        XCTAssertTrue(JSONValue.bytesFirst("Z", "a")); XCTAssertFalse(JSONValue.bytesFirst("a", "a")); XCTAssertTrue(JSONValue.bytesFirst("a", "aa"))
    }

    func testNumbersInTheCanonicalForm() throws {
        let cases: [(String, String)] = [
            ("1", "1"), ("1.0", "1"), ("-0", "0"), ("-0.0", "0"), ("2e3", "2000"), ("1E2", "100"), ("0.1e1", "1"), ("100", "100"), ("-7", "-7"),
            ("0.1", "0.1"), ("4.35", "4.35"), ("2.50", "2.5"), ("1e-7", "1e-07"), ("0.30000000000000004", "0.30000000000000004"), ("123456789.125", "123456789.125"),
            ("123456789012345", "123456789012345"), ("999999999999999", "999999999999999"), ("-999999999999999.0", "-999999999999999"),
            ("1000000000000000", "1000000000000000.0"), ("-1e15", "-1000000000000000.0"), ("1e21", "1e+21"), ("5e-324", "5e-324"),
            ("1.7976931348623157e308", "1.7976931348623157e+308"), ("0.1000000000000000055511151231257827", "0.1"),
            // Seventeen characters, as long as a spelling gets before Foundation's reader may be a few bits off.
            ("3.141592653589793", "3.141592653589793"), ("0.123456789012345", "0.123456789012345"), ("-1.23456789012345", "-1.23456789012345"),
            ("1.234567890123456", "1.234567890123456"),
            ("9007199254740993", "9007199254740992.0"), ("1e999", "null"), ("-1e999", "null"), ("1e-999", "0"), ("-1e-999", "0"),
        ]
        for (spelling, expected) in cases {
            XCTAssertEqual(try JSONValue.parse(spelling).canonical, expected, spelling)
            // Foundation refuses a number too large for a Double on one system at least, and reads long spellings
            // inexactly (see testLongSpellingsAreReadToTheNearestDouble): compare where both are plain.
            if spelling.utf8.count <= 17, !spelling.hasSuffix("e999") {
                XCTAssertEqual(JSONValue.canonical(try JSONSerialization.jsonObject(with: Data("[\(spelling)]".utf8))), "[\(expected)]", "\(spelling), as JSONSerialization reads it")
            }
        }
        XCTAssertEqual(JSONValue.canonical(number: .infinity), "null")
        XCTAssertEqual(JSONValue.canonical(number: .nan), "null")
        XCTAssertEqual(JSONValue.canonical(number: -0.0), "0")
        XCTAssertEqual(JSONValue.number("not a number").canonical, "null")
        XCTAssertEqual(JSONValue.canonical([1, 2.0, 2.5, Int64(3), UInt8(4), Float(0.5), -1, 1e15] as [Any]), "[1,2,2.5,3,4,0.5,-1,1000000000000000.0]")
    }

    func testStringsAndTheRestInTheCanonicalForm() throws {
        XCTAssertEqual(JSONValue.string("\u{01}\u{1f}\u{7f}/\"\\\n\r\t\u{08}\u{0c}\u{0}é😀").canonical, #""\u0001\u001f\#u{7f}/\"\\\n\r\t\u0008\u000c\u0000é😀""#)
        XCTAssertEqual(JSONValue.canonical("a/b"), #""a/b""#)
        XCTAssertEqual(JSONValue.canonical(nil), "null")
        XCTAssertEqual(JSONValue.canonical(NSNull()), "null")
        XCTAssertEqual(JSONValue.canonical([String: Any]()), "{}")
        XCTAssertEqual(JSONValue.canonical([Any]()), "[]")
        XCTAssertEqual(JSONValue.array([]).canonical, "[]")
        XCTAssertEqual(JSONValue.object([:]).canonical, "{}")
        XCTAssertEqual(JSONValue.array([.null, .bool(true), .bool(false), .object(["b": .array([]), "a": .null])]).canonical, #"[null,true,false,{"a":null,"b":[]}]"#)
        // What is none of JSON's kinds is written as the string that describes it.
        struct Thing: CustomStringConvertible { var description: String { "a\"b" } }
        XCTAssertEqual(JSONValue.canonical(["x": Thing()]), #"{"x":"a\"b"}"#)
    }

    // MARK: Booleans

    func testBooleansAreToldFromNumbers() throws {
        XCTAssertTrue(NSNumber(value: true).isJSONBoolean); XCTAssertTrue(NSNumber(value: false).isJSONBoolean)
        for number in [NSNumber(value: 1), NSNumber(value: 0), NSNumber(value: 1.0), NSNumber(value: 0.0), NSNumber(value: Int8(1)), NSNumber(value: Int8(0)),
                       NSNumber(value: UInt8(1)), NSNumber(value: Int64(1)), NSNumber(value: Float(1)), NSNumber(value: -1)] {
            XCTAssertFalse(number.isJSONBoolean, "\(number) of type \(String(cString: number.objCType))")
        }
        let read = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("[true,false,1,0,1.0,0.0,1e0]".utf8)) as? [Any])
        XCTAssertEqual(read.map { ($0 as? NSNumber)?.isJSONBoolean }, [true, true, false, false, false, false, false])
        let made: [Any] = [true, false, 1, 0, 1.5, Int8(1), UInt8(0)]
        XCTAssertEqual(made.map { ($0 as? NSNumber)?.isJSONBoolean }, [true, true, false, false, false, false, false])
        XCTAssertEqual(JSONValue.canonical(["yes": true, "no": false, "one": 1, "zero": 0, "small": Int8(1)] as [String: Any]),
                       #"{"no":false,"one":1,"small":1,"yes":true,"zero":0}"#)
        XCTAssertEqual(JSONValue.canonical(read), "[true,false,1,0,1,0,1]")
    }

    // MARK: Two readers, one form

    /// Foundation's tree beside ours. Everything has to agree but the last bits of a number spelled with more than 17
    /// characters, which Foundation does not read exactly on every system; those are returned, not failed.
    private func compare(_ ours: JSONValue, _ theirs: Any, _ path: String, into inexact: inout [String]) {
        switch (ours, theirs) {
        case (.null, is NSNull): break
        case (.bool(let flag), let number as NSNumber) where number.isJSONBoolean: XCTAssertEqual(flag, number.boolValue, path)
        case (.string(let text), let other as String): XCTAssertEqual(text, other, path)
        case (.number(let spelling), let number as NSNumber) where !number.isJSONBoolean:
            guard let exact = Double(spelling) else { return XCTFail("\(path): \(spelling)") }
            if number.doubleValue != exact {
                XCTAssertGreaterThan(spelling.utf8.count, 17, "\(path): \(spelling) read as \(number.doubleValue)")
                XCTAssertEqual(number.doubleValue, exact, accuracy: abs(exact) * 1e-15, "\(path): \(spelling)")
                inexact.append("\(path) \(spelling) read as \(number.doubleValue) (\(type(of: number)))")
            }
        case (.array(let items), let list as [Any]):
            XCTAssertEqual(items.count, list.count, path)
            for (index, pair) in zip(items, list).enumerated() { compare(pair.0, pair.1, "\(path)[\(index)]", into: &inexact) }
        case (.object(let fields), let object as [String: Any]):
            XCTAssertEqual(fields.keys.sorted(), object.keys.sorted(), path)
            for (name, value) in fields { if let other = object[name] { compare(value, other, "\(path).\(name)", into: &inexact) } }
        default: XCTFail("\(path): \(ours) against \(type(of: theirs))")
        }
    }

    /// Every JSON file the repository's tests feed on, read by this reader and by JSONSerialization. The same tree,
    /// and where Foundation read every number exactly, the same canonical form byte for byte.
    func testThisReaderAndFoundationReadTheSameTree() throws {
        var files = try FileManager.default.contentsOfDirectory(at: Self.root.appendingPathComponent("Tests/Fixtures"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        files += ["ui/src/preview/keyFacts.fixture.json", "locales/zh-Hans.json", "locales/en.json"].map { Self.root.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        files.sort { $0.path < $1.path }
        XCTAssertFalse(files.isEmpty, "no JSON files under Tests/Fixtures")
        for file in files {
            let data = try Data(contentsOf: file)
            let value = try JSONValue.parse(data, depth: 64)
            let theirs = try JSONSerialization.jsonObject(with: data)
            var inexact: [String] = []
            compare(value, theirs, "$", into: &inexact)
            let ours = value.canonical
            if inexact.isEmpty { XCTAssertTrue(ours == JSONValue.canonical(theirs), "\(file.lastPathComponent): the two canonical forms differ") }
            XCTAssertEqual(try JSONValue.parse(ours, depth: 64).canonical, ours, "\(file.lastPathComponent): the canonical form reads back as itself")
            print("CANONICAL \(file.lastPathComponent) \(ours.utf8.count) \(SHA256.hex(ours.utf8)) foundation-inexact=\(inexact.count)")
            for line in inexact.prefix(6) { print("INEXACT \(file.lastPathComponent) \(line)") }
        }
    }

    /// A number written with more digits than a Double holds is still read to the nearest Double: the reader goes by
    /// the spelling. (Foundation on Windows is off by a unit in the last place for these; the lines printed here say
    /// what the Foundation of the system running the test does.)
    func testLongSpellingsAreReadToTheNearestDouble() throws {
        let cases: [(String, String)] = [
            ("0.30000000000000004", "0.30000000000000004"), ("0.1000000000000000055511151231257827", "0.1"), ("3.1415926535897931", "3.141592653589793"),
            ("-3.141592653589793", "-3.141592653589793"), ("0.12345678901234567", "0.12345678901234566"), ("-0.4750000000000001", "-0.4750000000000001"),
            ("1.2345678901234567e-5", "1.2345678901234568e-05"), ("2.2250738585072014e-308", "2.2250738585072014e-308"),
            ("0.000001234567890123", "1.234567890123e-06"), ("123456.78901234567", "123456.78901234567"), ("0.69999999999999996", "0.7"),
            ("179769313486231570000000000000000000000", "1.7976931348623156e+38"), ("0.3", "0.3"), ("0.3000000000000000", "0.3"),
        ]
        for (spelling, expected) in cases {
            XCTAssertEqual(try JSONValue.parse(spelling).canonical, expected, spelling)
            let read = (try? JSONSerialization.jsonObject(with: Data("[\(spelling)]".utf8)) as? [Any])?.first as? NSNumber
            let exact = Double(spelling)
            print("FOUNDATION \(spelling) (\(spelling.utf8.count) characters) read as \(read.map { "\($0.doubleValue) \(type(of: $0))" } ?? "refused")\(read?.doubleValue == exact ? "" : " -- not the nearest, which is \(exact.map { "\($0)" } ?? "?")")")
        }
    }
}
