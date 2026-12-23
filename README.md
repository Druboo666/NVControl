<p align="center">
  <img src="assets/app_icon.png" alt="NVControl App Icon" width="112" height="112" />
</p>

<h1 align="center">NVControl</h1>

<p align="center">
  <strong>Native macOS Control Panel, Menu Bar GPU Monitor &amp; RTX Benchmark</strong><br/>
  Built for NVIDIA GPUs running <a href="https://github.com/HighDelay/nvidia-macos-driver-nvk/releases/latest">nvidia-macos-driver-nvk</a> on macOS 15.0+ (x86_64)
</p>

<p align="center">
  <a href="https://github.com/GeekAudio/NVControl/releases/latest"><img src="https://img.shields.io/github/v/release/GeekAudio/NVControl?color=76B900&amp;style=flat-square" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-15.0%2B%20x86__64-1A1D21?style=flat-square" alt="macOS 15+" />
  <img src="https://img.shields.io/badge/Swift-6.0%20%C2%B7%20Metal%20%2B%20MetalFX-1A1D21?style=flat-square" alt="Swift 6 + Metal" />
  <img src="https://img.shields.io/badge/UI-EN%20%7C%20VI%20%7C%20BN%20%7C%20RU%20%7C%20ZH-1A1D21?style=flat-square" alt="English, Vietnamese, Bangla, Russian and Simplified Chinese" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-1A1D21?style=flat-square" alt="MIT License" /></a>
</p>

<p align="center">
  <a href="https://github.com/GeekAudio/NVControl/releases/latest">Download NVControl</a>
  · <a href="#build-from-source">Build from source</a>
</p>

Monitor temperature, power and GPU load while you work. Set a frame limit for one game, adjust a display, or compare native rendering with DLSS in the built-in benchmark. NVControl reads the driver installed on each Mac and shows which settings you can change.

## GeekAudio 中文维护版

这是 [`GeekAudio/NVControl`](https://github.com/GeekAudio/NVControl) 维护的本地化分支，已同步上游 NVControl v2.1，并保留中文使用习惯、GeekAudio 更新源和驱动安装相关功能。

- 支持 **简体中文、English、Tiếng Việt、বাংলা、Русский** 五种界面语言，在「系统 → NVControl 应用设置 → 语言」切换后立即生效。侧栏底部显示应用版本号。
- **菜单栏**左键、右键或按住 Control 点击都打开同一个实时监控小窗。再次点击、按 Esc 或点击外部收起。可复制读数、启动 DLSS 或光追测试，选择快速配置会在主窗口打开更改预览。确认前不会写入配置。
- 小窗按当前 GPU 的 PCI 设备匹配显存占用和链路信息。显存占用取自 IOAccelerator，和 BAR1 已映射显存、显存控制器忙率分别显示。扩展传感器可提供分路风扇、平均功耗和显存温度，缺失读数显示为横线，显存温度没有有效数据时标注“未上报”。系统温度单位用于小窗。
- 显存温度优先使用有效的 RUSD 读数。若固件未提供读数，小窗会读取所选显卡的 NVAccel 显存温度。该功能需要驱动提供对应数据。已在 RTX 3080（10DE:2206）上验证。
- 简体中文覆盖概览、显示、3D 与性能、应用配置、系统、安装提示、更新流程和全部驱动参数说明。
- **概览**在 ReBAR 旁显示所选 GPU 的 BAR1 物理基址和 Above 4G。后者表示驱动是否观测到位于 4 GiB 及以上地址的 PCI 窗口。旧驱动未提供的字段显示“未知”，BIOS 设置需另行确认。
- 更新检查和自动更新使用 `GeekAudio/NVControl` 的 GitHub Releases，ZIP 下载后先校验 SHA-256、应用身份和版本，再以原子方式替换当前应用。
- **系统**页分别显示 AppleVTD 服务和 NVRM 的 DMA 重映射方式。例如“已启用 · 系统映射器”表示驱动使用系统映射器。悬停可查看原始标志，设备标志为 0 表示没有单独的设备映射器标志，仍可使用系统映射器。
- **概览 / 系统 → 帧路径**（⇧⌘F）默认显示实时数据。曲线随当前活动持续流动，约每秒更新一次读数。点击阶段可查看计时定义，拖动底部时间条暂停查看最近 60 个样本。默认只读取活动计数和 GPU 拷贝耗时。手动打开“详细计时”会激活 WindowServer 高频诊断日志，可能增加 CPU 占用并影响播放。暂停、切到回放、隐藏或关闭面板会停止额外采集。搭配 GeekAudio 3.4.1 r10 时，P010 读数也包含普通提交中的真实绑定；它不是解码帧数或显示帧数。将鼠标移到 GPU 显示拷贝读数上可区分未采到计数、该输出未启用专用路径和本次无活动。
- 每屏按系统显示身份与驱动显示头匹配。单屏独立显示，多屏可以查看全部或选择两路对照。无法确认映射时保留屏幕并标明未匹配。显示器连接或模式变化后重新采样。粒子反映活动，延迟取自采样区间内的实测事件，各项存在重叠。
- **逐帧回放** 支持循环慢放、暂停、拖动、步进及点击查看交接区间。内置数据来自 12 月 1 日的双屏历史样本。导入只接受已经关联的 Intel NMFRAME JSON 记录。确认时间以 CPU 观察到翻转完成为准。应用不会开启内核逐帧追踪。
- 在 **系统 → WindowServer 策略** 中，通过“AppleVTD 自动优化”统一管理受支持的 7 项 Metal 条件选择器和 NVK 栅栏等待。选择“自动”时，优先继承驱动默认值，旧插件使用显式 `applevtd`。选择“关闭”时为受支持项暂存 `0`。点击“检查并应用”确认，保存后注销并重新登录。P010 主动清理及其他独立配置保持原样。手动配置不会因启动、刷新、切换性能预设或导入方案被自动覆盖。
- 展开 **配置条件与运行记录** 可查看已保存的配置、AppleVTD 条件和采样前两分钟的日志证据。驱动仅记录部分事件，无匹配记录时不能据此判断功能是否关闭。点击“刷新”重新采样。
- 相邻提交策略 `NVMTL_WS_FOLLOWUP_SUBMIT=applevtd` 的匹配要求检测到 AppleVTD，`NVMTL_WS_IDLE_SUBMIT` 和 `NVMTL_WS_READY_SUBMIT` 都设为 `WindowServer`，且同步配置允许提前提交。配置阻止匹配时，悬停可查看对应键名。启用诊断记录后，驱动在首次接受及累计每 1024 次时记录事件。只有当前插件的 WindowServer 日志匹配时才显示“已接受相邻提交”。
- 「系统 → WindowServer 策略 → 卡顿排查」提供就绪队列直接提交、单表面快速交接、P010 活跃映射保留三个独立控件。「打开」为该功能写入适用值；「关闭」写入 `0`；「驱动默认」只清除对应的用户覆盖。每次只改一项，应用后注销再登录，不用重启整机。桌面卡顿先测就绪队列，10 位视频卡顿再测 P010。
- 就绪批次 `NVMTL_WS_READY_BATCH=applevtd` 和相邻提交各自独立，共用 AppleVTD 与 WindowServer 的空闲、就绪提交条件。启用诊断采集后，驱动在首次接受及累计每 512 次时记录一次。界面显示采样时的进程累计次数和该条记录的批次深度（2 至 6）。
- **NVK · 单个二值栅栏等待** 由自动优化组管理 `NVRM_EVENT_FENCE_SLEEP`，可在“配置条件与运行记录”中查看文件值、WindowServer 运行条件和本进程记录。旧版无显式设置时默认关闭，`applevtd` 要求检测到 AppleVTD 且进程为 WindowServer，也支持精确进程名。`NVRM_EVENT_WAIT=0` 会阻止调用。NVK 在图形队列上首次成功调用限时等待时记录一次。调用可能立即返回，性能影响需单独测量。
- **GPU 与显示计数** 用四张卡片显示长等待与拷贝过期、两屏追加重试成功与受理、VBL 迟到与延后，以及显存预清零池命中与未命中。大号数字是最近采样区间的增量，下方是累计值。点击卡片打开对应明细，弹窗内可以切换组别。过期和跳过可能重叠，视频丢帧数请以播放器为准。
- 手动将 `NVMTL_P010_LINEAR_VRAM` 或 `NVMTL_SURFIN_LINEAR_VRAM` 设为 `1` 会跳过进程与 AppleVTD 筛选。NVControl 保留并提示现有值。若驱动记录了 P010 第五路直传，“配置条件与运行记录”会显示该次采样时的进程累计次数。
- **系统**页单独列出 NVK 限时等待调用和相邻栅栏的事件计数复用。两条记录都按启动会话、WindowServer 进程和 NVK 映像核验。日志缺失时，实际执行情况仍待确认。
- WindowServer 策略按驱动支持、文件值、配置条件和运行记录分列。配对回调要求就绪批次和内联调度等条件。早唤醒请求和工作线程参与提交分开识别。
- P010 线性显存和主动清理都要求 `NVMTL_P010_ASYNC=1`，主动清理还要求 `NVMTL_P010_MAPPING_PROFILE=dual-pool-ring`。选择 `NVMTL_SURFIN_UPLOAD=cpu` 会阻断这两项以及 IOSurface 线性显存。NVControl 在设置预览和运行记录中提示缺少的条件，保留原配置。
- 拷贝重试和 VBL 相位按显示头 H0、H1 统计。H0 参考比较中的“额外判迟”表示通过参考相位多识别的迟到回调。显存预清零池另列命中与未命中。首次采样或策略变化后显示“待采样”，缺少读数时显示“不可用”。
- 本地构建与发布：

```bash
swift test --configuration release
bash scripts/build_app.sh
bash scripts/build_dmg.sh
```

<p align="center">
  <img src="assets/screenshots/overview.png" width="880" alt="Overview with three GPU gauges, a temperature graph, memory usage and four performance presets">
  <br>
  <sub>NVControl 2.1 preview with sample readings. Available sensors and controls depend on your GPU and driver.</sub>
</p>

## Getting started

You need **macOS 15 or later on Intel (x86_64)** and a compatible NVIDIA GPU. Install the NVMTL driver separately. NVControl recognizes GeForce GTX 16 and RTX 20, 30, 40 and 50 series cards, along with selected workstation GPUs. Driver support varies by model and build.

1. Quit any running copy of NVControl. Open the DMG and drag **NVControl.app** into **Applications**, or extract the ZIP and move the app there.
2. Open NVControl. Check the driver status in the sidebar and the GPU name in **Overview**. Press **⌘R** to rescan after a driver change.
3. To try a preset, choose **Balanced** and open **Review & Apply**. Compare the old and new values. Apply them with administrator approval, or cancel the review and choose **Discard**.

Open **System → NVControl App Preferences → Language** to choose **English**, **Tiếng Việt**, **বাংলা**, **Русский** or **简体中文**. NVControl remembers your choice. The sidebar shows the app version.

## Find a control

| Shortcut | Section | What you can do |
| --- | --- | --- |
| ⌘1 | [Overview](#overview-and-menu-bar) | Watch GPU readings, choose a preset or start a [benchmark](#port-horizon-rtx-benchmark). |
| ⌘2 | [Display](#display) | Switch resolution and refresh rate, adjust color or configure HDR and VRR. |
| ⌘3 | [3D & Performance](#performance-settings) | Tune gaming, memory, rendering, power and sleep settings. |
| ⌘4 | [Programs](#programs) | Set per-app FPS limits, video acceleration and GPU assignments. |
| ⌘5 | [System](#system-and-recovery) | Inspect driver files, transfer profiles, review backups and [update NVControl](#updating-nvcontrol). |

In **3D & Performance**, press **⌘F** to search both Basic and Advanced settings. Try a feature such as `latency`, a driver key such as `NVMTL_FPS_LIMIT`, or a translated label. Search also offers shortcuts to Display and Programs.

## Overview and menu bar

The three gauges show **GPU temperature, power draw and core load**. Switch the chart between temperature, watts, utilization and wired RAM to see the last 60 samples. A dash or a gap means a reading was unavailable.

- **GPU details** include the architecture, driver version, BAR1 size, power state, graphics and memory clocks, fan speed, throttling and NVENC/NVDEC activity when available.
- **Memory** shows physical VRAM separately from Metal’s recommended working set. In the preview above, the card has 6,144 MB of VRAM and Metal recommends 4,360 MB per app. The memory panel also tracks mapped VRAM, wired system RAM, swap, display flip latency and GPU timeouts.
- **Sensors** use the bundled `nvmtl-smi` helper for detailed readings. NVControl also reads the counters available through IOKit when the helper cannot supply a value.
- **VRAM temperature** uses a valid RUSD reading first, then the selected GPU's NVAccel memory temperature when supported by the driver. The panel shows “Not reported” when no valid reading is available. This fallback was tested on a GeForce RTX 3080 (10DE:2206).

Close the window to leave the menu bar monitor running. Left-click, right-click or Control-click the status item to see the same live panel, copy readings, preview a preset or run a benchmark. Click outside the panel, press Escape or click the item again to close it and end the panel's sampling process. Choose **Quit** in the panel to stop the monitor.

The panel uses the selected accelerator and its PCI parent. It can supplement missing readings from a live [SMCNvidiaGPU](https://github.com/zzzyy678/SMCNvidiaGPU) plugin on a single-GPU system. Its fan, temperature and power data inspired this panel. The plugin is optional. NVControl reads its published sysctls without installing a kext or writing SMC keys.

The bundled `nvmtl-smi` supports both the existing numeric GPU index and the read-only `--sensors <NVAccel registry ID>` command for the 620.70.06 shared-data layout. The panel checks protocol version 1 and both accelerator and PCI registry IDs before using its readings. If identity checks fail it keeps the available per-device registry readings. See [component notices](assets/helpers/licenses/) for the helper's sources and licenses.

In **System**, you can enable **Launch at Login** and choose a menu bar readout. Show just the icon, temperature alone, temperature with load, or temperature with power. **Fast**, **Balanced** and **Eco** change the sampling interval. Choose **On Demand** or the **Icon** readout to stop periodic background polling when the window is closed.

## Display

Choose a connected display to switch resolution or refresh rate. macOS saves the selected mode immediately. **Gamma**, **Contrast** and **Warmth** apply to all active displays. **Reset** restores the system color settings.

Driver options include HDR10, 10-bit output, variable refresh rate, startup refresh rate, color depth, RGB or YCbCr output, full or limited range, HiDPI scaling, Surround and laptop backlight control. These settings use boot arguments and require a restart after applying.

## Performance settings

**Basic** includes presets, built-in game profiles, foreground game priority and background GPU priority. Presets account for GPU architecture, Tensor Core support and the size of the BAR1 memory window.

| Preset | What changes |
| --- | --- |
| **Balanced** | Configures memory allocation, shader preparation and resource tracking for everyday apps. |
| **Gaming** | Adds hardware compute scheduling where supported or adjusts queue depth for games. |
| **Low Latency** | Limits the queue to four frames to reduce input delay. |
| **Driver Default** | Clears only the overrides managed by the presets. Per-app rules and unrelated settings stay in place. |

Click an active tuning preset again to return its settings to driver defaults. Use **Review & Apply** to save. [When do changes take effect?](#how-changes-take-effect)

**Advanced** lets you tune individual driver settings. Availability depends on the installed components and GPU.

| Area | Controls |
| --- | --- |
| Memory | Color and depth compression, BAR1 placement, shared VRAM budget, reserved display memory, spill to system RAM, buffer and image pools, IOSurface upload batches |
| Rendering | Metal hazard tracking, compute overlap, image layouts, hardware dispatch chaining (GDQ), early depth rejection, asynchronous transfers and synchronization |
| Shaders and latency | Background shader translation, worker counts, pipeline compilation, queue depth, cache size and cache cleanup |
| DLSS and ray tracing | MetalFX upscaling, DLSS model presets, Ray Reconstruction, Frame Generation, hardware ray tracing, ray queries, curves and the reported working set |
| Compute and compatibility | NVConv for Core ML and Metal Performance Shaders, Tensor Core precision, ANGLE over Metal, Metal 4 on macOS 26 and GPU accounting in Activity Monitor |
| Power and startup | GPU Boost, desktop power limits, laptop power budgets, runtime D3, PCIe power saving, wired RAM limits, copy-based display output, firmware delay and experimental multi-GPU support |

DLSS requires a compatible GPU and the relevant NGX libraries. On supported GPUs, select **NGX DLSS Not Installed** in Overview for setup instructions. NVControl enables the Frame Generation setting only on Ada or Blackwell GPUs with the required components. The game must also support it.

<details>
<summary><strong>Live controls, OpenGL, sleep and desktop tools</strong></summary>

These tools can change the running system directly. Check the action and any administrator prompt before proceeding.

- **Live kernel controls** adjust laptop TGP Boost, zero-copy display output, VSync, asynchronous presentation, surface tracking and VRAM pre-zeroing when the driver exposes them.
- **OpenGL / Zink** offers Turing anti-flicker and performance presets, presentation and threading controls, OBS compatibility, launcher environment export and a reset option. Relaunch the affected app and its launcher to pick up changes.
- **Game Mode** controls the installed game scheduling service and shows whether it is active.
- **Sleep and display wake** shows the detected machine profile and power settings. You can adjust or reset sleep preferences. The optional S3 recovery installer can replace matching NVRM and NVRMFB kernel extensions and change boot arguments. It requires administrator approval and a reboot.
- **Desktop tools** let you adjust or reset animation preferences for the Dock, Finder and windows.

</details>

## Programs

To cap one game at 60 FPS, leave **Default Global FPS Cap** at **∞** (unlimited), select **Pick .app…**, choose the game, set **60 FPS** and click **Add**. Review and apply the rule, then reopen the game. If a launcher starts a separate game process, enter that process name directly.

You can also set a global cap with per-app exceptions, allow specific sandboxed apps to use NVDEC, enable WebKit decoding or VideoToolbox NVENC encoding, and assign an app to a GPU index on compatible multi-GPU systems.

## Port Horizon RTX benchmark

Open **Test DLSS 4** or **Test Ray Tracing** from Overview or the menu bar. Drag the divider to compare the raw image with the upscaled result, or switch between native ray tracing and upscaled rendering. The benchmark runs in a separate process. Check the active renderer and scaler in the test window, since the app can fall back to another rendering path.

![Port Horizon RTX split view comparing the upscaled and raw scene](assets/screenshots/port_horizon_rtx.jpg)

- **Benchmark (20s)** records average and peak FPS, 1% and 0.1% lows, frame time and peak ray throughput. The charts align FPS with temperature, clock speed and power when those sensors are available. Run the other rendering mode to compare results.
- **Stress (20×)** runs twenty 10-second loops. Stability is the slowest loop’s average FPS divided by the fastest loop’s average FPS. A result of 97% or higher passes the app’s stability check.
- **Export Result (.json)** saves the results and telemetry so you can compare driver versions or presets later.

## How changes take effect

NVControl reads the local driver binaries, `/Library/GPUBundles/nvmtl/nvrm610.conf` and NVRAM `boot-args`. It rechecks the installation when the window regains focus or monitored files change. An unrecognized key or unreadable configuration can leave a control disabled, especially on custom driver builds.

For driver switches with **Auto**, **Off** and **On**, choose **Auto** to remove your override and inherit the driver setting. The row shows saved and unsaved values while you edit.

| Change | When it takes effect |
| --- | --- |
| Live display and kernel controls | Immediately, outside **Review & Apply** |
| OpenGL environment overrides | The next time the affected process starts |
| Presets, per-app rules and other `nvrm610.conf` edits | After **Review & Apply**, then an app relaunch or a logout for desktop changes |
| Boot arguments | After **Review & Apply** and a macOS restart |

Before saving staged changes, NVControl checks whether the driver or configuration changed while you were editing. It backs up the affected settings and reads them back after writing. The saved values can differ from what an already running app is using.

## System and recovery

**AppleVTD** shows the system service and the NVRM driver's DMA mapping decision separately. A system mapper can be active when the device flag is zero. Hover over the mapping result to inspect the raw flags. The decision comes from the loaded driver during this boot and is reported at driver scope.

Open **Frame flow** in Overview or System with ⇧⌘F for live per-interval activity and up to 60 recent samples. Select any stage to see its timing definition. CPU commit, matched queue acceptance, completion observation and GPU display copy timings can overlap. The moving streams represent observed activity. Display copy and flip rates count events, not player frames. Only uniquely identified outputs get per-head counters. A display configuration change resets the baseline.

The panel starts in counters-only mode. Opting into **Detailed timing** enables high-frequency WindowServer diagnostics, which can affect CPU usage and playback. Raw log messages stay out of the sample history. Pausing, hiding the panel or switching to replay stops the stream. With GeekAudio 3.4.1 r10, P010 timing also covers real bindings in ordinary submissions; it does not count decoded or displayed frames. The GPU copy tooltip distinguishes unavailable counters, a private path that is not enabled for this output, and a sample with no activity.

**Frame replay** loops a linked historical sample at 1/80 speed. Select a stage to pause at its midpoint. The three Dec 1 examples follow the same source to two selected flips, with incomplete attribution of other desktop inputs. Import a pre-linked Intel `verified-both-head-examples.json` witness dictionary (one boot, GPU, capture session and display layout, 1 ns ticks, up to 8 MiB). Each entry must have a source, per-head example path, buffered copy, writer check, swap and CPU-observed latch. Keep other GPU and display configurations in separate files. There is no panel scanout measurement. The app leaves the kernel trace gate alone.

Under **System → WindowServer policies**, use **Automatic AppleVTD optimization** to stage the supported Metal selectors and NVK fence setting together. **Auto** preserves equivalent selectors, inherits automatic defaults on capable plugins and uses explicit `applevtd` when needed. **Off** stages zero for supported selectors. Confirm with **Review & Apply**, then log out and back in. The shared P010 sweep policy stays independent.

Expand **Conditions and runtime records** to compare the saved configuration, the AppleVTD condition and a two-minute log sample. Only selected events are logged. Click **Refresh** to collect a new sample. An empty sample leaves runtime activity unconfirmed.

The `NVMTL_WS_FOLLOWUP_SUBMIT=applevtd` policy requires AppleVTD, both `NVMTL_WS_IDLE_SUBMIT` and `NVMTL_WS_READY_SUBMIT` set to `WindowServer`, and synchronization settings that permit advance submission. Hover over **Unmatched** to inspect a blocking setting. With tracing enabled, the driver logs the first acceptance and each multiple of 1,024. **Adjacent submit accepted** requires a matching WindowServer event from the current plugin build.

**System → WindowServer policies → Stutter troubleshooting** independently controls ready queue submission, single-surface handoff, and P010 active mapping retention. Switch each setting on or off independently. **Driver Default** removes that user override. Change one option at a time, apply, and log out and back in. No reboot is required. Try ready queue submission first for desktop stutter, and P010 active sweep for 10-bit video stutter.

The independent `NVMTL_WS_READY_BATCH=applevtd` policy shares the AppleVTD, idle and ready submission requirements. With tracing enabled, the driver records the first acceptance and each multiple of 512. The latest matching record shows the process total at that point and the depth of that batch (2–6).

The automatic group manages **NVK · Single binary fence wait** via `NVRM_EVENT_FENCE_SLEEP`. The runtime view shows the saved value, WindowServer eligibility and evidence for the current process. Older drivers default to off. The value `applevtd` selects WindowServer with AppleVTD present. An exact executable name selects that process directly. `NVRM_EVENT_WAIT=0` blocks the path. NVK logs its first successful timed event call per process on a graphics queue. The call may return immediately. NVControl checks startup and recent logs against the boot, process lifetime and NVK image UUID, then retains a verified call for that process. A missing record leaves execution unconfirmed.

**GPU and display counters** summarizes waits and copies, per-head retries, VBL phase and the VRAM pre-zero pool in four tiles. Select a tile for the full group and switch groups inside the detail window. Totals and changes over the most recent sampling interval appear side by side. Wait thresholds overlap. An expired copy may also count as skipped. Use the player's own counters to assess video drops.

Setting `NVMTL_P010_LINEAR_VRAM` or `NVMTL_SURFIN_LINEAR_VRAM` to `1` manually bypasses process and AppleVTD filtering. NVControl preserves and flags these existing overrides. When the installed driver logs a fifth direct P010 transfer, **Runtime records** shows the process total at that sample.

NVK timed waits and adjacent fence event count reuse have separate markers. NVControl verifies each against the boot, WindowServer lifetime and NVK image. The Metal policy table separates capability, configuration, eligibility and observed activity. Peer scheduling requires ready batches and inline scheduling. An early wake request leaves worker execution unconfirmed.

P010 linear VRAM and active sweep both require `NVMTL_P010_ASYNC=1`. Active sweep also requires `NVMTL_P010_MAPPING_PROFILE=dual-pool-ring`. Setting `NVMTL_SURFIN_UPLOAD=cpu` blocks both paths and IOSurface linear VRAM. The settings preview and runtime records identify unmet conditions while preserving the original configuration.

Copy retries and VBL phase checks are grouped by display head. The H0 reference counter tracks additional late callbacks identified by the reference phase. The VRAM pre-zero pool has its own hit and miss counters. Changes need two samples under the same driver and policy. Missing readings appear as unavailable.

- **Installation** lets you copy NVControl to `/Applications` if you opened it from another folder.
- **Tuning profiles** let you export your settings to JSON. On import, NVControl checks values against the local driver and stages the changes for review. You can see which overrides a profile from another Mac would add or remove.
- **Backups & Rollback** lists snapshots in `/Library/GPUBundles/nvmtl/backups`. The rollback button is available for entries that include a `rollback.sh` script.
- **Diagnostics** shows loaded kernel extensions, installed driver binaries, file hashes and raw configuration. Export a text report with GPU readings and driver details. NVControl filters the local username and private IPv4 addresses. Review the report before sharing it.

### Updating NVControl

Open **System → Software Updates** and choose **Check Now**. With automatic checks enabled, NVControl checks on launch at most once every 12 hours. Finish active tasks and apply or discard pending changes before choosing **Update & Restart**.

Starting with v2.1, NVControl downloads the release ZIP, checks its SHA-256 digest, validates the app bundle and replaces the installed copy. It removes the previous copy once the new window opens and attempts to restore it if startup fails. The app folder must be writable.

For a manual update, quit NVControl and replace the app using the [latest GeekAudio release](https://github.com/GeekAudio/NVControl/releases/latest). The app is ad hoc signed. The release page includes `SHA256SUMS` for the DMG and ZIP. Updating NVControl leaves the installed GPU driver in place.

## Build from source

Use an Intel Mac with Xcode and a Swift 6 toolchain. From the repository root, run the tests and build the app.

```bash
swift test
bash scripts/build_app.sh
open dist/NVControl.app
```

To create the DMG and ZIP in `dist/`, run `bash scripts/build_dmg.sh`.

## License

The source code uses the [MIT license](LICENSE). The benchmark models and textures have [separate licenses](CREDITS.md).
