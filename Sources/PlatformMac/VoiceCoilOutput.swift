// 经 USB 音频直驱 DualSense 音圈。
//
// XP-103：从 Sources/VoiceCoil 搬来（设备那一半进平台模块，design.md §1）；VoiceCoilSource 和 VoiceCoilError 留在 VoiceCoil。
// 搬的时候没有改一行逻辑。**这一步是在 Windows 上做的，这个文件没有在 Mac 上编译过。**
//
// 实测事实（macOS，USB）：
//   - 手柄是一个 4 输出声道、48 kHz 的音频设备。声道 1/2（下标 0/1）→ 耳机口或内置扬声器；
//     声道 3/4（下标 2/3）→ 左 / 右音圈。
//   - 4 声道格式必须用 `kAudioChannelLayoutTag_DiscreteInOrder | 4` 的离散布局；
//     `AVAudioFormat(standardFormatWithSampleRate:channels: 4)` 返回 nil。
//   - 设备主音量（element 0）不影响声道 3/4，触感路径不用碰音量。
//   - 音圈没感觉时，先查是否有程序发过「震动选择」0x02（见 OutputReport.swift），不是音量问题。

import AVFoundation
import CoreAudio
import VoiceCoil

public final class VoiceCoilOutput {
    public private(set) var deviceID: AudioObjectID?
    public private(set) var sampleRate: Double = 48_000
    public var isRunning: Bool { engine?.isRunning ?? false }

    private var engine: AVAudioEngine?
    private let source: VoiceCoilSource

    public init(source: VoiceCoilSource) {
        self.source = source
    }

    /// 找设备、建 4 声道输出并启动。已在运行则先停。
    public func start() throws {
        stop()
        guard let device = AudioDevices.dualSenseOutput() else { throw VoiceCoilError.noDevice }
        let engine = AVAudioEngine()
        var id = device
        let status = AudioUnitSetProperty(engine.outputNode.audioUnit!, kAudioOutputUnitProperty_CurrentDevice,
                                          kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioObjectID>.size))
        guard status == noErr else { throw VoiceCoilError.setDeviceFailed(status) }
        let hw = engine.outputNode.outputFormat(forBus: 0)
        guard hw.channelCount >= 4 else { throw VoiceCoilError.notEnoughChannels(Int(hw.channelCount)) }
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | hw.channelCount) else {
            throw VoiceCoilError.formatUnavailable
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: hw.sampleRate, channelLayout: layout)
        let source = self.source
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, abl in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            let n = Int(frameCount)
            for b in buffers { memset(b.mData, 0, Int(b.mDataByteSize)) }
            guard buffers.count >= 4 else { return noErr }
            func ch(_ i: Int) -> UnsafeMutablePointer<Float> { buffers[i].mData!.assumingMemoryBound(to: Float.self) }
            source.render(frames: n, coilLeft: ch(2), coilRight: ch(3), audioLeft: ch(0), audioRight: ch(1))
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.outputNode, format: format)
        do { try engine.start() } catch { throw VoiceCoilError.engineStart(String(describing: error)) }
        self.engine = engine
        self.deviceID = device
        self.sampleRate = hw.sampleRate
    }

    public func stop() {
        engine?.stop()
        engine = nil
        deviceID = nil
    }
}

/// Core Audio 设备查询。
public enum AudioDevices {
    /// 名称含「DualSense」且输出声道数 ≥ 4 的设备（USB 连接时才有）。
    public static func dualSenseOutput() -> AudioObjectID? {
        all().first { name($0).localizedCaseInsensitiveContains("dualsense") && outputChannels($0) >= 4 }
    }

    static func all() -> [AudioObjectID] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    public static func name(_ id: AudioObjectID) -> String {
        var a = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
                                           mElement: kAudioObjectPropertyElementMain)
        // 坑：用泛型读 CFString 会 SIGTRAP，必须按 Unmanaged 读。
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &ref) == noErr, let s = ref?.takeRetainedValue() else { return "" }
        return s as String
    }

    public static func outputChannels(_ id: AudioObjectID) -> Int {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeOutput,
                                           mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
            .reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
