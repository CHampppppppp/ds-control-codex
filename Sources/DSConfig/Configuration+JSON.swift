import DSBase
import Foundation

/// CFG-CORE: the strict reader every domain shares — one JSON parser that keeps number spelling and rejects duplicate
/// members, the error every check throws, the size limit and the safe file read. Domains parse their own blocks with
/// the small typed helpers at the end.
extension Configuration {
    /// `config.json` (and a page's whole configuration) at most 1 MiB (maintainer Q3, 2026-11-24; was 256 KiB).
    package static let maxBytes=1024*1024
    package struct Invalid:Error, CustomStringConvertible {
        package let description:String
        package let field:String,reason:String
        /// AC-CORE: the safety rule that refused it (`SafetyRules`), nil for an ordinary wrong value.
        package let rule:String?
        package init(_ field:String,_ reason:String,rule:String?=nil) {self.field=field;self.reason=reason;self.rule=rule;description=L10n.t("app.config.json.invalid.error", ["field": field, "reason": reason])}
    }
    /// XP-103: the file is read through DSBase (`Files.contents`: one open file, checked before and after, links
    /// followed, a pipe or a folder refused), the same on both systems; the messages are the ones it had.
    package static func read(_ path:String,optional:Bool,readBytes:Files.Reader) throws -> Data? {
        do {
            return try Files.contents(of:path,most:maxBytes,reader:readBytes)
        } catch let failure as Files.Failure {
            switch failure.kind {
            case .missing:
                // Distinguish an absent file/directory from a broken ancestor symlink. `facts` answers nil for "not
                // there" and throws for "could not look"; the two must stay apart (`try?` would flatten them into one
                // nil, and the walk would stop at the first missing folder: found on the Mac, XP-103 step f).
                if optional,isAbsent(path) {
                    var parent=Paths.parent(path)
                    while true {
                        let found:FileFacts?
                        do {found=try Files.facts(parent)} catch {throw Invalid(path,L10n.t("app.config.json.file.path.error"))}
                        if found != nil {break}
                        let up=Paths.parent(parent)
                        guard up != parent,!up.isEmpty else {throw Invalid(path,L10n.t("app.config.json.file.path.error"))}
                        parent=up
                    }
                    let target:FileFacts?
                    do {target=try Files.facts(parent,followLinks:true)} catch {target=nil}
                    if target?.kind == .folder {return nil}
                }
                throw Invalid(path,L10n.t("app.config.json.file.read.error", ["code": failure.code]))
            case .unopened: throw Invalid(path,L10n.t("app.config.json.file.read.error", ["code": failure.code]))
            case .notFile,.link: throw Invalid(path,L10n.t("app.config.json.file.regular.error"))
            case .tooLarge: throw Invalid(path,L10n.t("app.config.json.file.size.error"))
            case .changed: throw Invalid(path,L10n.t("app.config.json.file.changed.error"))
            case .io: throw Invalid(path,L10n.t("app.config.json.file.io.error"))
            }
        }
    }
    /// Nothing at `path`, not even a link: `facts` said "not there" (an error looking is not "absent").
    private static func isAbsent(_ path:String) -> Bool {
        do {return try Files.facts(path) == nil} catch {return false}
    }
    /// Tests only (AC-COVER B0): told every object read and the fields it may have, so the coverage test sees the
    /// whole structure the reader accepts. Nil in the App and `dsctl`.
    nonisolated(unsafe) package static var keyObserver:((_ path:String,_ keys:Set<String>) -> Void)?
    package static func object(_ value:JSON,_ path:String,keys:Set<String>) throws -> [String:JSON] {
        keyObserver?(path,keys)
        guard case .object(let fields)=value else {throw Invalid(path,L10n.t("app.config.json.object.shape.error"))}
        if let key=fields.keys.sorted().first(where:{!keys.contains($0)}) {throw Invalid(path+"."+key,L10n.t("app.config.json.object.unknownField.error"))}
        return fields
    }
    package indirect enum JSON {case object([String:JSON]),array([JSON]),string(String),number(String),bool(Bool),null
        package var text:String? {if case .string(let s)=self {return s};return nil}
        package var fields:[String:JSON]? {if case .object(let f)=self {return f};return nil}
    }
    /// Retain number spelling and reject duplicates before constructing the dictionary.
    package struct Parser {
        package let bytes:[UInt8];var i=0
        package init(_ data:Data) throws {
            guard data.count<=maxBytes else {throw Invalid("$",L10n.t("app.config.json.file.size.error"))}
            guard String(data:data,encoding:.utf8) != nil else {throw Invalid("$",L10n.t("app.config.json.syntax.utf8.error"))}
            bytes=Array(data)
        }
        package mutating func space() {while i<bytes.count && [9,10,13,32].contains(bytes[i]) {i += 1}}
        package mutating func parse() throws -> JSON {
            let v=try value(0,path:"$");space()
            guard i==bytes.count else {throw Invalid("$",L10n.t("app.config.json.syntax.trailing.error"))}
            return v
        }
        package mutating func take(_ b:UInt8)->Bool {space();if i<bytes.count,bytes[i]==b {i += 1;return true};return false}
        package mutating func string(_ path:String) throws -> String {
            space();let start=i
            guard i<bytes.count,bytes[i]==34 else {throw Invalid(path,L10n.t("app.config.json.syntax.stringExpected.error"))}
            i += 1
            while i<bytes.count {
                let b=bytes[i];i += 1
                if b==92 {guard i<bytes.count else {break};i += 1}
                else if b==34 {
                    let data=Data(bytes[start..<i])
                    guard let s=try? JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed) as? String else {throw Invalid(path,L10n.t("app.config.json.syntax.string.error"))}
                    return s
                }
            }
            throw Invalid(path,L10n.t("app.config.json.syntax.stringCut.error"))
        }
        package mutating func value(_ depth:Int,path:String) throws -> JSON {
            space()
            guard depth<=16 else {throw Invalid(path,L10n.t("app.config.json.syntax.depth.error"))}
            guard i<bytes.count else {throw Invalid(path,L10n.t("app.config.json.syntax.cut.error"))}
            if take(123) {
                var fields:[String:JSON]=[:]
                if take(125) {return .object(fields)}
                repeat {
                    let key=try string(path)
                    guard fields[key]==nil else {throw Invalid(path+"."+key,L10n.t("app.config.json.syntax.duplicate.error"))}
                    guard take(58) else {throw Invalid(path,L10n.t("app.config.json.syntax.colon.error"))}
                    fields[key]=try value(depth+1,path:path+"."+key)
                    if take(125) {return .object(fields)}
                    guard take(44) else {throw Invalid(path,L10n.t("app.config.json.syntax.comma.error"))}
                } while true
            }
            if take(91) {
                var items:[JSON]=[]
                if take(93) {return .array(items)}
                repeat {
                    items.append(try value(depth+1,path:path+"[\(items.count)]"))
                    if take(93) {return .array(items)}
                    guard take(44) else {throw Invalid(path,L10n.t("app.config.json.syntax.comma.error"))}
                } while true
            }
            if bytes[i]==34 {return .string(try string(path))}
            for (word,v) in [("true",JSON.bool(true)),("false",JSON.bool(false)),("null",JSON.null)] {
                let literal=Array(word.utf8)
                if bytes[i...].starts(with:literal) {i += literal.count;return v}
            }
            let start=i
            if i<bytes.count,bytes[i]==45 {i += 1}
            guard i<bytes.count else {throw Invalid(path,L10n.t("app.config.json.syntax.number.error"))}
            if bytes[i]==48 {i += 1}
            else {
                guard (49...57).contains(bytes[i]) else {throw Invalid(path,L10n.t("app.config.json.syntax.value.error"))}
                while i<bytes.count,(48...57).contains(bytes[i]) {i += 1}
            }
            if i<bytes.count,bytes[i]==46 {
                i += 1;let p=i
                while i<bytes.count,(48...57).contains(bytes[i]) {i += 1}
                guard i>p else {throw Invalid(path,L10n.t("app.config.json.syntax.fraction.error"))}
            }
            if i<bytes.count,[69,101].contains(bytes[i]) {
                i += 1
                if i<bytes.count,[43,45].contains(bytes[i]) {i += 1}
                let p=i
                while i<bytes.count,(48...57).contains(bytes[i]) {i += 1}
                guard i>p else {throw Invalid(path,L10n.t("app.config.json.syntax.exponent.error"))}
            }
            return .number(String(decoding:bytes[start..<i],as:UTF8.self))
        }
    }
    // Typed fields for the domain blocks: each throws `Invalid` at the field's own path.
    package static func bool(_ value:JSON,_ path:String) throws -> Bool {
        guard case .bool(let b)=value else {throw Invalid(path,L10n.t("app.config.json.bool.error"))}
        return b
    }
    /// A range's two ends for an error text (`{min}`, `{max}`), written the short way: 0.95, 10000.
    package static func span(_ range:ClosedRange<Double>) -> [String:Any] {
        ["min":String(format:"%g",range.lowerBound),"max":String(format:"%g",range.upperBound)]
    }
    package static func number(_ value:JSON,_ path:String,_ range:ClosedRange<Double>,integer:Bool=false) throws -> Double {
        guard case .number(let raw)=value,let n=Double(raw),n.isFinite,range.contains(n),!integer || Int(raw) != nil else {
            throw Invalid(path,L10n.t(integer ? "app.config.json.integer.error":"app.config.json.number.error",span(range)))
        }
        return n
    }
    package static func choice(_ value:JSON,_ path:String,_ options:[String]) throws -> String {
        guard let text=value.text,options.contains(text) else {throw Invalid(path,L10n.t("app.config.json.choice.error", ["options": options.joined(separator:" / ")]))}
        return text
    }
    package static func text(_ value:JSON,_ path:String,matching pattern:String,maxLength:Int) throws -> String {
        guard let text=value.text,text.count<=maxLength,text.range(of:pattern,options:.regularExpression) != nil else {throw Invalid(path,L10n.t("app.config.json.text.error"))}
        return text
    }
}
