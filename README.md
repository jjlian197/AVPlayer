# AV Player

面向 visionOS 1.0 及以上的九路空间视频墙。

## 当前功能

- 1、4、9 宫格切换
- 内置 3 段免版权示例视频，支持在工具栏或空画面菜单一键加载“示例墙”体验九路与 180° 环绕（支持“退出示例”无损恢复原视频墙；3 段视频 `DemoSpace1.mp4`、`DemoSpace2.mp4`、`DemoSpace3.mp4` 均由 `ffmpeg` `lavfi` 数学合成滤镜 `mandelbrot` / `testsrc2` / `smptebars` 与 `anullsrc` 静音轨道生成，不含第三方版权素材）
- 从系统“文件”界面选择本地、网盘或 NAS 视频（原生 `AVPlayer` 支持 `mp4`、`mov`、`m4v`、`m3u8`）
- 内置 WebDAV 源：使用 `PROPFIND` 浏览目录，凭据保存到 Keychain，`AVPlayer` 直接播放视频 URL
- 每一路独立播放控制
- 单路音频选择，以及全部播放、暂停和静音
- 全部播放会在视频结束后重新从头播放；全部静音支持再次点击恢复声音
- 单画面聚焦、播放失败重试和画面位置交换
- 平面网格与弧形陈列两种空间窗口布局
- 180° 环绕中轻点任一画面进入单屏播放，再次轻点返回环绕
- 使用 security-scoped bookmark 恢复最近选择的视频

## 运行与网络策略

使用 Xcode 打开 `AV Player.xcodeproj`，选择 Apple Vision Pro 模拟器或真机运行。首次运行时，可点击工具栏“示例墙”快速体验，或在任意空画面中选择视频。

NAS 视频需要先通过“文件”App 中的 SMB 位置或相应网盘文档提供器访问。
WebDAV 视频可在空画面或“更换视频”菜单中选择。密码保存在本机 Keychain；系统配置 `NSAllowsLocalNetworking`，仅局域网地址允许 `http://`，公网 WebDAV 仅支持 `https://`。

### 验证步骤

- 一键点击“示例墙”：九路示例画面自动装片并播放，支持进入 180° 环绕与单屏聚焦切换。
- 原生支持的 MP4 / MOV / M4V / M3U8：正常播放与进度控制。
- 无效文件或断网：显示凭证脱敏的错误提示并支持重试。
- Debug 模式可配合 `--nine-video-smoke-test` 启动参数及 `Documents/TestVideos` 进行九路本地测试（Release 构建不包含测试装片逻辑）。
- 模拟器命令行构建可使用 `ARCHS=arm64`（或通用 `visionOS Simulator` 目标）。
