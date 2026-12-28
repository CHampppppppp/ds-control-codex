import XCTest
import AHAPConversion
@testable import ds_pad

final class AHAPConverterTests: XCTestCase {
    func event(_ type: String = "HapticContinuous", time: Double = 0, duration: Double = 0.04,
               intensity: Double = 1, sharpness: Double = 0.5) -> [String: Any] {
        ["Event": ["EventType": type, "Time": time, "EventDuration": duration,
            "EventParameters": [["ParameterID": "HapticIntensity", "ParameterValue": intensity],
                                ["ParameterID": "HapticSharpness", "ParameterValue": sharpness]]]]
    }
    func parameter(_ id: String, _ value: Double, time: Double) -> [String: Any] {
        ["Parameter": ["ParameterID": id, "ParameterValue": value, "Time": time]]
    }
    func curve(_ id: String, time: Double = 0, points: [[Double]]) -> [String: Any] {
        ["ParameterCurve": ["ParameterID": id, "Time": time,
            "ParameterCurveControlPoints": points.map { ["Time": $0[0], "ParameterValue": $0[1]] }]]
    }
    func convert(_ pattern: [[String: Any]], options: ConversionOptions = .init()) throws -> ConversionResult {
        try convertText(String(decoding: JSONSerialization.data(withJSONObject: ["Pattern": pattern]), as: UTF8.self), options: options)
    }
    func convertText(_ text: String, options: ConversionOptions = .init()) throws -> ConversionResult {
        let result = try AHAPConverter.convert(Data(text.utf8), name: "test", feel: "样本", purpose: "验证", options: options)
        XCTAssertNoThrow(try HapticPresets(json: result.json))
        return result
    }
    func rows(_ result: ConversionResult) -> [[Int]] {
        result.pulses.map { [$0.atMS, $0.durationMS, $0.strong, $0.weak] }
    }

    func testTransientMappingDefaultsAndMonotonicControls() throws {
        XCTAssertEqual(rows(try convert([event("HapticTransient")], options: .init(gain: 0.5))), [[0,30,64,64]])
        XCTAssertEqual(ConversionOptions().gain, 1.5)
        XCTAssertEqual(rows(try convert([event("HapticTransient")])), [[0,30,128,128]])
        for power in [0.25, 1, 4] {
            var previousStrong = 256, previousWeak = -1
            for sharpness in stride(from: 0.0, through: 1, by: 0.1) {
                let pulse = try XCTUnwrap(convert([event(sharpness: sharpness)], options: .init(gain: 1, sharpnessPower: power)).pulses.first)
                XCTAssertLessThanOrEqual(pulse.strong, previousStrong)
                XCTAssertGreaterThanOrEqual(pulse.weak, previousWeak)
                previousStrong = pulse.strong; previousWeak = pulse.weak
            }
        }
        for intensity in [0.0, 0.2, 0.5, 1] {
            let result = try convert([event(intensity: intensity, sharpness: 0)], options: .init(gain: 1))
            XCTAssertEqual(result.pulses.first?.strong ?? 0, Int((255 * intensity).rounded()))
            XCTAssertEqual(result.pulses.first?.weak ?? 0, 0)
        }
    }

    func testContinuousCurveUsesRelativeTimeAndMultiplicativeIntensity() throws {
        let result = try convert([event(time: 0.1, duration: 0.06, intensity: 0.8, sharpness: 0),
            curve("HapticIntensityControl", time: 0.1, points: [[0,0],[0.04,1],[0.06,0]])], options: .init(gain: 1))
        XCTAssertEqual(rows(result), [[120,20,102,0],[140,20,204,0]])
    }

    func testSharpnessIsAdditiveAndOnlyAffectsContinuousEvents() throws {
        let control = parameter("HapticSharpnessControl", 0.5, time: 0)
        XCTAssertEqual(rows(try convert([event(sharpness: 0.25), control], options: .init(gain: 1))), [[0,40,64,191]])
        XCTAssertEqual(rows(try convert([event("HapticTransient", sharpness: 0.25), control], options: .init(gain: 1))), [[0,30,191,64]])
        let clipped = try convert([event(sharpness: 0.8), control], options: .init(gain: 1))
        XCTAssertEqual(rows(clipped), [[0,40,0,255]])
        XCTAssertGreaterThan(clipped.report.saturatedSamples, 0)
        XCTAssertEqual(clipped.report.clampedValues, 0)
    }

    func testNewControlPermanentlyTakesOverWithPatternOrderTies() throws {
        let result = try convert([event(duration: 0.1, sharpness: 0),
            curve("HapticIntensityControl", points: [[0,1],[0.08,0]]),
            parameter("HapticIntensityControl", 0.4, time: 0.02),
            curve("HapticIntensityControl", time: 0.04, points: [[0,0.2],[0.02,0.6]]),
            parameter("HapticIntensityControl", 0.8, time: 0.04)], options: .init(gain: 1))
        XCTAssertEqual(rows(result), [[0,20,255,0],[20,20,102,0],[40,60,204,0]])
        let held = try convert([event(duration: 0.08, sharpness: 0),
            curve("HapticIntensityControl", time: 0.02, points: [[0.02,0.2],[0.03,0.6]])], options: .init(gain: 1))
        XCTAssertEqual(rows(held), [[0,20,255,0],[20,30,51,0],[50,30,153,0]])
    }

    func testOverlapChannelMaxMergeAndSilenceGaps() throws {
        let result = try convert([event(duration: 0.04, intensity: 0.8, sharpness: 0),
            event(time: 0.02, duration: 0.04, intensity: 0.6, sharpness: 1),
            event(time: 0.08, duration: 0.02, intensity: 0.8, sharpness: 0)], options: .init(gain: 1))
        XCTAssertEqual(rows(result), [[0,20,204,0],[20,20,204,153],[40,20,0,153],[80,20,204,0]])
        XCTAssertEqual(rows(try convert([event(),event()], options: .init(gain: 0.5))), [[0,40,64,64]])
    }

    func testOriginalCurveTimesSurviveMillisecondBoundaryCollisions() throws {
        let result = try convert([event(duration: 0.003, sharpness: 0),
            curve("HapticIntensityControl", points: [[0.0001,0],[0.0004,1],[0.002,0]])], options: .init(gain: 1))
        XCTAssertEqual(rows(result), [[2,1,0,0]].filter { $0[2] != 0 })
        // At 1ms a curve point creates a boundary; interpolation uses raw seconds, not rounded points.
        let fractional = try convert([event(duration: 0.003, sharpness: 0),
            curve("HapticIntensityControl", points: [[0.0001,0],[0.0004,1],[0.0014,0.5],[0.002,0]])], options: .init(gain: 1))
        XCTAssertEqual(rows(fractional), [[1,1,179,0]])
        XCTAssertThrowsError(try convert([event(), curve("HapticIntensityControl", points: [[0.001,0],[0.001,1]])]))
    }

    func testRoundingBoundariesShortDurationsAndOriginalLimitValidation() throws {
        XCTAssertEqual(rows(try convert([event(time: 0.0005, duration: 0.0001, sharpness: 0)], options: .init(gain: 1))), [[1,1,255,0]])
        XCTAssertEqual(rows(try convert([event(time: 0.019, duration: 0.003, sharpness: 0)], options: .init(gain: 0.5))), [[19,3,128,0]])
        XCTAssertEqual(rows(try convert([event(duration: 0)])), [])
        XCTAssertThrowsError(try convert([event(time: -0.00001)]))
        XCTAssertThrowsError(try convert([event(time: 4.9996, duration: 0.0005)]))
        XCTAssertThrowsError(try convert([event("HapticTransient", time: 4.98)]))
        XCTAssertNoThrow(try convert([event(time: 4.96, duration: 0.04)]))
        XCTAssertNoThrow(try convert([event(time: 0.1, duration: 0.2)], options: .init(maxDurationMS: 300)))
        XCTAssertNoThrow(try convert([event(time: 1.003, duration: 0)], options: .init(maxDurationMS: 1003)))
        XCTAssertThrowsError(try convert([event(time: 0.30000000000000004, duration: 0)], options: .init(maxDurationMS: 300)))
    }

    func testAliasesDuplicatesClampsAndUnknownContentAreReported() throws {
        let text = #"{"Pattern":[{"Event":{"EventType":"HapticContinuous","Duration":0.01,"EventDuration":0.02,"extra":{"x":1,"x":2},"EventParameters":[{"ParameterID":"HapticIntensity","ParameterValue":0.2},{"ParameterID":"HapticIntensity","ParameterValue":1.5,"Value":0.1},{"ParameterID":"HapticSharpness","Value":-0.2},{"ParameterID":"AttackTime","Value":0.4}]}}],"Metadata":{"x":1,"x":2},"Version":1}"#
        let result = try convertText(text, options: .init(gain: 1))
        XCTAssertEqual(rows(result), [[0,20,255,0]])
        XCTAssertEqual(result.report.clampedValues, 2)
        for word in ["Metadata", "extra", "Duration", "Value", "AttackTime"] {
            XCTAssertTrue(result.report.ignored.joined().contains(word), word)
        }
        XCTAssertEqual(rows(try convertText(#"{"Pattern":[{"Event":{"EventType":"HapticContinuous","Duration":0.02,"EventParameters":[{"ParameterID":"HapticIntensity","Value":0.5}]}}]}"#, options: .init(gain: 0.5))), [[0,20,32,32]])
    }

    func testEmptyPatternFailsButSilentAndIgnoredPatternsKeepDuration() throws {
        XCTAssertThrowsError(try convert([]))
        for pattern in [[event(intensity: 0)], [event("AudioContinuous", duration: 0.5)],
                        [parameter("AudioVolumeControl", 0.5, time: 0.2)]] {
            let result = try convert(pattern)
            XCTAssertTrue(result.pulses.isEmpty)
            XCTAssertNotNil(result.report.emptyReason)
        }
        XCTAssertEqual(try convert([event("AudioContinuous", duration: 0.5)]).report.durationMS, 500)
        XCTAssertThrowsError(try convert([event("AudioContinuous", duration: 6)]))
    }

    func testUnknownEventsAndControlsIgnoreAllInternalSemantics() throws {
        let result = try convertText(#"{"Pattern":[{"Event":{"EventType":"FutureEvent","Time":-1,"Time":"bad","EventDuration":null}},{"Parameter":{"ParameterID":"FutureControl","Time":"bad","Time":-1,"ParameterValue":1e999}},{"ParameterCurve":{"ParameterID":"AudioVolumeControl","Time":-1,"ParameterCurveControlPoints":false}}]}"#)
        XCTAssertTrue(result.pulses.isEmpty)
        XCTAssertEqual(result.report.durationMS, 0)
        XCTAssertTrue(result.report.text.contains("输出终点 0ms"))
        XCTAssertTrue(result.report.ignored.joined().contains("FutureEvent"))
        XCTAssertTrue(result.report.ignored.joined().contains("FutureControl"))
        XCTAssertThrowsError(try convertText(#"{"Pattern":[{"Event":{"EventType":"AudioContinuous","Time":-1}}]}"#))
    }

    func testRoundedControlTakeoverUsesPatternOrderAgainstRawTimeOrder() throws {
        let result = try convert([event(duration: 0.02, sharpness: 0),
            parameter("HapticIntensityControl", 0.2, time: 0.0004),
            parameter("HapticIntensityControl", 0.8, time: 0.0001)], options: .init(gain: 1))
        XCTAssertEqual(rows(result), [[0,20,204,0]])
        XCTAssertTrue(result.report.text.contains("输出终点 20ms"))
        let curveWins = try convert([event(duration: 0.02, sharpness: 0),
            parameter("HapticIntensityControl", 0.2, time: 0.0004),
            curve("HapticIntensityControl", time: 0.0001, points: [[0,0.8]])], options: .init(gain: 1))
        XCTAssertEqual(rows(curveWins), [[0,20,204,0]])
    }

    func testTrailingCommasEscapedStringsAndKnownDuplicateKeys() throws {
        let result = try AHAPConverter.convert(Data(#"{"Pattern":[{"Event":{"EventType":"HapticTransient",},},],"odd":{"a":1,"a":2},}"#.utf8), name: "a,}\"\\", feel: "f", purpose: "p")
        XCTAssertEqual(try HapticPresets(json: result.json).names, ["a,}\"\\"])
        for text in [#"{"Pattern":[{"Event":{"EventType":"HapticTransient","Time":0,"Time":1}}]}"#,
                     #"{"Pattern":[{"Event":{"EventType":"HapticTransient"}}],"Pattern":[]}"#] {
            XCTAssertThrowsError(try convertText(text))
        }
    }

    func testMalformedTypesNonFiniteAndNegativeInputsFailReadably() throws {
        let invalid = ["{", "null", "{,}", #"{"Pattern":[,]}"#, #"{"Pattern":[{}],}"# + "x",
            #"{"Pattern":[]}"#, #"{}"#, #"{"Pattern":null}"#, #"{"Pattern":[{"Event":false}]}"#,
            #"{"Pattern":[{"Event":{"EventType":"HapticTransient","Time":true}}]}"#,
            #"{"Pattern":[{"Event":{"EventType":"HapticContinuous","EventDuration":-1}}]}"#,
            #"{"Pattern":[{"Event":{"EventType":"HapticTransient","Time":NaN}}]}"#,
            #"{"Pattern":[{"Event":{"EventType":"HapticTransient","Time":1e999}}]}"#,
            #"{"Pattern":[{"Parameter":{"ParameterID":"HapticIntensityControl","ParameterValue":"NaN"}}]}"#,
            #"{"Pattern":[{"ParameterCurve":{"ParameterID":"HapticIntensityControl","ParameterCurveControlPoints":[{"Time":-0.1}]}}]}"#,
            #"{"Pattern":[{"Event":{"EventType":"HapticContinuous","EventDuration":0.02,"Duration":"bad"}}]}"#]
        for text in invalid {
            XCTAssertThrowsError(try convertText(text), text) { XCTAssertFalse(String(describing: $0).isEmpty) }
        }
        for options in [ConversionOptions(gain: .nan), .init(gain: -1), .init(sharpnessPower: 0), .init(sampleMS: 9),
                        .init(transientMS: 0), .init(maxDurationMS: 0)] {
            XCTAssertThrowsError(try convert([event()], options: options))
        }
        XCTAssertThrowsError(try AHAPConverter.convert(Data(#"{"Pattern":[{}]}"#.utf8), name: " ", feel: "f", purpose: "p"))
    }
}
