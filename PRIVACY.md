# Privacy Policy / 隐私政策 — Spatial Wall - AV Player

**Effective Date / 生效日期**: 2026-12-13  
**Developer / 开发者**: Jie Lian  
**Contact / 联系邮箱**: [lianjie1101@gmail.com](mailto:lianjie1101@gmail.com)  
**Bundle Identifier**: `com.avplayer.spatialwall`

---

## 中文版

### 1. 数据收集与追踪声明
**Spatial Wall - AV Player**（以下简称“本应用”）不收集、不追踪、不分析、也不向任何开发者服务器或第三方广告/统计服务上传您的任何个人数据。本应用不包含任何第三方数据分析 SDK 或广告 SDK。

### 2. 本机存储的数据
为实现正常功能，以下数据仅保存在您自己的 Apple Vision Pro 设备本地，不会离开您的设备：
- **布局与播放偏好**（窗口布局路数、展示方式、环绕参数、画面排序、最近选择的视频书签或脱敏后的远程文件路径）：保存在本机 `UserDefaults`（沙盒内）。
- **WebDAV 服务器地址与用户名**：保存在本机 `UserDefaults`（沙盒内）。
- **WebDAV 密码**：使用设备专属权限（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`）加密保存在本机系统 **Keychain（钥匙串）** 中，不进入 `UserDefaults` 或日志。

### 3. 网络与局域网权限说明
- 当您主动连接 WebDAV 服务器时，本应用仅向您本人填写的目标服务器发送 `PROPFIND` 目录请求和视频流请求，并仅向同一来源（同协议、同主机、同端口）发送认证凭据。
- 本应用请求 **本地网络（Local Network）** 权限，仅用于在您主动输入局域网地址时连接您自己的家庭 NAS / WebDAV 服务器；公网 WebDAV 连接强制使用 HTTPS。

### 4. 如何删除您的数据
- 您可以在应用内点击右上角 **信息图标（关于与隐私）→「清除已保存的 WebDAV 配置与密码」**，或在 WebDAV 设置页点击 **「清除已保存配置」**，即可立即删除本地服务器信息与 Keychain 中的密码。
- 移除视频槽位或卸载本应用会清除本机保存的相关书签与偏好设置。

### 5. 联系我们
如对本隐私政策有任何疑问，请发送邮件至：[lianjie1101@gmail.com](mailto:lianjie1101@gmail.com)。

---

## English Version

### 1. Data Collection and Tracking
**Spatial Wall - AV Player** does **not** collect, track, profile, or transmit any personal data to the developer or any third party. The app contains no third-party analytics, advertising, or tracking SDKs.

### 2. Data Stored Locally on Your Device
To provide core playback functionality, the following information is stored strictly on your Apple Vision Pro device:
- **Layout & Playback Preferences** (grid layout, presentation style, screen order, security-scoped file bookmarks, and sanitized remote path references): stored locally in `UserDefaults`.
- **WebDAV Server URL & Username**: stored locally in `UserDefaults`.
- **WebDAV Password**: stored securely in the system **Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), never persisted to `UserDefaults` or device logs.

### 3. Network & Local Network Access
- When you configure a WebDAV source, network requests and credentials are sent **only** to the server you explicitly specify and are scoped strictly to that server's origin (scheme, host, and port).
- **Local Network** permission is used solely when you connect to a NAS or WebDAV server on your local network. Public WebDAV connections require HTTPS.

### 4. Deleting Your Data
- You can remove saved WebDAV configuration and Keychain credentials at any time inside the app via **About & Privacy (`i` button) → Clear Saved WebDAV Configuration & Password**, or from the WebDAV settings form.
- Clearing video slots or deleting the app removes all locally stored bookmarks and preferences.

### 5. Contact
If you have any questions about this Privacy Policy, please contact: [lianjie1101@gmail.com](mailto:lianjie1101@gmail.com).
