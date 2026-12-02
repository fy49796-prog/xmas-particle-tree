# 粒子圣诞树 · xmas-particle-tree

TouchDesigner 做的冰蓝银白粒子圣诞树：约 36 万个粒子，握拳聚成树、张开散成星尘，聚好后顶星点亮、慢慢呼吸。可以全屏展示，也可以直接录成 1080p60 的 H.264 成片。

![树](%E6%88%AA%E5%9B%BE/m3_tree.jpg)

| 星尘 | 顶星点亮 |
|---|---|
| ![星尘](%E6%88%AA%E5%9B%BE/m3_dust.jpg) | ![顶星](%E6%88%AA%E5%9B%BE/m3_star_sheet.jpg) |

## 功能

- **聚 / 散**：每个粒子按高度有自己的延迟，聚拢时从底部往上长、螺旋飞入（约 2.5 秒），散开约 1.8 秒，散开后是铺满全屏、有纵深的 curl noise 星云。
- **细节**：顶星点亮 + 呼吸、缎带流光、闪烁、带景深的雪、树的自转和镜头缓慢漂移、调色。
- **手势**（MediaPipe）：握拳聚、张开散、半开停在中间，手左右移动带动视角；有死区、去抖和限速，手离开后保持 3 秒再慢慢回到树。可以一键标定。
- **骨架小窗**：跟随手的位置自动放大，显示骨架和张开度。
- **Perform 全屏**：打开工程直接进入可展示状态，Esc 退出。
- **录制**：一键倒数录制，ProRes 录完自动用 ffmpeg 转 H.264，并检查丢帧；另有非实时的「纯净版」一键录制。
- **性能**（MacBook Pro，Intel 版 TD 跑在 Rosetta 下）：Perform 模式 60 fps，圣诞树自身 CPU 约 1 ms/帧。

## 需要

- **TouchDesigner 2025**（在 2025.33230 上做的，用了 POP，较早的版本打不开）。
- **MediaPipe TouchDesigner 插件**（只有手势需要，没有它树照常显示）：
  从 [torinmb/mediapipe-touchdesigner 的 Releases](https://github.com/torinmb/mediapipe-touchdesigner/releases) 下载（做的时候用的是 v0.6.1），把里面的 `MediaPipe.tox` 放到本仓库的 `toxes/` 文件夹里。这个文件约 187 MB，超过 GitHub 单文件上限，所以没有放在仓库里。
- **ffmpeg**（只有录制需要）：工程里写死了 Homebrew 的位置 `/opt/homebrew/bin/ffmpeg`，用 `brew install ffmpeg` 安装。录制转码的脚本 `code/sh/encode_h264.sh` 是按 macOS + Apple 芯片写的。
- 摄像头（手势用）。第一次打开时 macOS 会询问摄像头权限。

## 用法

1. 下载或 clone 本仓库，按上面放好 `toxes/MediaPipe.tox`。
2. 用 TouchDesigner 打开 `xmas_tree.toe`。会自动全屏显示完整的树、打开手势；按 **Esc** 退出全屏。
3. 所有参数都在 `/project1/xmas/control` 上（Xmas / Hand / Show 三页）。

按键、手势、每个参数的作用、录制和重新标定，详见 **[使用说明.md](%E4%BD%BF%E7%94%A8%E8%AF%B4%E6%98%8E.md)**。

## 文件

| 位置 | 内容 |
|---|---|
| `xmas_tree.toe` | 工程，所有内容在 `/project1/xmas` 里 |
| `code/glsl/` | 着色器：树和星云的生成（GLSL POP）、粒子渲染（GLSL MAT）、后期、骨架小窗 |
| `code/py/` | Python：手势控制、骨架跟随、Perform、录制、开销统计 |
| `code/sh/encode_h264.sh` | 录制后的转码和帧数核对 |
| `toxes/` | 放 `MediaPipe.tox` 的地方（不在仓库里） |
| `截图/` | 制作过程中各阶段的截图和预览视频 |

工程里的 DAT 和 `code/` 下的文件是同步的，直接改文件，TD 里就会生效。录制的成片会存到 `成片/`（第一次录制时自动创建，不在仓库里）。

说明：制作时工程里有一个 TDMCP 桥接组件（让 AI 助手操作 TD 用的开发工具），公开的这份 `xmas_tree.toe` 已经去掉了它，不影响任何功能。
