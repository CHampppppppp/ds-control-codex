# AHAP 示例文件(来自 Apple 的 unityplugins)

这些是 Apple 官方仓库 [apple/unityplugins](https://github.com/apple/unityplugins) 里 `Apple.CoreHaptics` Unity 插件自带的示例触觉文件,许可证 **Apache-2.0**(见同目录 `apple-unityplugins/LICENSE.txt`)。文件内容未做任何修改。

- 来源提交:`96e4a044572450e9e02757900d2b1d2a390016de`
- 路径:`plug-ins/Apple.CoreHaptics/Apple.CoreHaptics_Unity/Assets/Apple.CoreHaptics/Demos/SampleAHAPs/{Effects,Ricochet}/`
- 用途:① 给 AHAP 转换工具(任务 R)做真实格式的测试输入;② 转换完成后直接上手体验、验证手感。
- 仅 21 个 `.ahap`;其中带 `AudioCustom` 事件的会引用音频文件(`EventWaveformPath`),那些音频文件没有收录,转换时音频事件会被忽略。

## 真实文件和教科书格式的两点差别(已核对 21 个文件)

1. **有 7 个文件不是严格的 JSON**:对象或数组末尾带**多余的逗号**(trailing comma),严格解析会报错。Apple 的 Core Haptics 能读,所以转换工具也必须容忍。表里“严格 JSON”一列为 ✗ 的就是这些。
2. 所有文件顶层都有 `Metadata`(带 `Description`),其余结构与 Apple 文档一致:事件字段是 `Time`、`EventType`、`EventParameters`、持续事件的 `EventDuration`;参数是 `ParameterID` + `ParameterValue`;曲线是 `ParameterCurve`(`ParameterID`、`Time`、`ParameterCurveControlPoints`,控制点为 `Time` + `ParameterValue`)。这批文件里没有出现动态 `Parameter` 条目,也没有 `Duration`、`Value` 的写法。

## 文件清单

| 文件 | 总时长(秒) | 触觉事件数 | 音频事件 | 参数曲线 | 严格 JSON | 说明(来自 Metadata) |
|---|---|---|---|---|---|---|
| Effects/Boing.ahap | 0.27 | 2 | 0 | 2 | ✓ | A continuous event tweaked by sloped parameter curves, emphasized by a precisely placed transient event, creating the feeling of a spring or rubberband |
| Effects/Bounce.ahap | 0.05 | 2 | 0 | 0 | ✗ | A transient hit with a short trailing continuous |
| Effects/Bouncing.ahap | 1.67 | 9 | 0 | 0 | ✗ | Repeat bounces with increasing tempo and decreasing sharpness |
| Effects/Close.ahap | 0.11 | 2 | 0 | 2 | ✗ | Increasing tension and friction, with an end transient |
| Effects/Heartbeats.ahap | 2.25 | 12 | 0 | 0 | ✓ | Three organic heartbeats over three seconds, made using precisely spaced transient events at varying parameters |
| Effects/Hit.ahap | 0.00 | 1 | 0 | 0 | ✓ | A single hit at full intensity |
| Effects/Inflate.ahap | 1.70 | 1 | 0 | 2 | ✓ | An effect that builds in sharpness and intensity |
| Effects/Jump.ahap | 0.44 | 3 | 0 | 2 | ✗ | A two step launch followed with a decaying continuous getting sharper |
| Effects/Open.ahap | 0.11 | 2 | 0 | 2 | ✗ | Start transient as a latch, followed with decreasing tension and friction |
| Effects/Oscillate.ahap | 3.00 | 2 | 0 | 1 | ✓ | A mixture of two continuous events, shifting the sharpness of one to create a smooth oscillating feel |
| Effects/Recharge.ahap | 1.50 | 1 | 0 | 1 | ✗ | Three cycles of replenishing continous effect using control points |
| Effects/Recoil.ahap | 0.40 | 2 | 0 | 2 | ✓ | A two part action-reaction effect |
| Effects/Spin.ahap | 1.11 | 2 | 0 | 2 | ✗ | A mixture of two continuous events, shifting the sharpness of one to create a crescendo oscillating feel |
| Ricochet/CollisionLarge.ahap | 0.00 | 1 | 1 | 0 | ✓ | Effect for the large ball colliding with a wall |
| Ricochet/CollisionShield.ahap | 0.00 | 1 | 1 | 0 | ✓ | Effect for the shielded ball colliding with a wall |
| Ricochet/CollisionSmall.ahap | 0.00 | 1 | 1 | 0 | ✓ | Effect for the small ball colliding with a wall |
| Ricochet/Grow.ahap | 0.60 | 1 | 1 | 1 | ✓ | Effect for growing the size of the ball |
| Ricochet/Implode.ahap | 1.00 | 1 | 1 | 2 | ✓ | Effect for imploding the ball |
| Ricochet/ShieldOn.ahap | 0.50 | 1 | 1 | 1 | ✓ | Effect for adding a shield to the ball using a continuous event |
| Ricochet/Spawn.ahap | 0.60 | 2 | 1 | 2 | ✓ | Effect for spawning the ball |
| Ricochet/Texture.ahap | 2.00 | 101 | 0 | 0 | ✓ | A sequence of low sharpness, tightly spaced transient events and parameter variations to create a gravel-like texture |
