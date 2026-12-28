import Foundation

// AC-CORE: moved from HapticTrigger.swift (an old `{"kind": …}` trigger in a configuration is read through it).
/// USB effect parameters, validated before shifting or converting to bytes.
package struct HapticTrigger: Decodable {
    package let kind: String
    package let position: Int?, strength: Int?, start: Int?, end: Int?
    package let amplitude: Int?, frequencyHz: Int?, startStrength: Int?, endStrength: Int?
    package let strengths: [Int]?
    package let snapForce: Int?, firstFoot: Int?, secondFoot: Int?, frequency: Int?
    package let amplitudeA: Int?, amplitudeB: Int?, period: Int?
    private struct Key: CodingKey {
        package var stringValue: String; var intValue: Int? { nil }
        package init(stringValue: String) { self.stringValue=stringValue }
        package init?(intValue: Int) { return nil }
    }
    package init(from decoder: Decoder) throws {
        let c=try decoder.container(keyedBy:Key.self)
        func key(_ name:String) -> Key { Key(stringValue:name) }
        kind=try c.decode(String.self,forKey:key("kind"))
        let fields: [String]
        switch kind {
        case "off": fields=[]
        case "feedback": fields=["position","strength"]
        case "weapon": fields=["start","end","strength"]
        case "vibration": fields=["position","amplitude","frequencyHz"]
        case "slope": fields=["start","end","startStrength","endStrength"]
        case "multiPosition": fields=["strengths"]
        case "bow": fields=["start","end","strength","snapForce"]
        case "galloping": fields=["start","end","firstFoot","secondFoot","frequency"]
        case "machine": fields=["start","end","amplitudeA","amplitudeB","frequency","period"]
        default: throw HapticError(L10n.t("app.hapticTrigger.unknownKind.error", ["kind": kind]))
        }
        guard Set(c.allKeys.map(\.stringValue)) == Set(fields+["kind"]) else {
            throw HapticError(L10n.t("app.hapticTrigger.fields.error", ["kind": kind]))
        }
        func int(_ name:String) throws -> Int? { try c.decodeIfPresent(Int.self,forKey:key(name)) }
        position=try int("position"); strength=try int("strength")
        start=try int("start"); end=try int("end")
        amplitude=try int("amplitude"); frequencyHz=try int("frequencyHz")
        startStrength=try int("startStrength"); endStrength=try int("endStrength")
        strengths=try c.decodeIfPresent([Int].self,forKey:key("strengths"))
        snapForce=try int("snapForce"); firstFoot=try int("firstFoot"); secondFoot=try int("secondFoot")
        frequency=try int("frequency"); amplitudeA=try int("amplitudeA"); amplitudeB=try int("amplitudeB"); period=try int("period")
        func within(_ value:Int?,_ range:ClosedRange<Int>) -> Bool { value.map(range.contains) ?? false }
        let valid: Bool
        switch kind {
        case "off": valid=true
        case "feedback": valid=within(position,0...9) && within(strength,0...8)
        case "weapon": valid=within(start,2...7) && within(end,3...8) && start! < end! && within(strength,0...8)
        case "vibration": valid=within(position,0...9) && within(amplitude,0...8) && within(frequencyHz,0...255)
        case "slope": valid=within(start,0...8) && within(end,1...9) && start! < end! && within(startStrength,1...8) && within(endStrength,1...8)
        case "bow": valid=within(start,0...8) && within(end,1...8) && start! < end! && within(strength,1...8) && within(snapForce,1...8)
        case "galloping": valid=within(start,0...8) && within(end,1...9) && start! < end! && within(firstFoot,0...6) && within(secondFoot,0...7) && firstFoot! < secondFoot! && within(frequency,1...255)
        case "machine": valid=within(start,0...8) && within(end,1...9) && start! < end! && within(amplitudeA,0...7) && within(amplitudeB,0...7) && within(frequency,1...255) && within(period,0...255)
        default: valid=strengths?.count == 10 && strengths!.allSatisfy{(0...8).contains($0)}
        }
        guard valid else { throw HapticError(L10n.t("app.hapticTrigger.range.error", ["kind": kind])) }
    }

    package func bytes() -> [UInt8] {
        var block=Array(repeating:UInt8(0),count:11)
        if kind == "off" { return block }
        // Task S / Nielk1 public layout (MIT). Experimental, pending real-device validation.
        if ["bow","galloping","machine"].contains(kind) {
            let mask=(UInt16(1) << start!) | (UInt16(1) << end!)
            block[1]=UInt8(mask & 255); block[2]=UInt8(mask >> 8)
            switch kind {
            case "bow":
                block[0]=0x22; block[3]=UInt8((strength!-1) | ((snapForce!-1) << 3))
            case "galloping":
                block[0]=0x23; block[3]=UInt8(secondFoot! | (firstFoot! << 3)); block[4]=UInt8(frequency!)
            default:
                block[0]=0x27; block[3]=UInt8(amplitudeA! | (amplitudeB! << 3))
                block[4]=UInt8(frequency!); block[5]=UInt8(period!)
            }
            return block
        }
        if kind == "weapon" {
            guard strength! > 0 else { return block }
            let zones=(UInt16(1) << start!) | (UInt16(1) << end!)
            block[0]=0x25; block[1]=UInt8(zones & 255); block[2]=UInt8(zones >> 8); block[3]=UInt8(strength!-1)
            return block
        }
        var zones=Array(repeating:0,count:10)
        switch kind {
        case "feedback": for i in position!...9 { zones[i]=strength! }
        case "vibration":
            guard frequencyHz! > 0 else { return block }
            for i in position!...9 { zones[i]=amplitude! }
        case "multiPosition": zones=strengths!
        case "slope":
            for i in start!...9 {
                let t=Double(min(i,end!)-start!)/Double(end!-start!)
                zones[i]=Int((Double(startStrength!)+t*Double(endStrength!-startStrength!)).rounded())
            }
        default: break
        }
        var active:UInt16=0, packed:UInt32=0
        for (i,s) in zones.enumerated() where s>0 {
            active |= UInt16(1) << i; packed |= UInt32(s-1) << (3*i)
        }
        guard active != 0 else { return block }
        block[0]=kind == "vibration" ? 0x26:0x21
        block[1]=UInt8(active & 255); block[2]=UInt8(active >> 8)
        for i in 0..<4 { block[3+i]=UInt8((packed >> (8*i)) & 255) }
        if kind == "vibration" { block[9]=UInt8(frequencyHz!) }
        return block
    }
}
