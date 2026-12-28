import XCTest
@testable import DSRuntime

final class HapticPresetsTests: XCTestCase {
    private func data(trigger: [String: Any]? = nil, pulses: [[String: Any]] = [],
                      name: String = "sample", feel: String = "样本", purpose: String = "测试") throws -> Data {
        try JSONSerialization.data(withJSONObject: [["name": name, "feel": feel, "purpose": purpose,
            "trigger": trigger as Any? ?? NSNull(), "pulses": pulses]])
    }
    private func bytes(_ trigger: [String: Any]) throws -> [UInt8]? {
        try HapticPresets(json: data(trigger: trigger)).preset(named: "sample").triggerBytes()
    }
    private func block(_ prefix: [UInt8]) -> [UInt8] {
        prefix + Array(repeating: 0, count: 11 - prefix.count)
    }

    func testBuiltInNamesAreUniqueDescribedAndAllEffectsValidate() throws {
        let catalog = HapticPresets.builtIn
        XCTAssertEqual(catalog.names.count, 39)
        XCTAssertEqual(Set(catalog.names), Set(["tutorial-tick", "tutorial-success", "tutorial-fail", "tutorial-clear", "confirm-wall", "damped-wall", "light-feedback",
            "click", "recording-pulse", "speech-enter", "speech-release", "speech-estimated", "macro-texture",
            "toggle-on", "toggle-off", "agent-done", "agent-approval", "agent-error", "pad-section-step", "pad-drawer-pull",
            "audition-soft-resistance", "audition-medium-resistance", "audition-heavy-resistance",
            "audition-early-wall", "audition-middle-wall", "audition-late-wall", "audition-rising-ramp",
            "audition-falling-ramp", "audition-slow-vibration", "audition-vibration-15hz", "audition-vibration-30hz",
            "audition-spring", "audition-detent", "audition-bow", "audition-galloping-heartbeat",
            "audition-galloping-wide", "audition-galloping", "audition-machine-slow", "audition-machine"]))
        XCTAssertEqual(Set(catalog.names).count, catalog.names.count)
        XCTAssertThrowsError(try catalog.preset(named:"scroll-slope"))
        for name in catalog.names {
            let preset = try catalog.preset(named: name)
            XCTAssertEqual(preset.name, name)
            XCTAssertFalse(preset.feel.isEmpty)
            XCTAssertFalse(preset.purpose.isEmpty)
            if let bytes = try preset.triggerBytes() { XCTAssertEqual(bytes.count, 11) }
        }
        XCTAssertThrowsError(try catalog.preset(named: "missing")) {
            XCTAssertTrue(String(describing: $0).contains("missing"))
        }
    }

    func testOriginalMotorPresetsKeepTheirExactPublicTimelines() throws {
        let originals: [String: [[Double]]] = [
            "click": [[0,35,80,130]], "speech-enter": [[0,150,255,180]],
            "speech-release": [[0,40,210,140],[100,40,210,140]],
            "speech-estimated": [[0,20,70,90],[90,35,110,130],[180,60,150,160]],
            "macro-texture": [[0,45,130,35],[110,45,35,110]],
            "toggle-on": [[0,260,255,200]], "toggle-off": [[0,120,230,150],[210,120,230,150],[420,120,230,150]]
        ]
        for (name, expected) in originals {
            let preset = try HapticPresets.builtIn.preset(named: name)
            XCTAssertNil(preset.trigger)
            XCTAssertEqual(preset.pulses.map { [$0.atMS, $0.durationMS, Double($0.strong), Double($0.weak)] }, expected, name)
        }
    }

    func testPublicParameterFamiliesProduceFixedUSBEffectBlocks() throws {
        // Fixed reference bytes, independent of the encoder under test.
        let cases: [([String: Any], [UInt8])] = [
            (["kind": "off"], block([0])),
            (["kind": "feedback", "position": 2, "strength": 2], block([0x21,252,3,64,146,36,9])),
            (["kind": "weapon", "start": 3, "end": 6, "strength": 8], block([0x25,72,0,7])),
            (["kind": "vibration", "position": 2, "amplitude": 1, "frequencyHz": 8],
             [0x26,252,3,0,0,0,0,0,0,8,0]),
            (["kind": "slope", "start": 2, "end": 8, "startStrength": 1, "endStrength": 5],
             block([0x21,252,3,0,18,109,36])),
            (["kind": "multiPosition", "strengths": [0,0,1,2,3,7,8,0,0,0]],
             block([0x21,124,0,0,34,31,0]))
        ]
        for (parameters, expected) in cases { XCTAssertEqual(try bytes(parameters), expected, "\(parameters)") }
    }

    func testAgentPresetsKeepTheirCompleteApprovedParametersAndDurations() throws {
        let cases: [(String, Double, [[Double]])] = [
            ("agent-done",2285,[[0,13,204,51],[13,17,204,77],[30,13,179,77],[220,30,230,26],[255,30,255,0],
                [1000,13,204,51],[1013,17,204,77],[1030,13,179,77],[1220,30,230,26],[1255,30,255,0],
                [2000,13,204,51],[2013,17,204,77],[2030,13,179,77],[2220,30,230,26],[2255,30,255,0]]),
            ("agent-approval",1700,[[35,30,82,173],[430,30,128,128],[720,30,145,110],[930,30,176,79],
                [1085,30,204,51],[1242,30,211,34],[1385,30,210,31],[1544,30,210,31],[1670,30,255,0]]),
            ("agent-error",400,[[20,20,75,2],[40,20,147,6],[60,20,216,14],[80,20,235,20],[200,20,204,51],
                [220,20,199,56],[240,20,194,61],[260,20,189,66],[280,20,165,64],[300,20,134,57],
                [320,20,104,49],[340,20,76,39],[360,20,49,28],[380,20,24,15]])
        ]
        for (name, duration, expected) in cases {
            let preset = try HapticPresets.builtIn.preset(named: name)
            XCTAssertNil(preset.trigger, name)
            XCTAssertNil(try preset.triggerBytes(), name)
            XCTAssertEqual(preset.pulses.map { [$0.atMS,$0.durationMS,Double($0.strong),Double($0.weak)] }, expected, name)
            XCTAssertEqual(preset.pulses.map { $0.atMS + $0.durationMS }.max(), duration, name)
        }
    }

    func testParameterBoundariesAndZeroEffects() throws {
        XCTAssertEqual(try bytes(["kind":"feedback","position":9,"strength":8]), block([0x21,0,2,0,0,0,56]))
        XCTAssertEqual(try bytes(["kind":"weapon","start":2,"end":8,"strength":1]), block([0x25,4,1,0]))
        XCTAssertEqual(try bytes(["kind":"vibration","position":9,"amplitude":8,"frequencyHz":255]),
                       [0x26,0,2,0,0,0,56,0,0,255,0])
        for parameters: [String: Any] in [
            ["kind":"feedback","position":0,"strength":0],
            ["kind":"weapon","start":2,"end":8,"strength":0],
            ["kind":"vibration","position":0,"amplitude":0,"frequencyHz":255],
            ["kind":"vibration","position":0,"amplitude":8,"frequencyHz":0],
            ["kind":"multiPosition","strengths":Array(repeating:0,count:10)]
        ] { XCTAssertEqual(try bytes(parameters), block([0])) }
    }

    func testInvalidParametersFailBeforeAnyEncoding() throws {
        let invalid: [[String: Any]] = [
            ["kind":"unknown"], ["kind":"feedback","strength":2],
            ["kind":"feedback","position":-1,"strength":1],
            ["kind":"feedback","position":10,"strength":1],
            ["kind":"feedback","position":0,"strength":9],
            ["kind":"feedback","position":0,"strength":-1],
            ["kind":"feedback","position":0.5,"strength":1],
            ["kind":"feedback","position":0,"strength":1,"end":5],
            ["kind":"weapon","start":1,"end":8,"strength":8],
            ["kind":"weapon","start":8,"end":9,"strength":8],
            ["kind":"weapon","start":3,"end":3,"strength":8],
            ["kind":"weapon","start":3,"end":9,"strength":8],
            ["kind":"vibration","position":0,"amplitude":9,"frequencyHz":8],
            ["kind":"vibration","position":0,"amplitude":1,"frequencyHz":-1],
            ["kind":"vibration","position":0,"amplitude":1,"frequencyHz":256],
            ["kind":"slope","start":8,"end":2,"startStrength":1,"endStrength":5],
            ["kind":"slope","start":0,"end":9,"startStrength":0,"endStrength":5],
            ["kind":"slope","start":0,"end":9,"startStrength":1,"endStrength":9],
            ["kind":"multiPosition","strengths":Array(repeating:1,count:9)],
            ["kind":"multiPosition","strengths":Array(repeating:1,count:11)],
            ["kind":"multiPosition","strengths":[0,0,0,0,0,0,0,0,0,9]]
        ]
        for parameters in invalid {
            XCTAssertThrowsError(try HapticPresets(json: data(trigger: parameters)), "\(parameters)")
        }
    }

    func testExperimentalModesHaveExactElevenByteReferenceBlocks() throws {
        let cases: [([String:Any], [UInt8])] = [
            (["kind":"bow","start":0,"end":1,"strength":1,"snapForce":1], block([0x22,3,0,0])),
            (["kind":"bow","start":7,"end":8,"strength":8,"snapForce":8], block([0x22,128,1,63])),
            (["kind":"bow","start":1,"end":7,"strength":5,"snapForce":8], block([0x22,130,0,60])),
            (["kind":"galloping","start":0,"end":1,"firstFoot":0,"secondFoot":1,"frequency":1], block([0x23,3,0,1,1])),
            (["kind":"galloping","start":8,"end":9,"firstFoot":6,"secondFoot":7,"frequency":255], block([0x23,0,3,55,255])),
            (["kind":"galloping","start":2,"end":9,"firstFoot":1,"secondFoot":5,"frequency":20], block([0x23,4,2,13,20])),
            (["kind":"machine","start":0,"end":1,"amplitudeA":0,"amplitudeB":0,"frequency":1,"period":0], block([0x27,3,0,0,1,0])),
            (["kind":"machine","start":8,"end":9,"amplitudeA":7,"amplitudeB":7,"frequency":255,"period":255], block([0x27,0,3,63,255,255])),
            (["kind":"machine","start":1,"end":9,"amplitudeA":1,"amplitudeB":7,"frequency":35,"period":10], block([0x27,2,2,57,35,10]))
        ]
        for (parameters, expected) in cases { XCTAssertEqual(try bytes(parameters), expected, "\(parameters)") }
    }

    func testEveryExperimentalFieldRejectsMissingWrongTypeAndOutOfRange() throws {
        let families: [([String:Any], [String:ClosedRange<Int>])] = [
            (["kind":"bow","start":0,"end":8,"strength":4,"snapForce":4],
             ["start":0...8,"end":1...8,"strength":1...8,"snapForce":1...8]),
            (["kind":"galloping","start":0,"end":9,"firstFoot":0,"secondFoot":7,"frequency":20],
             ["start":0...8,"end":1...9,"firstFoot":0...6,"secondFoot":0...7,"frequency":1...255]),
            (["kind":"machine","start":0,"end":9,"amplitudeA":2,"amplitudeB":6,"frequency":30,"period":10],
             ["start":0...8,"end":1...9,"amplitudeA":0...7,"amplitudeB":0...7,"frequency":1...255,"period":0...255])
        ]
        for (base, ranges) in families {
            for (field, range) in ranges {
                var missing=base; missing.removeValue(forKey:field)
                XCTAssertThrowsError(try bytes(missing), "missing \(field)")
                for bad: Any in [range.lowerBound-1,range.upperBound+1,NSNull(),"3",0.5,true] {
                    var parameters=base; parameters[field]=bad
                    XCTAssertThrowsError(try bytes(parameters), "\(parameters)")
                }
            }
            var extra=base; extra["unexpected"]=1
            XCTAssertThrowsError(try bytes(extra))
            let endMax=ranges["end"]!.upperBound
            for start in 0...8 { for end in 1...endMax where start >= end {
                var invalid=base; invalid["start"]=start; invalid["end"]=end
                XCTAssertThrowsError(try bytes(invalid), "\(invalid)")
            } }
            if base["kind"] as? String == "galloping" {
                for first in 0...6 { for second in 0...7 where first >= second {
                    var invalid=base; invalid["firstFoot"]=first; invalid["secondFoot"]=second
                    XCTAssertThrowsError(try bytes(invalid), "\(invalid)")
                } }
            }
        }
    }

    func testNewPresetsAreTriggerOnlyAndDescribed() throws {
        let names=HapticPresets.builtIn.names.filter { $0.hasPrefix("audition-") }
        XCTAssertEqual(names.count,19)
        for name in names {
            let preset=try HapticPresets.builtIn.preset(named:name)
            XCTAssertEqual(try preset.triggerBytes()?.count,11)
            XCTAssertTrue(preset.pulses.isEmpty)
            XCTAssertTrue(preset.purpose.contains("尚未绑定功能"))
        }
    }

    func testMalformedCatalogAndMotorTimelineAreRejected() throws {
        for text in ["{", "null", "{}", "[{}]", "[NaN]"] {
            XCTAssertThrowsError(try HapticPresets(json: Data(text.utf8)), text)
        }
        for (name,feel,purpose) in [("","样本","测试"),("sample","","测试"),("sample","样本","")] {
            XCTAssertThrowsError(try HapticPresets(json:data(name:name,feel:feel,purpose:purpose)))
        }
        let valid = try JSONSerialization.jsonObject(with:data()) as! [[String:Any]]
        XCTAssertThrowsError(try HapticPresets(json:JSONSerialization.data(withJSONObject:valid+valid)))
        let invalid: [[[String: Any]]] = [
            [["atMS":-1,"durationMS":20,"strong":1,"weak":1]],
            [["atMS":0,"durationMS":0,"strong":1,"weak":1]],
            [["atMS":0,"durationMS":20,"strong":-1,"weak":1]],
            [["atMS":0,"durationMS":20,"strong":1,"weak":256]],
            [["atMS":0,"durationMS":20,"strong":1,"weak":1],["atMS":19,"durationMS":1,"strong":1,"weak":1]],
            [["atMS":20,"durationMS":1,"strong":1,"weak":1],["atMS":0,"durationMS":1,"strong":1,"weak":1]]
        ]
        for pulses in invalid { XCTAssertThrowsError(try HapticPresets(json:data(pulses:pulses))) }
        XCTAssertNoThrow(try HapticPresets(json:data(pulses:[
            ["atMS":0,"durationMS":20,"strong":0,"weak":255],
            ["atMS":20,"durationMS":1,"strong":255,"weak":0]])))
    }
}
