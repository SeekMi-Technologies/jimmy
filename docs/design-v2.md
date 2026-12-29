# AirPods 健身训练伴侣 — 产品与技术设计稿（v2 定稿）

## TL;DR

做一个**全程不掏手机、绝不打断听歌**的 iOS 26 原生健身训练伴侣（首发目标设备：iPhone iOS 26+、AirPods 4、优先 Apple Music）。
一期只死磕一件事并做到 **SOTA**：**听歌时的主动动作提醒 + AirPods 头部手势起止控制 + 自动组间歇计时 + 边练边采集 60Hz IMU 数据**。
**核心架构拍板**：
- **彻底砍掉常开麦**：训练全程不开 AirPods 麦克风，Apple Music 零音质损失、零切路由卡顿。
- **头部手势优先**：高频起止 100% 走 AirPods 头部手势 + 锁屏兜底按钮；低频语音控制（如“多歇一分钟 / 跳过”）走系统 **Siri + App Intents**（硬件级唤醒、不抢麦）。
- **先真练攒数据，再上自动检停**：组间歇不再要求口述个数（计划中已预设）；Stage 2–3 先靠真实训练攒足 60Hz IMU 数据，Stage 4 直接上端侧 ML 自动检停。

---

## 一、核心交互与统一状态机

### 1. 两层动作模型（展示按组，执行展平）
- **计划/界面层（`ExerciseBlock`）**：按动作预定义组数、目标与间歇（例如：`引体向上 × 4 组，组间歇 120s，换动作间歇 180s`；热身项 `sets = 1, restSeconds = 0`）。
- **执行层（`WorkoutStep`）**：开练时自动展开成一维队列，状态机只跑这一套统一逻辑（热身因 `restSeconds == 0` 自动无缝进下一项）：
```text
WorkoutStep {
  exerciseName: String    // 如 "跳绳"、"引体向上"、"俯卧撑"、"Dips"、"肩部热身"
  setIndex: Int           // 当前第几组（如 2）
  totalSets: Int          // 总组数（如 4），供灵动岛显示 "2/4"
  kind: timed | reps      // 计时类 or 计次类（目标已在计划中预设）
  targetDuration: Int?    // 计时类目标秒数（可空）
  targetReps: Int?        // 计次类预设目标次数（可空）
  restSeconds: Int        // 组间歇秒数；为 0 时结束直接进下一项
}
```

### 2. 训练状态机（头部手势优先，含暂停态）

```text
[待开始 Ready]
   ├─ 休息倒计时归零：轻压音乐提醒下一项，不强制开练
   ├─ 多歇一会（Extra Time）：什么都不用做，自动进入超休计时（灵动岛显示 +0:15）；或 Siri 喊“多歇一分钟”
   ├─ 触发「开始」（窗口期单点头 / 锁屏点击）→ [训练中 Active]
   └─ 提前结束当前动作 / 跳过（窗口期摇头 / Siri“跳过”）→ 跳过该动作剩余组数，进下一动作

[训练中 Active]
   ├─ 后台静默录制 60Hz IMU 并打当前动作标签
   ├─ 计时类到点 → 轻提示音，自动进 [组间歇 Rest]（若 restSeconds == 0 直接进下一项）
   ├─ 主动结束（1s 内双点头 / 锁屏点击）→ 轻提示音，进 [组间歇 Rest]（3s 内摇头可撤销）
   └─ [Stage 4 数据齐备后接入] 端侧模型检测到停稳 2–3s → 轻声问“练完了吗？”（5s 内单点头进 Rest）

[组间歇 Rest]
   ├─ 灵动岛实时倒计时，后台保活（无需口述个数）
   ├─ 剩余 15s：短时轻提醒“还有 15 秒”
   ├─ 倒计时归零 → 回到下一组 [待开始 Ready]
   └─ 随时可提前触发「开始」（锁屏点击 / Siri）或 Siri 调整休息时长

[暂停 Paused]（任意状态可进入）
   ├─ 触发条件：摘下 AirPods、来电或系统音频中断（AVAudioSession interruption）
   ├─ 行为：冻结当前训练/休息计时与 IMU 录制
   └─ 恢复：重新戴回耳机或中断结束 → 轻提示“继续吗？”，单点头 / 锁屏点击恢复原状态
```

### 3. 灵动岛 / 锁屏 Live Activity（高颜值视觉重点）
- 锁屏不掏手机即可跑全程；扫一眼屏幕即可在灵动岛和锁屏看到：**当前动作、组数（如 `2/4`）、倒计时 / 超休 `+0:xx` / 暂停态**，并带兜底按钮一键推进状态。
- Stage 2 写 UI 前先出多套视觉方向稿确认，再落地 SwiftUI。

### 4. 明确不做（聚焦范围）
- 不做常开麦与自定义唤醒词。
- 不做组间歇口述计次（计划中已预定义）。
- 不做跳绳计数（智能跳绳已解决）。
- 不使用 iPhone 机身麦克风。
- 不做账号登录与云端强制同步（数据本地优先，与 Govinda 一致）。
- 动作识别不走 LLM，纯端侧轻量 ML。

---

## 二、不打断听歌的音频、后台保活与语音方案

### 1. 音频分级（纯播放模式，优先 Apple Music，兼容 Spotify）
- 训练全程保持**纯播放音频会话（`.playback`）**，永不切入录音模式，确保 Apple Music 空间音频与音质零损伤。
- **状态确认（高频）**：收到点头、开始休息、倒数 3-2-1 → 仅混入 **0.2–0.3s 轻提示音（chime）**，不压音乐。
- **动作/节点提醒（低频）**：如“引体第 2 组”“还有 15 秒” → 一句话 ≤6 字，通过 [`AVAudioSession.CategoryOptions.duckOthers`](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/duckothers) + `.mixWithOthers` 临时压低音乐 1.5s，播完立刻释放恢复原音量。
- **绝不注册 `MPRemoteCommandCenter`**，不抢占音乐 App 的切歌/暂停控制权。

### 2. 纯 iPhone 锁屏后台保活策略
- `CMHeadphoneMotionManager` 和倒计时在 iOS 上无独立后台权限，锁屏约 30s 后系统会挂起 App；纯 iPhone（无 Apple Watch）也不支持独立启动 `HKWorkoutSession` 保活。
- **方案**：开启 `UIBackgroundModes: audio`，训练期间持续播放极低开销的**静音音频流**（`.playback` + `.mixWithOthers`，平时不设 `.duckOthers`），维持 60Hz IMU 采集与倒计时运行且不干扰 Apple Music。

### 3. 语音分工（零常驻开麦）
- **高频起止**：全部走 AirPods 头部手势 + 锁屏兜底按钮，不碰麦克风。
- **低频调整指令（可选增强）**：走 **Siri + App Intents**（`AppShortcutsProvider`），如“Siri，[短App名] 多歇一分钟 / 跳过”。走 AirPods H2 硬件级唤醒，平时零开麦、零耗电，后台直接更新状态机与灵动岛。
- **练后复盘（Stage 3）**：训练结束后用户主动触发，用 iOS 26 原生离线 [`SpeechAnalyzer`](https://developer.apple.com/documentation/speech/speechanalyzer) 转写，不影响听歌。

### 4. 播报音色（可插拔 `VoicePromptEngine`）
- **Stage 1–2**：先用系统自带离线 `AVSpeechSynthesizer`（零延迟、零包体积）。
- **Stage 4**：支持**用户提前录制固定短语音频包**与**端侧小 TTS / 音色克隆模型**。

---

## 三、AirPods 4 传感器、防误触与端侧 ML 数据飞轮

### 1. 开放传感器能力（AirPods 4 H2 芯片全支持）
- [`CMHeadphoneMotionManager`](https://developer.apple.com/documentation/coremotion/cmheadphonemotionmanager)：~60Hz 6 轴 IMU（`attitude`、`rotationRate`、`gravity`、`userAcceleration`），不走音频通道、对听歌零影响；配合静音音频流后台保活支持锁屏连续采集。
- [`CMHeadphoneActivityManager`](https://developer.apple.com/documentation/coremotion/cmheadphoneactivitymanager)（iOS 18+）+ 音频路由/中断通知：辅助判断佩戴摘戴与来电中断。

### 2. 防误触策略（兼容听歌 vibe 晃头）
- 平时听歌/休息/训练时**绝不响应单次点头**。
- **提示后 5–8s 窗口期**：单点头 = 开始/确认/恢复，单摇头 = 跳过当前动作。
- **训练中主动结束**：1s 内清晰**双点头**，触发后立刻 `ding` 反馈，**3s 内摇头可撤销**。

### 3. “先练先攒数据，再训自动检停模型”闭环
- **零标注成本**：Stage 2 起每次真实训练中，确认“开始 → 结束”或触发手势时，自动将 60Hz 原始 IMU 流打上标签落盘本地（开放 JSONL/CSV 格式，纯数值无隐私）：

| 字段 | 说明 |
| --- | --- |
| `ts` | 单调时间戳（秒，~60Hz） |
| `pitch`, `roll`, `yaw` | 头部姿态角（rad） |
| `rx`, `ry`, `rz` | 三轴角速度（rad/s） |
| `gx`, `gy`, `gz` | 三轴重力向量 |
| `ax`, `ay`, `az` | 三轴用户线性加速度（g） |
| `label` | 动作/状态标签（`jump_rope` / `pull_up` / `push_up` / `dips` / `rest` / `nod` / `shake` 等） |

- **演进路径**：
  1. **Stage 2–3（真机沉淀数据）**：靠头部手势跑真实训练，自然积累覆盖多动作、多疲劳状态的 60Hz IMU 数据。
  2. **Stage 4（端侧模型自动检停）**：用真实数据通过 Create ML（Activity Classifier）或 PyTorch 1D-CNN 训出几百 KB CoreML `.mlpackage`，上线「停稳 2–3s 轻声问“练完了吗？”」，端侧离线毫秒级推理，零 LLM。
  3. **数据与模型分享**：一键导出脱敏 IMU 数据包或 `.mlmodel` 分享给朋友合并训练与使用。

---

## 四、分阶段路线图与验收标准

| 阶段 | 核心目标 | 验收标准（Done-Criteria） |
| --- | --- | --- |
| **Stage 1：真机硬件、音频与保活验证 Demo**（macOS 编写 + 真机实测） | 只验证硬风险，不做复杂 UI | ① 静音音频流锁屏保活 45–60 分钟不挂起，动态 `.duckOthers` 压低 Apple Music 平滑不暂停/不卡顿；② 锁屏下 AirPods 4 单点头/双点头/摇头准确率可用且听歌 vibe 不误触，摘戴耳机与来电中断可稳定捕获；③ 录制并导出一段 60Hz IMU CSV/JSONL；④ 确认免费签名下本地 Live Activity 可正常启动，并跑通 1 个 Siri `AppIntent` 后台改状态验证 |
| **Stage 2：SOTA 训练流程 MVP（头部手势 + 数据采集）** | 把“不打断听歌 + 头部手势 + 自动间歇 + 采数据”做到极致 | ① 完整统一状态机（`ExerciseBlock → WorkoutStep`、`restSeconds=0` 热身、Extra Time、3s 撤销、摘戴耳机/来电自动 `Paused`）；② 高颜值灵动岛 + 锁屏 Live Activity（先出视觉稿确认）；③ AirPods 头部手势为主 + 锁屏兜底按钮 + 可选 Siri `AppIntent`（多歇一分钟/跳过）；④ 每次训练自动落盘带标签 60Hz IMU 数据，可完整跑完真实训练并持续攒数据 |
| **Stage 3：计划导入、日历与练后复盘** | 补齐训练前/后闭环 | ① Markdown 导入（端侧小模型解析排进日历）+ 手动编辑；② 训练日历视图；③ 练后主动触发 `SpeechAnalyzer` 口述复盘与总结 |
| **Stage 4：端侧 ML 自动检停、趣味音色 & TestFlight** | 真数据训模型 + 趣味音色 + 朋友内测 | ① 基于 Stage 2–3 真实 IMU 数据训练并加载 CoreML `.mlpackage`，上线动作停稳 2–3s 自动询问；② 一键导出/导入脱敏 IMU 数据包与 `.mlmodel`；③ 自定义录音包 / 端侧小 TTS 克隆音色；④ 付费开发者账号上架 TestFlight 分发 |

---

## 附录：Stage 1 真机必测的 3 个关键问题
1. **静音保活 + 动态 Ducking**：锁屏 45–60 分钟连续跑 `CMHeadphoneMotionManager` 是否不挂起，播报时切入/切出 `.duckOthers` 是否对 Apple Music 完全无卡顿。
2. **头部手势手感与防误触**：听歌晃头、深呼吸、做动作时不误触；窗口期单点头/摇头和训练中 1s 双点头识别稳定；摘下单耳/双耳与来电回调准确。
3. **免费签名与 App Intent 后台更新**：本地 Live Activity 在免费 Apple ID 签名下可正常拉起，且锁屏下 Siri `AppIntent` 能直接驱动状态机更新。
