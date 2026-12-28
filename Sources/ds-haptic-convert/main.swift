import Foundation
import AHAPConversion

let usage = """
用法: ds-haptic-convert input.ahap --name 名称 --feel 手感 --purpose 用途 [选项]
  --out 文件                 原子写入预设JSON；默认stdout
  --preview                  stderr文字时间线（无需手柄）
  --gain 数值                0…2，默认1.5
  --sharpness-power 数值      0.25…4，默认1
  --sample-ms 整数            ≥10，默认20
  --transient-ms 正整数       默认30
  --max-duration-ms 正整数    默认5000，超限报错
  --help                     显示帮助
输出是含一个预设的JSON数组，trigger=null；报告/预览写stderr。
"""

func execute(_ arguments: [String]) throws {
    if arguments == ["--help"] { print(usage); return }
    var values: [String: String] = [:], flags = Set<String>(), input: String?
    let options: Set<String> = ["--name","--feel","--purpose","--out","--gain","--sharpness-power","--sample-ms","--transient-ms","--max-duration-ms"]
    var index = 0
    while index < arguments.count {
        let argument = arguments[index]
        if argument == "--preview" {
            guard flags.insert(argument).inserted else { throw ConversionError("重复选项 \(argument)") }
        } else if argument.hasPrefix("--") {
            guard options.contains(argument) else { throw ConversionError("未知选项 \(argument)") }
            guard values[argument] == nil else { throw ConversionError("重复选项 \(argument)") }
            index += 1
            guard index < arguments.count, !arguments[index].hasPrefix("--") else { throw ConversionError("\(argument) 缺少值") }
            values[argument] = arguments[index]
        } else {
            guard input == nil else { throw ConversionError("只接受一个输入文件") }
            input = argument
        }
        index += 1
    }
    guard let input else { throw ConversionError("缺少输入文件；使用 --help 查看用法") }
    func required(_ key: String) throws -> String {
        guard let value = values[key], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConversionError("\(key) 必填且不得为空")
        }
        return value
    }
    func number(_ key: String, default fallback: Double) throws -> Double {
        guard let text = values[key] else { return fallback }
        guard let value = Double(text), value.isFinite else { throw ConversionError("\(key) 必须为有限数值") }
        return value
    }
    func integer(_ key: String, default fallback: Int) throws -> Int {
        guard let text = values[key] else { return fallback }
        guard let value = Int(text) else { throw ConversionError("\(key) 必须为整数且不可溢出") }
        return value
    }
    let name = try required("--name"), feel = try required("--feel"), purpose = try required("--purpose")
    let settings = try ConversionOptions(gain: number("--gain", default: 1.5), sharpnessPower: number("--sharpness-power", default: 1),
        sampleMS: integer("--sample-ms", default: 20), transientMS: integer("--transient-ms", default: 30),
        maxDurationMS: integer("--max-duration-ms", default: 5000))
    let data: Data
    do { data = try Data(contentsOf: URL(fileURLWithPath: input)) }
    catch { throw ConversionError("读取 \(input) 失败：\(error.localizedDescription)") }
    let result = try AHAPConverter.convert(data, name: name, feel: feel, purpose: purpose, options: settings)
    let diagnostics = Data((result.report.text + (flags.contains("--preview") ? result.preview : "")).utf8)
    if let output = values["--out"] {
        guard !output.isEmpty else { throw ConversionError("--out 路径不得为空") }
        do { try result.json.write(to: URL(fileURLWithPath: output), options: .atomic) }
        catch { throw ConversionError("写入 \(output) 失败：\(error.localizedDescription)") }
    } else {
        try FileHandle.standardOutput.write(contentsOf: result.json)
    }
    try FileHandle.standardError.write(contentsOf: diagnostics)
}

do { try execute(Array(CommandLine.arguments.dropFirst())) }
catch {
    try? FileHandle.standardError.write(contentsOf: Data("错误：\(error)\n".utf8))
    exit(1)
}
