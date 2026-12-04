# SleepGuard · 睡眠守护

一个常驻菜单栏的小工具：**让 Mac 真正睡下去**。

很多机器不是「不会睡」，而是睡下之后被键盘、触摸板、蓝牙设备反复叫醒。SleepGuard 做了两件事——把该挡的休眠挡住，被叫醒之后自己再睡回去。

![菜单栏图标](docs/screenshot.png)

## 功能

左键点一下：弹出一个 5 秒倒计时，结束后进入睡眠并启动内置守护，同时把当前模式归位到「该休息一会儿了」。倒计时期间再点一次菜单栏图标、或点面板上的「取消」，都不会睡。

右键菜单切换三种常驻模式：

| 模式 | 系统睡眠 | 屏幕休眠 / 屏保 | 适用场景 |
| --- | --- | --- | --- |
| 能工智人使用中 | 阻止 | 阻止 | 人坐在桌前，屏幕必须一直亮 |
| 人工智能使用中 | 阻止 | **立即关屏** | 跑长任务、下模型，切过去就直接熄屏 |
| 该休息一会儿了 | 不阻止 | 不阻止 | 一切交还给系统默认行为 |

模式由 `caffeinate` 实现，对应参数分别是 `-d -i -m -u`、`-i -m`、无。切换到前两种模式时，守护会自动解除。

## 守护怎么工作

启动后每 120 秒检查一次，键鼠空闲时间直接由 CoreGraphics 在进程内读取（`CGEventSource`），不再启动 `ioreg` 子进程，也不依赖屏幕状态：

- 键鼠静止满 **240 秒**，且**显示器已经休眠**，才发一次 `pmset sleepnow` 补睡；
- 两次尝试至少间隔 **300 秒**，每小时最多 **6 次**，避免被触摸板拖成连续闪屏；
- 连续 **3 次** 检查都检测到键鼠活跃（约 4–6 分钟的真实操作），判定你回来了，自动解除，屏幕亮着也照常判断；
- **有人在场的亮屏时间累计满 30 分钟**（中途黑屏过也继续累计；「在场」指 5 分钟内有输入，纯误触唤醒的亮屏不计数），说明你正在看视频或工作，判定有人在用，自动解除；
- 切到「智人」或「AI」模式、退出应用，立即解除。

睡眠期间守护不运行、不唤醒机器：系统的 sleep 会冻结进程，醒来后才继续计时。

## 安装

**方式一：下载 Release（推荐）**

1. 从 Releases 下载 `SleepGuard.zip`，解压得到 `SleepGuard.app`；
2. 拖到 `/Applications`；
3. 首次打开时右键点击图标 → 「打开」（应用未做 Apple 公证，会被 Gatekeeper 拦一次）。

这种方式不会自动配置开机自启，需要的话见下一节。

**方式二：源码编译 + 自动安装**

```bash
git clone https://github.com/<你的用户名>/SleepGuard.git
cd SleepGuard
make install
```

`make install` 会编译、装进 `/Applications`（无权限时退到 `~/Applications`）、去掉隔离属性、写入开机自启的 LaunchAgent 并启动。

**方式三：只编译不安装**

```bash
make app          # 产物在 build/SleepGuard.app
```

## 开机自启

`make install` 已经写入 `~/Library/LaunchAgents/com.zhuyi.sleepguard.plist`。手动安装的话，自己写一份同样的 plist，把 `ProgramArguments` 指向应用内的 `Contents/MacOS/SleepGuard`，`RunAtLoad` 设为 `true` 即可。

## 卸载

```bash
# 1. 菜单栏右键 → 退出
# 2. 删除应用、自启项和数据
sudo rm -rf /Applications/SleepGuard.app
rm -f ~/Library/LaunchAgents/com.zhuyi.sleepguard.plist
rm -rf ~/.sleepwatch
```

## 系统要求

- macOS 13 及以上
- 官方 Release 是 universal binary（Apple Silicon + Intel）；自行编译也支持两种架构

## 原理与边界

- 只用系统自带的 `ioreg`、`pmset`、`caffeinate`，不联网、不上报、不需要辅助功能权限。
- 「补睡」用的是主动睡眠请求，优先级高于 Electron 应用常持的 `PreventUserIdleSystemSleep` 断言。
- 边界：守护只能在机器已经进入睡眠之后起作用。如果某个应用一直持有断言，且你从没主动睡过，机器仍会整夜醒着——那种情况需要手动点一次，或者干脆退出那个应用。
- 已知现象：部分蓝牙触摸板会在主机休眠时发出 HID 事件把机器叫醒。守护能把醒着的窗口从「整夜」压缩到「几分钟」，但想彻底消除，还是睡前关掉触摸板电源。

## License

[MIT](LICENSE)
