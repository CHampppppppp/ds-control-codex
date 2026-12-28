// 音圈输出的两边共用的部分：音频线程调用的源，和打开输出时的错误。
//
// XP-103：设备的那一半（VoiceCoilOutput、AudioDevices，用 AVFoundation 和 Core Audio）搬进了 Sources/PlatformMac；
// 这两样留在这里，因为合成器（HapticSynth）实现前者，App 和测试用后者，它们不碰系统。

/// 音频线程每个回调块调用一次。四个缓冲区长度都是 `frames`，调用前已清零。
/// 实现必须是实时安全的：不分配内存、不加会长时间阻塞的锁、不做 I/O。
public protocol VoiceCoilSource: AnyObject {
    func render(frames: Int,
                coilLeft: UnsafeMutablePointer<Float>, coilRight: UnsafeMutablePointer<Float>,
                audioLeft: UnsafeMutablePointer<Float>, audioRight: UnsafeMutablePointer<Float>)
}

public enum VoiceCoilError: Error, Equatable {
    case noDevice                    // 没有 4 声道的 DualSense 输出（未插 USB，或走蓝牙）
    case setDeviceFailed(Int32)          // Core Audio 的 OSStatus（就是 Int32）
    case notEnoughChannels(Int)
    case formatUnavailable
    case engineStart(String)
}
