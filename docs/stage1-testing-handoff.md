# Jimmy Stage 1 真机测试 Handoff（给本地测试 Devin）

## 1. 上下文与目标

- **仓库**：`SeekMi-Technologies/jimmy`
- **分支 / PR**：`devin/1798433752-stage1-hardware-verification`（[PR #1](https://github.com/SeekMi-Technologies/jimmy/pull/1)）
- **定位**：iOS 26 原生 AirPods 健身伴侣（Stage 1 硬件与体验验证工程）
- **已锁定的产品原则**：
  - 全程**不开麦**（纯 `.playback`，无常驻唤醒词，保护 Apple Music 音质与空间音频）。
  - 高频起止优先 **AirPods 头部手势**（单点头开始、双点头完成、3 秒内摇头撤销），锁屏按钮兜底。
  - 低频指令（多歇 1 分钟 / 跳过当前动作）走 **Siri + App Intents**。
  - 组间歇不口述次数（方案里已预定义目标次数）。

## 2. 已在 VM 完成的验证（无需重复）

以下逻辑与工程构建已在 macOS VM（Xcode 26.6 + iOS 26.5 Simulator）验证通过：

- `generic/platform=iOS` 真机架构构建通过（`CODE_SIGNING_ALLOWED=NO`）。
- 11 条 XCTest 逻辑测试全部通过（0 失败）：
  - **状态机单测**（`WorkoutStateMachineTests`，5 条）：`ExerciseBlock -> WorkoutStep` 展开、热身 `rest=0` 直跳、间歇倒计时 / 15 秒提醒 / 超休（Extra Time）/ `+60s`、3 秒内撤销与超时失效、跳过动作与暂停冻结计时。
  - **手势识别单测**（`HeadGestureDetectorTests`，4 条）：窗口期单点头门控、训练中双点头（含 0.55s 静音确认防连晃误触）、3 秒撤销窗口摇头、听歌跟节奏晃头在非窗口期与训练中均被抑制。
  - **IMU 落盘单测**（`IMURecorderTests`，1 条）：CSV / JSONL 字段 schema、样本条数与无丢帧校验。
  - **全链路模拟 AirPods 逻辑 E2E**（`WorkoutCoordinatorE2ETests`，1 条）：用 60Hz 模拟 AirPods IMU 帧直推 `WorkoutCoordinator` 真实链路，串测「单点头开始 -> 听歌晃头不误触 -> 双点头完成 -> 3 秒摇头撤销 -> Siri AppIntent 加休 -> 摘耳机暂停/恢复 -> Siri 跳过动作 -> 末组完成 3 秒内撤销不丢录制 -> 最终完成后延迟释放保活与 IMU -> CSV/JSONL 落盘一致性」。

## 3. 本次本地测试环境准备（Devin Connect 连用户 Mac）

1. 拉取代码并切到分支：
   ```bash
   git clone https://github.com/SeekMi-Technologies/jimmy.git
   cd jimmy
   git checkout devin/1798433752-stage1-hardware-verification
   ```
2. （如改动过 `project.yml`）重新生成工程：`xcodegen generate`。
3. 用 Xcode 打开 `Jimmy.xcodeproj`，分别给 **`Jimmy`** 和 **`JimmyLiveActivity`** 两个 target 选择用户的 Personal Team（免费 Apple ID 即可，如 Bundle ID 冲突把两处 `com.seekmi.jimmy` 同步改成个人唯一前缀，同时更新 `Jimmy/Core/LiveActivityManager.swift` 或 `project.yml` 中的 group/bundle 配置）。
4. 连接真机 iPhone（iOS 26）与 AirPods 4，点 Run 安装并信任开发者证书。

## 4. 真机必测清单（VM 无法替代的硬件项）

按顺序实测并记录 **Pass / Fail + 体感备注**：

| # | 测试项 | 操作步骤 | 通过标准 |
| --- | --- | --- | --- |
| T1 | **静音保活 + Apple Music 混音** | 先用 Apple Music 放歌 -> 打开 Jimmy 点「开始 Demo 训练」-> 锁屏放口袋 10–15 分钟（理想 60 分钟） | Apple Music 音质/空间音频无劣化、不断播；锁屏期间 App 未被挂起，倒计时与语音准时触发 |
| T2 | **动态 Ducking 压低与恢复** | 在控制台依次切换三种 Ducking 释放模式（`deactivate` / `reconfigureOnly` / `interruptSpokenAudio`）并点「测试语音播报 + Ducking」 | 记录哪种模式在播报结束后**最平滑恢复 Apple Music 音量**、且不打断自家静音保活 |
| T3 | **真实 AirPods 60Hz IMU 与手势手感** | 戴 AirPods 4 点「启动真实 IMU」-> 依次测窗口期单点头、训练中双点头、3 秒内摇头撤销、以及戴耳机听快歌跟着点头晃脑 10 秒 | 采样率稳定 ~50–60Hz；主动手势能准确触发；听歌晃头**零误结束**；记录是否需要微调 `HeadGestureConfig` 阈值 |
| T4 | **摘耳机暂停 & 来电/音频中断恢复** | 训练进行中摘下一只/两只 AirPods 再戴回；或制造一次音频中断（接电话/播放视频后返回） | 状态机自动进入 `Paused`，计时冻结；恢复后可顺利继续且保活不死 |
| T5 | **灵动岛 & 锁屏 Live Activity（免费签名）** | 开始训练后切回桌面 / 锁屏，观察灵动岛与锁屏卡片，点击锁屏上的交互按钮（开始/完成/加休/撤销） | 免费签名下 Live Activity 正常显示与更新，锁屏按钮能直接驱动 App 状态机 |
| T6 | **Siri + App Intents 锁屏语音** | 锁屏戴 AirPods 喊「Siri, Jimmy add rest time」或中文短语（确认 iOS 已开「锁屏时允许使用 Siri」） | 后台直接加休 60s / 跳过动作并更新灵动岛；记录中文 Siri 识别 “Jimmy” 的准确率 |
| T7 | **IMU 数据导出质量** | 跑完一轮短训练（或热身+2组动作）-> 等待完成后点击「导出 CSV / JSONL」 | 导出文件非空、无 `droppedSampleCount`、时间戳单调递增、`label` 与动作阶段对应正确 |

## 5. 测试完成后的回传产物

请把以下结果整理发回给用户（用于决定 Stage 2 调参和下一步开发）：

1. 上表 **T1–T7 的 Pass / Fail 结果表**（含最优 Ducking 释放模式结论）。
2. 若有手势误触或漏检，附上**导出的 CSV 样本**（含真实听歌晃头段和主动点头/摇头段）以便精确校准 `HeadGestureConfig`。
3. 任何真机报错日志（控制台内可直接看到事件日志流）。
