# SleepGuard · 睡眠守护

SleepGuard 是一款常驻 macOS 菜单栏的睡眠守护工具：**左键点击即可进入睡眠并启动内置守护，在机器被意外唤醒后自动补发睡眠请求，避免因反复唤醒导致整夜无眠；右键可在三种情景模式间切换（能工智人使用中 / 人工智能使用中 / 该休息一会儿了）。**

*A macOS menu-bar sleep utility: **left-click to go to sleep and arm a built-in guard that puts the Mac back to sleep after accidental wake-ups — so one stray wake-up doesn't cost you the whole night. Right-click to switch between three scene profiles (Working / AI Running / Resting).**

许多 Mac 并非无法入睡，而是入睡后被键盘、触摸板或蓝牙设备反复唤醒。SleepGuard 提供两层保障：在需要时阻止睡眠，并在意外唤醒后自动补睡。

*Many Macs don't fail to sleep — they keep getting woken up by keyboards, trackpads or Bluetooth devices. SleepGuard covers both sides: it blocks sleep when the Mac should stay awake, and puts it back to sleep after accidental wake-ups.*

![菜单栏图标 · Menu bar screenshot](docs/screenshot.png)

## 功能 · Features

### 左键：一键睡眠 · Left click: sleep now

左键点一下：弹出一个 5 秒倒计时，结束后进入睡眠并启动内置守护，同时把当前模式归位到「该休息一会儿了」。倒计时期间再点一次菜单栏图标、或点面板上的「取消」，都不会睡。

<p align="center">
  <img src="docs/countdown-light.png" width="360" alt="浅色倒计时面板 · Light countdown panel">
  <img src="docs/countdown-dark.png" width="360" alt="深色倒计时面板 · Dark countdown panel">
</p>

倒计时面板是一张暖白圆角卡片（`#F6F5F1`，带 18px 周期的极淡竖纹）：一圈墨色进度环捧着等宽大数字，三层薄阴影把卡片托在桌面上，字体是 MiSans。这套取值来自 `MG 素材库/规范/参考/style-rules.md` 的「锤科官网」规范（干净 + 稍拟物化 + 只有文字/物件/光），所以录像时和其他 MG 画面是同一套视觉语言。

顶部「月亮 + 睡眠守护」这一行，居中基准是**文字而不是整组**：`CTLineGetBoundsWithOptions(..., .useGlyphPathBounds)` 取四字的真实墨迹宽，让墨迹中心对齐卡片中线（实测落在 519.5，与进度环、大数字同轴），月亮作为浅色前缀挂在字左侧。把图标宽度也算进居中会稳定把字推到中线右边 9pt 以上——人眼判断这行正不正看的是字，所以一眼就是歪的。另有一处 `-2pt` 实测补偿：`NSTextField` 的实际绘制比 `CTLine` 墨迹稳定右偏约 3pt，不补会让字心落在 526。

面板浮在所有窗口之上，全屏应用前面也能出现。配色跟随系统外观自动切换：白天是暖白亮卡，夜里换成深灰卡（`#3E3E45 → #232327` 渐变，底部一道暗边、顶部 3pt 天光用竖向渐变淡出（alpha 0.06，只提亮边缘不结成一条带），阴影加重到 `0 10px 22px .26` / `0 32px 70px .30`）。暗色卡同样带 18px 竖纹，用 alpha 0.008 的半透明白叠在深底上（亮色版是差 4/255 的实色 `#F2F1ED`）——0.018 在深底上会明显像百叶窗。

天光那段有个坑：`NSGradient.draw(in:angle:)` 在 `angle: 90` 时把起始色放在**底边**，天光会变成「上暗下亮、下沿硬切回底色」的一条灰带（像个 bug 但不会报错）；要亮在顶部必须写 `angle: -90`。亮色版 `topHighlight` 的 alpha 是 0，这段根本不执行，所以它从来不会有这个问题。

渲染上有两处要紧的实现：卡面（阴影/底色/竖纹/描边）画一次缓存成位图，进度环只重绘自己那块区域——否则大模糊阴影每帧重算，CPU 会飙到 190%。

*Left-click: a 5-second countdown appears, then the Mac goes to sleep and the built-in guard starts, while the mode resets to "Resting". Clicking the menu-bar icon again or hitting "Cancel" during the countdown aborts it.*

*The countdown is a warm-white card (`#F6F5F1` with an 18px pinstripe) — an ink-coloured ring gauge around a tabular-figure numeral, lifted by three soft shadow layers, set in MiSans. The values come from the "Smartisan-official" style guide in my MG asset library, so a recording matches the rest of my motion-graphics footage.*

*It floats above all windows including full-screen apps, and follows the system appearance: warm white by day, a dark gradient card (`#3E3E45 → #232327`) at night. The countdown is a fixed 5 seconds; cancel it from the card or by clicking the menu-bar icon again.*

### 右键：切换模式 · Right click: switch modes

右键菜单切换三种情景模式：

*The right-click menu switches between three scene profiles:*

| 情景模式 · Profile | 系统睡眠 · System sleep | 屏幕休眠 / 屏保 · Display sleep / screensaver | 适用场景 · When to use |
| --- | --- | --- | --- |
| 能工智人使用中 · Working | 阻止 · Blocked | 阻止 · Blocked | 人坐在桌前，屏幕必须一直亮 · You're at the desk and need the screen on |
| 人工智能使用中 · AI Running | 阻止 · Blocked | **立即关屏 · Screen off immediately** | 跑长任务、下模型，切过去就直接熄屏 · Long tasks / model downloads; the screen turns off at once |
| 该休息一会儿了 · Resting | 不阻止 · Allowed | 不阻止 · Allowed | 一切交还给系统默认行为 · Everything back to macOS defaults |

模式由 `caffeinate` 实现，对应参数分别是 `-d -i -m -u`、`-i -m`、无。切换到前两种模式时，守护会自动解除。

*Modes are powered by `caffeinate` with `-d -i -m -u`, `-i -m` and none respectively. Switching to Working or AI Running disarms the sleep guard immediately.*

## 守护怎么工作 · How the guard works

启动后每 120 秒检查一次，键鼠空闲时间直接由 CoreGraphics 在进程内读取（`CGEventSource`），不再启动 `ioreg` 子进程，也不依赖屏幕状态：

*Once armed, it checks every 120 seconds. Keyboard/mouse idle time is read in-process via CoreGraphics (`CGEventSource`) — no `ioreg` subprocess, no dependency on display state:*

- 键鼠静止满 **240 秒**，且**显示器已经休眠**，才发一次 `pmset sleepnow` 补睡；
  *If keyboard/mouse have been idle for **240 s** and the **display is already asleep**, it sends one `pmset sleepnow` to resume sleeping.*
- 两次尝试至少间隔 **300 秒**，每小时最多 **6 次**，避免被触摸板拖成连续闪屏；
  *At least **300 s** between attempts and at most **6 per hour**, so a noisy trackpad can't turn it into a flicker loop.*
- 连续 **3 次** 检查都检测到键鼠活跃（约 4–6 分钟的真实操作），判定你回来了，自动解除，屏幕亮着也照常判断；
  *If **3 checks in a row** see recent input (about 4–6 minutes of real use), it decides you're back and disarms — even while the screen is on.*
- **有人在场的亮屏时间累计满 30 分钟**（中途黑屏过也继续累计；「在场」指 5 分钟内有输入，纯误触唤醒的亮屏不计数），说明你正在看视频或工作，判定有人在用，自动解除；
  ***30 minutes of accumulated screen-on time with someone present** (counted across blackouts; "present" means input within the last 5 minutes, so accidental wake-ups don't count) ⇒ you're watching or working, and the guard disarms.*
- 切到「智人」或「AI」模式、退出应用，立即解除。
  *Switching to Working or AI Running, or quitting the app, disarms it immediately.*

睡眠期间守护不运行、不唤醒机器：系统的 sleep 会冻结进程，醒来后才继续计时。

*While the Mac is asleep the guard does nothing and wakes nothing: sleep freezes the process, and timing resumes on wake.*

## 安装 · Installation

Release 里的 `SleepGuard.zip` 解压后是一个 `SleepGuard` 文件夹，里面有两个文件：`SleepGuard.app` 和 `install.command`。两种用法任选其一。

*The `SleepGuard.zip` release unzips into a `SleepGuard` folder containing two files: `SleepGuard.app` and `install.command`. Pick either method below.*

### 方式 A：手动安装 · Option A: Manual install

适合只想快速用起来、不需要开机自启的人。

*For people who just want to use the app and don't need launch at login.*

1. 把 `SleepGuard.app` 拖进「应用程序」（`/Applications`）。
   *Drag `SleepGuard.app` into `/Applications`.*
2. 首次打开会被 Gatekeeper 拦截（应用是 ad-hoc 签名，未做 Apple 公证）：
   - **macOS 13 / 14**：在应用上**右键 → 打开**，弹窗里再点「打开」；
   - **macOS 15 及以上**：右键可能被直接拦掉，需要打开 **系统设置 → 隐私与安全性**，拉到页面底部，找到被阻止的 SleepGuard 提示，点「仍要打开」，再按提示验证指纹或密码；
   - 或者打开终端执行：`xattr -d com.apple.quarantine /Applications/SleepGuard.app`。
   *First launch is blocked by Gatekeeper (ad-hoc signed, not notarized). On macOS 13/14: right-click → Open, then Open again. On macOS 15+: go to System Settings → Privacy & Security, scroll to the bottom, find the blocked SleepGuard notice, click "Open Anyway", and authenticate. Or run `xattr -d com.apple.quarantine /Applications/SleepGuard.app`.*
3. 这种方式**不会配置开机自启**，需要开机自启请用方式 B 或方式 C。
   *This method does not set up launch at login — use Option B or C if you want it.*

### 方式 B：双击脚本一键安装（含开机自启）· Option B: One-click installer script (includes launch at login)

1. 双击 `install.command`。
   *Double-click `install.command`.*
2. **弹出来的终端窗口是什么？** 不是让你敲命令——这个窗口只是脚本自动执行时的“进度显示器”，全程不需要输入任何命令或密码。它会依次完成：退出旧版本 → 把 `SleepGuard.app` 装进 `/Applications`（没有写入权限时自动改到 `~/Applications`）→ 清除下载隔离属性 → 写入开机自启配置（`~/Library/LaunchAgents/com.zhuyi.sleepguard.plist`）→ 启动应用。看到「✅ 安装完成」后，按任意键即可关闭窗口。
   *What is that Terminal window? You don't type anything — it is just a progress display while the script runs, and it never asks for a password. It quits any running copy, installs `SleepGuard.app` into `/Applications` (or `~/Applications` if not writable), clears the quarantine attribute, writes the launch-at-login plist, and opens the app. When you see "✅ 安装完成", press any key to close the window.*
3. **如果 `install.command` 被拦截**（提示「无法打开，因为来自身份不明的开发者」或「无法验证开发者」）：
   - **macOS 13 / 14**：在 `install.command` 上**右键 → 打开**，弹窗里再点「打开」；
   - **macOS 15 及以上**：如果右键打不开，去 **系统设置 → 隐私与安全性**，拉到页面底部找到被阻止的提示，点「仍要打开」，然后重新双击 `install.command`；
   - 也可以在终端里执行 `chmod +x install.command && xattr -d com.apple.quarantine install.command` 后重试。
   *If `install.command` is blocked ("unidentified developer"): right-click → Open, then Open again on macOS 13/14; on macOS 15+ use System Settings → Privacy & Security → Open Anyway. Or run `chmod +x install.command && xattr -d com.apple.quarantine install.command` in Terminal.*
4. 如果窗口提示找不到 `SleepGuard.app`，说明解压不完整，或 `install.command` 和 `SleepGuard.app` 不在同一个文件夹里——请把 zip 整个重新解压一次（不要在压缩包里直接双击运行）。
   *If the script says `SleepGuard.app` not found, re-extract the whole zip; both files must sit in the same folder — don't run it from inside the zip preview.*

### 方式 C：源码编译 + 自动安装 · Option C: Build from source and install

```bash
git clone https://github.com/kingz7-cmyk/SleepGuard.git
cd SleepGuard
make install
```

`make install` 会编译、装进 `/Applications`（无权限时退到 `~/Applications`）、去掉隔离属性、写入开机自启的 LaunchAgent 并启动。

*`make install` builds the app, installs it to `/Applications` (or `~/Applications` without permission), clears the quarantine attribute, writes the launch-at-login LaunchAgent and starts it.*

### 方式 D：只编译不安装 · Option D: Build only

```bash
make app          # 产物在 build/SleepGuard.app · output: build/SleepGuard.app
```

### App 图标 · App icon

图标是脚本画出来的，不靠设计稿，改配色改符号只要改脚本：

```bash
swift scripts/make-icon.swift sleep /tmp/icon.png   # 1024×1024 PNG
```

画面是**城墙夜景**：下方一段有砖石质感的城墙（含垛口、无压顶砖），夜空里一轮满月，墙头插一杆三角旗。无外环。

<p align="center">
  <img src="docs/icon-sleep.png" width="160" alt="SleepGuard 图标 · App icon">
</p>

坐标系 y 轴向上，墙底固定在 y=100，所以 `wallTop` **越大墙越高**——"把墙降下去"是把这个数改小，别改反。

几个踩过的点：

- **不要压顶石**。墙顶就该是最上一排砖的顶棱。让砖行正好落在墙顶（`brickH = (wallTop - 100) / 行数`，垛口高度取砖高的整数倍），墙才是"砌到这儿就停了"，而不是"被迫盖了一条水泥带"。垛口高度不是砖高整数倍时，顶上一排会被切成半块砖，远看很脏。
- **立体感靠砖的四道棱，不靠砖面渐变**。上棱白 0.065、左棱白 0.035、下棱黑 0.17、右棱黑 0.075，再加侧光 `-45°`。砖面铺平滑上下渐变正是塑料味的来源。
- **砖色是中性偏冷的灰**（R 0.98 / G 1.00 / B 1.06），不是暖砖色——暖调版在深色夜景里会跳成"陶土"。
- 砖宽带一点不齐（`±5`）、每块砖一片随机明暗斑、粒 / 旧痕 / 斑驳都只压在墙面 clip 内，否则会溢到夜空里形成一条拱形暗影。
- 旗是**三点直线的三角旗**，不用贝塞尔带弧度——弧度在小尺寸下只会读成"皱"；直边三角在 32px 下仍然是个三角。
- 夜空光晕必须用 `CGGradient` + `drawRadialGradient`，用带 alpha 的 `NSGradient` 会在深底上整片发黑。

当前参数：墙顶 400、垛口顶 475、砖 96×37.5（墙身 8 行、垛口 2 行）、月亮中心 (352, 752) r118、旗杆 461→610、旗 138×80。

`Resources/AppIcon.icns` 由这张图按 16/32/128/256/512 + @2x 出 iconset 再 `iconutil -c icns` 生成，`Info.plist` 里 `CFBundleIconFile` 指向 `AppIcon`，`build-app.sh` 负责拷进包。

> 旗杆上的月牙、以及更早的"月壤 + 凹刻月牙"都已被否。原因是月牙与"睡眠"的关联在 32px 下读不出来，且与月亮重复。

## 开机自启 · Launch at login

`make install` 已经写入 `~/Library/LaunchAgents/com.zhuyi.sleepguard.plist`。手动安装的话，自己写一份同样的 plist，把 `ProgramArguments` 指向应用内的 `Contents/MacOS/SleepGuard`，`RunAtLoad` 设为 `true` 即可。

*`make install` writes `~/Library/LaunchAgents/com.zhuyi.sleepguard.plist`. For a manual install, create the same plist pointing `ProgramArguments` at `Contents/MacOS/SleepGuard` inside the app and set `RunAtLoad` to `true`.*

### 外部触发睡眠（kill -USR1）

```bash
kill -USR1 $(pgrep -x SleepGuard)     # 等价于点一下菜单栏左键：5 秒倒计时 → 睡眠
```

`SIGUSR1` 在 App 里由 `DispatchSourceSignal` 接住并转给 `forceSleep()`。**必须保留这段注册**：POSIX 里 `SIGUSR1` 的默认动作是「终止进程」，没有处理器时这条命令不会睡，而是直接把守护杀掉；又因为 LaunchAgent 是 `RunAtLoad`（不是 `KeepAlive`），被杀后不会自己回来。2026-12-25 晚上就是这样：发完信号机器没睡，守护也消失了。

## 卸载 · Uninstall

```bash
# 1. 菜单栏右键 → 退出 · Right-click the menu-bar icon → Quit
# 2. 删除应用、自启项和数据 · Remove the app, login item and data
sudo rm -rf /Applications/SleepGuard.app
rm -f ~/Library/LaunchAgents/com.zhuyi.sleepguard.plist
rm -rf ~/.sleepwatch
```

## 系统要求 · Requirements

- macOS 13 及以上 · macOS 13 or later
- 官方 Release 是 universal binary（Apple Silicon + Intel）；自行编译也支持两种架构
  *Official releases are universal binaries (Apple Silicon + Intel); building from source supports both architectures too.*

## 原理与边界 · How it works & limits

- 只用系统自带的 `ioreg`、`pmset`、`caffeinate`，不联网、不上报、不需要辅助功能权限。
  *Uses only built-in `ioreg`, `pmset`, `caffeinate` — no network, no telemetry, no Accessibility permission.*
- 「补睡」用的是主动睡眠请求，优先级高于 Electron 应用常持的 `PreventUserIdleSystemSleep` 断言。
  *"Resume sleep" is an explicit sleep request, which outranks the `PreventUserIdleSystemSleep` assertion held by Electron apps.*
- 边界：守护只能在机器已经进入睡眠之后起作用。如果某个应用一直持有断言，且你从没主动睡过，机器仍会整夜醒着——那种情况需要手动点一次，或者干脆退出那个应用。
  *Limit: the guard only acts after the Mac has actually gone to sleep. If an app keeps holding an assertion and you never initiate sleep yourself, the Mac will still stay awake all night — click once manually, or quit that app.*
- 已知现象：部分蓝牙触摸板会在主机休眠时发出 HID 事件把机器叫醒。守护能把醒着的窗口从「整夜」压缩到「几分钟」，但想彻底消除，还是睡前关掉触摸板电源。
  *Known quirk: some Bluetooth trackpads wake the Mac with HID events while it sleeps. The guard shrinks awake windows from "all night" to "a few minutes"; to eliminate them completely, power off the trackpad before sleep.*

## License · 许可证

[MIT](LICENSE)
