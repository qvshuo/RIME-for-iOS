<p align="center">
  <img width="96" height="96" src="images/logo.png" alt="RIME for iOS logo">
</p>

# RIME for iOS

一款极简的 iOS 拼音输入法，基于 RIME 引擎。

## 特性

- **全拼输入**：朙月拼音方案，支持中英混输
- **多设备同步**：通过 WebDAV 同步用户词库与自定义短语
- **深浅色跟随**：外观自动适配宿主应用深浅色模式

## 截图

<p align="center">
  <img width="315" src="images/screenshots/light.png" alt="RIME for iOS 浅色模式">
  <img width="315" src="images/screenshots/dark.png" alt="RIME for iOS 深色模式">
</p>

## 安装

1. 从 [Releases](../../releases) 下载未签名 IPA，再通过自签工具安装。
2. 前往「设置」>「通用」>「键盘」>「键盘」>「添加新键盘…」，选择 **RIME for iOS**。
3. 点按 **RIME for iOS**，开启「允许完全访问」。
4. 打开 **RIME for iOS** 下载并安装词库。安装完成后日常输入可离线使用，需要更新上游词库时点按「检查更新」。

## 同步设置

在 **RIME for iOS** 中打开「同步」，填写 WebDAV 服务器（HTTPS）、用户名和密码后点按「保存」（同步目录和设备标识可留空），再点按「立即同步」。查看运行记录可打开「日志」，需要获取键盘最新记录时点按「刷新」。

多台设备设置不同的「设备标识」即可互相同步词库（默认 `iPhone`）。

## 隐私

- 词库学习完全在本机进行，不上传任何按键内容；
- 同步仅在你主动触发时进行，且只传输用户词库与自定义短语；
- 凭据保存在受 iOS 数据保护、排除备份的配置文件中。

## 许可

源代码以 [MIT](LICENSE) 许可发布；内置的 librime 及 RIME 数据遵循其各自的开源许可，详见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
