# Jimmy — 个性化头部手势校准与实时头部模型方案

## Backlog

- [ ] 删除校准页的 3D Coach Avatar、专用模型资源和姿态与动画硬编码。保留校准、语音引导和手势沙盒，删除后验证已有校准数据仍可使用。

## 1. 背景与目标

在 Stage 1 真机测试（iPhone 14 Pro + AirPods 4 @ 50Hz）中，我们发现两个不能靠写死常量解决的现实问题：
1. **不同人 / 不同耳道佩戴角度存在轴向旋转**：AirPods 在耳廓里的物理倾角因人而异，换不同型号耳机（AirPods 4 / Pro / Max）时传感器坐标轴也会偏移。
2. **每个人的自然点头/摇头力度和节奏差异极大**：有人自然点头峰值只有 `1.2 rad/s`，有人高达 `2.8 rad/s`；硬编码单一阈值要么漏检轻点头，要么误触快动作。

**本方案目标**：
- 在 App 内提供**「手势校准与测试页」**（首次使用引导，也可随时从 `Plans` 顶部入口重新校准）。
- 通过 **15 秒三步自然动作**，自动拟合用户的个人主轴向量与个人阈值，生成本地持久化 `GestureCalibrationProfile`，彻底摆脱写死阈值。
- 搭配一个**实时头部动态模型（Live Head Model）**，让用户戴上 AirPods 就能直观看到头部姿态实时跟随，并在校准后当场做点头 / 摇头 / 听歌晃头沙盒测试。

---

## 2. UX 流程（4 步，总耗时 ~15 秒）

入口：`Plans` 页顶部新增 `Calibrate` 按钮（未校准时顶部显示一条轻量提示横幅；可跳过，跳过则使用默认 AirPods 4 基线参数）。

### Step 1：自然持机静止归零（Hold Naturally · 2 秒）
- **3D 引导示范**：画面中央的 **3D 小人双手/单手自然举着手机**（胸前约 30–40cm、自然看手机屏幕的日常姿势），头部微微自然面向手机，周围亮起一圈静止光环。用户一眼就能看懂「不需要刻意抬头看墙，就按正常举手机看屏幕的姿势站/坐着即可」。
- **引导文案**：`"Hold your phone naturally and keep your head still for 2 seconds."`
- **采集内容**：
  - 记录用户自然看手机时的默认姿态 `neutralAttitude (pitch0, roll0, yaw0)`，作为后续 3D 小人头部跟随的归零基准（Tare）；
  - 计算三轴角速度静止底噪 `noiseFloor = RMS(|ω|)`（如果 2 秒内晃动过大则提示保持静止重测）。

### Step 2：跟随示范自然点头 3 次（Nod Naturally × 3）
- **3D 引导示范 + 实时跟随**：
  - 进入本步先播放一段柔和的 **3D 小人举着手机自然点头示范动画**（可配半透明虚影小人或动作方向箭头）；
  - 一旦 AirPods IMU 检测到你在动，3D 小人的头部立刻切换为**实时 1:1 跟随你的真实 `pitch / roll / yaw`**，举着手机的身体保持稳定，让你直观感受到头和手机的相对运动。
- **引导文案**：`"Nod naturally 3 times (pause briefly between each nod)."`
- **界面进度**：下方 3 个圆点进度（`1 / 3` → `2 / 3` → `3 / 3`），每次采到有效周期伴随轻声提示音 + 圆点变绿。
- **采集内容**：每次自然点头周期的主角速度向量方向、下点峰值、回摆比例与周期耗时。

### Step 3：跟随示范自然摇头 3 次（Shake Naturally × 3）
- **3D 引导示范 + 实时跟随**：3D 小人先示范举着手机左右自然摇头，同时实时跟随你的真实头部转动。
- **引导文案**：`"Shake your head left and right 3 times."`
- **界面进度**：下方 3 个圆点进度（`1 / 3` → `2 / 3` → `3 / 3`）。
- **采集内容**：每次自然摇头的主角速度向量方向、左右峰值与交叉轴耦合量。

### Step 4：手势沙盒测试（Live Sandbox Test）
- **界面**：3D 举手机小人实时 1:1 镜像你的头部动作 + 大号状态反馈徽章：
  - 单点头 → 绿色 **`NOD · Yes / Advance ✓`**
  - 摇头 → 橙色 **`SHAKE · No / Undo / Skip ✓`**
  - 连续听歌晃头 → 灰色 **`IGNORED · Rhythmic Bobbing`**
- **底部按钮**：`Save Profile`（保存并生效） / `Recalibrate`（重测）。
- **Simulator 支持**：页面底部仅在 Simulator/Debug 下提供模拟 `Nod` / `Shake` / `Bob` 按钮，方便 VM 上跑完整 UI E2E。

---

## 3. 3D 举手机小人动态模型设计（Native SceneKit）

采用 iOS 原生 **SceneKit（`SCNView` 封装为 `UIViewRepresentable`）程序化拼装 3D 小人**——零外部 `.usdz` 大文件依赖、包体增量几乎为 0、真机和 iOS Simulator 都能原生 60fps 硬件渲染：

- **3D 角色与道具结构（层级节点树）**：
  - `torsoNode`（简约胶囊躯干 + 颈部）：保持自然站姿；
  - `armAndPhoneNode`（抬起的手臂 + 一台带微弱发光屏幕的迷你 3D 手机）：固定在胸前自然阅读位置，清晰建立「头 ↔ 手机」的空间参照关系；
  - `headPivotNode`（圆润头部 + 极简双眼/鼻梁朝向标识 + 左右耳白色 AirPods 4 节点）：所有头部姿态旋转都作用在 `headPivotNode` 上；
  - `guideGhostNode`（可选半透明引导虚影或弧形方向箭头）：在 Step 2 / Step 3 尚未开始动作时循环播放标准点头 / 摇头示范动画，用户一开始动就自动淡出，把焦点交给真实跟随。
- **实时 AirPods 姿态驱动**：
  - 相对归零后的 `Δpitch = pitch - pitch0` → `headPivotNode.eulerAngles.x`（俯仰）；
  - `Δyaw = yaw - yaw0` → `headPivotNode.eulerAngles.y`（左右转头）；
  - `Δroll = roll - roll0` → `headPivotNode.eulerAngles.z`（歪头）；
  - 对 50Hz 原始姿态做一阶低通平滑（`alpha = 0.25`），保证 60fps 丝滑无抖动；
  - 固定 3/4 侧前方摄像机视角（`cameraNode`），让用户既能清楚看到小人举着的手机，也能清楚看到小人点头（侧向俯仰清晰）和摇头（正面转头清晰）。
- **辅助反馈**：
  - 3D 视窗下方保留两条极简细条，实时显示当前投影到个人 `nodAxis` 和 `shakeAxis` 的角速度强度及个人阈值刻度线；
  - 点击 3D 画面可随时 **Re-center（重新归零当前看手机姿势）**。

---

## 4. 数学与信号拟合模型（去硬编码）

### 4.1 个人主轴向量投影（解决佩戴倾角与不同耳机型号差异）
传统写死 `rx` 为点头、`rz` 为摇头，一旦耳道角度偏转 25° 就会出现严重交叉轴串扰。校准后改用**3D 单位主轴向量投影**：

1. **拟合 `nodAxis: SIMD3<Double>`**：
   - 取 Step 2 三次自然点头峰值时刻的角速度向量 \(\vec{\omega}_1, \vec{\omega}_2, \vec{\omega}_3\)（统一符号使向下点头为负）；
   - 求均值并归一化得到单位向量 \(\hat{u}_{\text{nod}}\)。
2. **拟合 `shakeAxis: SIMD3<Double>`**：
   - 取 Step 3 三次自然摇头峰值时刻的角速度向量，求主方向单位向量 \(\hat{u}_{\text{shake}}\)；
   - 做 Gram-Schmidt 正交化去除与 \(\hat{u}_{\text{nod}}\) 的微小耦合分量后归一化，保证点头轴与摇头轴严格正交。
3. **运行时投影**：
   - 每一帧 50Hz 样本 \(\vec{\omega} = (r_x, r_y, r_z)\) 投影为：
     - 点头分量：\(v_{\text{nod}} = \vec{\omega} \cdot \hat{u}_{\text{nod}}\)
     - 摇头分量：\(v_{\text{shake}} = \vec{\omega} \cdot \hat{u}_{\text{shake}}\)
     - 剩余滚转分量：\(v_{\text{roll}} = \|\vec{\omega} - v_{\text{nod}}\hat{u}_{\text{nod}} - v_{\text{shake}}\hat{u}_{\text{shake}}\|\)
   - 当未校准时，\(\hat{u}_{\text{nod}} = (1, 0, 0)\)、\(\hat{u}_{\text{shake}} = (0, 0, 1)\)，**100% 退化并兼容现有 AirPods 4 默认行为**。

### 4.2 个人阈值自适应公式
设 Step 2 三次点头峰值的中位数为 \(P_{\text{nod}}\)，Step 3 三次摇头峰值中位数为 \(P_{\text{shake}}\)，Step 1 静止底噪为 \(\sigma_{\text{noise}}\)：

| 参数 | 个性化计算公式 | 安全边界（Clamp） | 说明 |
| --- | --- | --- | --- |
| `nodPeakThreshold` | \(0.62 \times P_{\text{nod}}\) | \([0.95, 2.40]\ \text{rad/s}\)，且 \(\ge 4.0 \times \sigma_{\text{noise}}\) | 轻点头用户不漏检，用力点头用户更抗误触 |
| `nodOppositeRatio` | \(0.75 \times \text{median}(\text{upPeak} / \text{downPeak})\) | \([0.55, 0.80]\) | 适配个人抬头回摆习惯 |
| `nodReversalWindow` | \(1.6 \times \text{median}(\text{nodDuration})\) | \([0.35, 0.65]\ \text{s}\) | 慢点头不超时 |
| `shakePeakThreshold` | \(0.60 \times P_{\text{shake}}\) | \([1.40, 3.80]\ \text{rad/s}\)，且 \(\ge 4.5 \times \sigma_{\text{noise}}\) | 轻摇/快摇都稳触发 |
| `shakeCrossAxisRatio` | \(\max(0.55,\ 1.35 \times \text{median}(\text{coupling}))\) | \([0.55, 0.80]\) | 自动包容快摇头附带的俯仰耦合 |

---

## 5. 模块拆分与数据结构（高内聚 / 低耦合）

| 层 | 新增 / 修改文件 | 职责 |
| --- | --- | --- |
| **Domain** | `Shared/GestureCalibrationModels.swift` | `GestureCalibrationProfile`（`Codable`, `Sendable`, `Equatable`：含 `nodAxis`, `shakeAxis`, `neutralAttitude`, 拟合出的 `HeadGestureConfig`, `calibratedAt`, `deviceName`） |
| **Core** | `Jimmy/Core/GestureCalibrator.swift` | 纯逻辑状态机与向量/中位数拟合器（不依赖 UI 或真机硬件，输入 `IMUSample` 流，输出校准步骤进度与最终 `GestureCalibrationProfile`） |
| **Core** | `Jimmy/Core/HeadGestureDetector.swift` | 支持注入 `GestureCalibrationProfile`，在 `process` 中按 `nodAxis` / `shakeAxis` 做向量投影；默认 profile 保持 AirPods 4 基线 |
| **Storage** | `Jimmy/Storage/WorkoutStores.swift` | 增加 `GestureCalibrationStoring` 协议与 `JSONGestureCalibrationStore`（本地 `calibration.json` 持久化） |
| **UI** | `Jimmy/UI/HeadModelView.swift` + `Jimmy/UI/GestureCalibrationView.swift` | 实时 3D 头部姿态模型 + 4 步校准引导 + 实时沙盒测试页 |

---

## 6. 测试计划（拒绝硬编码假测）

1. **`GestureCalibratorTests`（单元测试）**：
   - **旋转佩戴角测试**：把标准点头/摇头波形绕任意 3D 角度旋转 30°，验证 `GestureCalibrator` 拟合出的 `nodAxis` / `shakeAxis` 严格正交且让 `HeadGestureDetector` 100% 召回；
   - **轻动作 vs 重动作用户分化**：输入 `1.15 rad/s` 轻点头样本与 `3.0 rad/s` 重点头样本，验证分别算出合理且差异化的个人阈值；
   - **异常采集拒绝**：静止期晃动过大、动作幅度过小或点头/摇头轴几乎重合时，拒绝生成无效配置并给出重试提示；
   - **真机 CSV 回放**：直接用你昨晚录的 AirPods 4 50Hz 参考 CSV（单点头×3 + 摇头×3 + 快歌晃头 10s）走一遍自动校准 + 回放，验证校准后点头/摇头 100% 命中且快歌 0 误触。
2. **存储与持久化测试**：`JSONGestureCalibrationStore` 保存 → 重建实例加载 → 重置恢复默认。
3. **Simulator UI E2E（`JimmyUITests`）**：在 VM iOS Simulator 上真实点击打开 `Calibrate` → 走完 4 步校准（用模拟 IMU 喂入）→ 沙盒测试点头/摇头 → 保存并确认主界面显示已校准状态。

---

## 7. 待你确认

1. 入口位置：放在 `Plans` 页右上角 `Calibrate` 按钮 + 未校准时的轻量横幅，OK 吗？
2. 确认没问题的话，我就直接按这份方案新开 **PR #3**（堆叠在 PR #2 之上）实现并跑通全部单测 + 真机 CSV 回放 + Simulator UI E2E。
