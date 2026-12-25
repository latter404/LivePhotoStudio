<p align="center"><img src="Assets/AppIcon.png" width="88" alt="实况工坊图标"></p>

<h1 align="center">实况工坊 · LivePhoto Studio</h1>

<p align="center">原生 macOS 视频转实况照片与 GIF 工具</p>

<p align="center"><a href="https://github.com/latter404/LivePhotoStudio/releases/latest">下载安装</a> · <a href="README.en.md">English</a> · <a href="RELEASE_NOTES.md">版本说明</a> · <a href="https://github.com/latter404/LivePhotoStudio/issues">反馈问题</a></p>

**macOS 14+ · Apple 芯片 / Intel · 简体中文 / English · MIT 开源**

实况工坊是一款原生 macOS 应用，用于将视频片段制作成实况照片（Live Photo）或 GIF。全部处理默认在本机离线完成，无需安装 FFmpeg、Python、Homebrew 或 Xcode。

## 功能展示

![实况工坊编辑器：视频预览、时间轴选区与输出设置](Assets/editor-1.8.0.png)

![实况工坊自定义输出：分辨率、帧率、编码与 HEIC/JPEG 封面格式](Assets/output-1.8.0.png)

![实况工坊 GIF 输出设置与体积预估](Assets/output-gif-1.8.0.png)

![实况工坊已处理列表：类型筛选、多选预览与批量操作](Assets/processed-1.8.0.png)

![实况工坊实况拼图：多段实况照片拼图与声音选择](Assets/collage-1.8.0.png)

## 主要功能

- **视频转实况照片与 GIF**：拖动时间轴选择片段与封面帧（拖动时显示精确时间气泡），支持导入外部 `JPG / HEIC / PNG` 作为实况静止封面（自动保留原图 HDR 增益图与方向），并支持长任务取消、实时进度与轻量完成提示。
- **默认三秒与自定义时长**：默认将最终播放时长控制在 3 秒以内，也可以拖动选区两端自由调整时长。
- **变速与 GIF 体积优化**：支持 `0.25×`、`0.5×`、`1×`、`1.5×`、`2×`、`4×` 变速；GIF 支持处理前体积预估、顺序解码加速与帧间脏区域压缩。
- **裁切、旋转、水印与静音**：支持常见横竖比例与自由裁切、左右 90° 无黑边旋转、文字/图片水印（可调大小、透明度并自由拖动）以及一键静音。
- **全链路 HDR 与 HEIC 封面**：无画面修改时优先直接封装；自定义输出支持 480p–8K、24/25/30/50/60 fps、H.264/HEVC；面对 HLG/PQ HDR 视频，HEVC 路线（含裁切、变速、水印与实况拼图）自动保留 10-bit HDR 视频并写入带 HDR Gain Map 增益图的 `.JPG` / `.HEIC` 封面。
- **连续处理与批量交付**：连续点击「处理」累积多个片段，在「已处理」中按类型筛选（全部 / 实况 / GIF）、键盘 `↑/↓` 切换预览、直接拖出文件或复制 GIF，支持多选、导出、添加到照片、隔空投送、在访达中显示及存储空间管理。
- **实况拼图**：支持 2–9 张实况照片拼接，默认纵向排列不同素材、拖动排序、指定保留声音的素材或全静音，保留完整实况照片结构（已生成的拼图不会再次作为拼图输入）。
- **原生 Mac 体验**：支持拖放、Finder 一级右键入口、快捷键（`空格` 播放/暂停、`←/→` 微调封面、`⌘[` / `⌘]` 旋转、`⌘E` 导出、`⌘O` 打开）、首次使用引导、中英文界面与浅色／深色外观。

## 下载与安装

1. 前往 [Latest Release](https://github.com/latter404/LivePhotoStudio/releases/latest) 下载 `LivePhotoStudio-x.y.z-macOS.zip`。
2. 解压后将「实况工坊.app」拖入「应用程序」文件夹（升级前请先退出旧版本）。
3. **首次打开提示处理**：由于当前版本采用 ad-hoc 签名（尚未接入 Apple Developer ID 公证），首次打开时 macOS 可能会拦截提示无法验证开发者。请按以下任一方式放行：
   - **图形界面**：尝试打开一次后，打开「系统设置 → 隐私与安全性」，在底部「安全性」区域点击「仍要打开」并输入密码确认。
   - **终端命令**：
     ```sh
     xattr -dr com.apple.quarantine /Applications/实况工坊.app
     ```

## 使用方式

拖入视频，或点击放置框／按 `⌘O` 选择文件；在右侧调整画面与输出参数后点击「处理」。如需连续制作多个片段或拼图，在「已处理」中进行批量操作。

| 目的 | 操作 |
| --- | --- |
| 保存到照片图库 | **添加到照片** |
| 发给 iPhone / 其他设备 | **隔空投送** |
| 保存到本地文件夹 | **导出**：实况照片为配对的 `JPG`/`HEIC` + `MOV`，GIF 为 `.gif` |

导出文件直接写入所选目录，不会为每条结果额外套文件夹，也不会覆盖已有文件。使用 Finder 右键入口前，请在「系统设置 → 通用 → 登录项与扩展 → 访达扩展」中启用「实况工坊 Finder」。

## 画质、隐私与输出说明

- **直接封装与重编码**：未裁切、未加水印、未变速且未改动输出参数时，源编码支持的情况下会优先直接封装；仅旋转 90° 通过方向元数据完成，不增加黑边。
- **HDR 说明**：原视频为 HLG/PQ HDR 时，直出或 HEVC 重编码（含裁切、变速、加水印与实况拼图）均自动保留 10-bit HDR 视频，并在 macOS 15+ 上为 `.JPG` 与 `.HEIC` 封面嵌入 HDR Gain Map（macOS 14 上 `.HEIC` 输出 10-bit HDR 封面）；编码选 H.264 或导出 GIF 时输出为标准动态范围（SDR）。
- **GIF 说明**：GIF 最多 256 色且不含声音；4K 等高分辨率原尺寸 GIF 体积较大，建议按需在「自定义」中适当降低分辨率或帧率。
- **实况配对说明**：实况照片由一张静态图与一段视频配对组成，导出的 `JPG`/`HEIC` 与 `MOV` 需成对保存；普通文件预览器不一定显示 `LIVE` 标识。
- **本机隐私**：所有视频解码、转码与封装均在本机完成，无网络上传；仅在你主动点击「添加到照片」「隔空投送」或「导出」时才交给对应系统功能或写入指定位置。

## 语言与外观

| 设置 | 可选项 |
| --- | --- |
| 界面语言 | 跟随系统、简体中文、English |
| 外观 | 跟随系统、浅色、深色 |

可在菜单栏「设置」中随时切换，也可通过「设置 → 使用引导」重新查看新手引导。

## 开源许可与第三方声明

作者：[latter404](https://github.com/latter404)。本项目源码采用 [MIT License](LICENSE) 开源。

- [Revive](https://github.com/Ed3110/Revive)：部分转换、验证与测试代码基于或改写自该项目，保留其 MIT 版权与许可。
- [makelive](https://github.com/RhetTbull/makelive)：实况分享封装参考，保留其 MIT 版权与许可。

详细归属与参考版本见 [第三方声明](Licenses/THIRD_PARTY_NOTICES.txt)，完整许可文本亦可直接在应用内「关于 → 开源许可」中查看。Apple 系统框架、SF Symbols、产品名称及应用图标不由本项目重新授予 MIT 许可。

## 从源码构建

构建需要完整版 Xcode、macOS SDK 与 Python 3（Python 仅用于打包与包结构校验，非运行依赖）：

```sh
zsh build.sh
swift test
```

测试代码位于 [Tests/LivePhotoStudioTests](Tests/LivePhotoStudioTests)。
