# 亮相 Liangxiang

把鼠标停在 macOS 的 Dock 图标上，图标里的图形会跳出来，演一小段，告诉你它是干什么的、现在怎么样。

*Hover a macOS Dock icon and its glyph jumps out in 3D to act out what the app does and how it is doing. English notes [below](#english).*

[![演示](media/demo.gif)](media/demo.mp4)

[完整视频](media/demo.mp4)。画面由应用自己的动画代码在模拟的 Dock 里录制，状态是示例数据。

## 动作在说什么

**它是干什么的**：Slack 炸成几块再拼回来，鲸鱼喷水，废纸篓把文件吃掉，Antigravity 失重翻身，其他图标会掏出自己管的东西。

**它现在怎么样**，全部取自本机的真实状态：

| 状态 | 动作 |
|---|---|
| 没有运行 | 演完就打盹，冒 Z |
| 两周以上没打开 | 跳出来时抖落一层灰 |
| CPU 占用高 | 动作变快，头顶冒汽 |
| 有 N 条待处理 | 掉 N 颗珠子（最多 8 颗），一直跳着催你 |

## 安装

需要 macOS 14 或更高版本，以及 Xcode 16 或对应的命令行工具。

```bash
git clone https://github.com/starding/liangxiang.git
cd liangxiang
./build.sh
ditto build/亮相.app ~/Applications/亮相.app
open ~/Applications/亮相.app
```

第一次打开后，按窗口提示在“系统设置 → 隐私与安全性 → 辅助功能”里打开「亮相」。这个权限用来识别指针停在哪个 Dock 图标上。应用不联网。

默认是临时签名，重新编译并替换后，需要重新打开一次这个权限。

## 改台词和动作

放在 `~/Library/Application Support/Liangxiang/`，保存后下次悬停生效，键是应用的 Bundle ID。

`intros.json` 是台词：

```json
{ "com.apple.finder": "文件都归我管，找东西先来问我。" }
```

`acts.json` 是动作，写法是「动作 道具 道具 道具」。道具可以是 [SF Symbols](https://developer.apple.com/sf-symbols/) 的名字，也可以是几个字母：

```json
{ "com.apple.finder": "plain doc.fill folder.fill photo.fill" }
```

| 动作 | 效果 | 动作 | 效果 |
|---|---|---|---|
| `plain` | 蹦跳 | `grow` | 零件逐根长高 |
| `windmill` | 像风车一样转 | `steps` | 零件接力跳 |
| `spout` | 喷水 | `clones` | 分身 |
| `float` | 失重 | `beat` | 心跳 |
| `burst` | 零件四散再聚拢 | `swallow` | 吞下道具 |

## 怎么做到的

- `Sculptor.swift`：从图标边缘向内识别底板，把图形抠下来，补全底板，再按连通区域拆成零件。拆不开的图标整块出场。
- `Motion.swift`：所有动作都是「时间 → 姿态」的函数，包括蓄力、重力、压扁拉长和落地余震，采样成 Core Animation 关键帧。
- `Dock.swift`：通过辅助功能接口监听 Dock 当前选中的图标。

## English

- **What it does:** Slack bursts apart and reassembles, the whale spouts, the Trash swallows files.
- **How it is doing:** apps that are not running doze off, busy ones speed up and steam, and pending badges drop as beads.
- **Build:** run `./build.sh` (macOS 14+, Xcode 16+ or its command line tools), then grant Accessibility access so the app can tell which Dock icon you are hovering. It makes no network requests.
- **Language:** the built-in lines are in Chinese. Override them in `~/Library/Application Support/Liangxiang/intros.json`.

## 许可

[MIT](LICENSE)。演示中出现的应用图标和名称归各自所有者所有，本项目与它们没有关联。
