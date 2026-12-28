# 亮相 Liangxiang

[English](README.md) · 中文

让 macOS 的 Dock 图标活过来：鼠标停下，它在原位轻轻动一下；继续停 1 秒，它跳出来演一整段。

[![演示](media/demo.gif)](media/demo.mp4)

[完整视频](media/demo.mp4)。画面由应用自己的动画代码在模拟的 Dock 里录制，状态是示例数据。

## 停多久，演多少

| 鼠标 | 图标 |
|---|---|
| 划过 | 不动 |
| 停下 | 图形在图标里动一下，不弹卡片 |
| 停满 1 秒 | 跳出来完整表演并介绍自己；同一个应用 10 分钟内只自动演一次 |
| 按 ⌥ | 随时完整表演 |
| 点击或移开 | 收场 |

平时怎么动由图标的形状决定，不需要逐个配置：成对的小点会眨，拼色的接缝会像翅膀一样扇，齐底的柱子会长高，转得回来的会转，一头轻的会甩尾巴。

动多少由鼠标决定：从哪边进来就往哪边晃，划得越快动得越大，鼠标停住它也停住。在图标上来回划，可以拨动轮子、让鼠标下的柱子长高，成对的眼睛会盯着鼠标看。

两个时间可以改，单位是秒：

```bash
defaults write local.liangxiang dwell -float 1.5
defaults write local.liangxiang rest -float 1800
```

自带 Dock 图标插件的应用会自己换图标。亮相会从该应用的设置里找到当前那张；判断不了时，只在按 ⌥ 时表演。

## 完整表演在说什么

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
ditto build/Liangxiang.app ~/Applications/Liangxiang.app
open ~/Applications/Liangxiang.app
```

第一次打开后，按窗口提示在“系统设置 → 隐私与安全性 → 辅助功能”里打开「亮相」。这个权限用来识别指针停在哪个 Dock 图标上。应用不联网。

它在后台运行，不占 Dock 和菜单栏。要暂停、退出或设为登录时打开，再打开一次「亮相」即可。

默认是临时签名，重新编译并替换后，需要重新打开一次这个权限。

界面和台词跟随系统语言：中文系统显示中文，其他语言显示英文。也可以在“系统设置 → 通用 → 语言与地区 → 应用程序”里单独指定。

## 改台词和动作

放在 `~/Library/Application Support/Liangxiang/`，保存后下次悬停生效，键是应用的 Bundle ID。

`intros.json` 是中文台词，`intros.en.json` 是英文台词：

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
- `Instinct.swift`：分析图形的色块、接缝、对称性和重心，选出平时的小动作，并按给定的姿势画出一帧。
- `Spirit.swift`：平时小动作的物理，弹簧、摩擦和卡位都由鼠标推动，停稳后不再刷新。
- `Motion.swift`：完整表演是「时间 → 姿态」的函数，包括蓄力、重力、压扁拉长和落地余震，采样成 Core Animation 关键帧。
- `Dock.swift`：通过辅助功能接口监听 Dock 当前选中的图标。

## 许可

[MIT](LICENSE)。演示中出现的应用图标和名称归各自所有者所有，本项目与它们没有关联。
