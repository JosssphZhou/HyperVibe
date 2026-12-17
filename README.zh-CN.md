# RemoteFlow

[English](README.md) | [下载页面](https://github.com/JosssphZhou/RemoteFlow/releases)

用 Siri Remote 控制 Mac。沿触控圆环滑动可以滚动页面，按电视键可以打开应用轮盘。每个应用都能使用独立的按键配置。

## 开始使用

目标设备为运行 macOS 13 或更高版本的 Apple 芯片 Mac 和第三代 USB-C Siri Remote（A2854）。本项目使用 macOS 私有框架，系统升级可能影响兼容性。实体遥控器验收尚未完成。

1. 退出 HyperVibe 等其他遥控工具。打开 Mac 的「系统设置 → 蓝牙」，将遥控器移近 Mac，同时按住返回键与音量加键进行配对。
2. 按下文编译，或在 Beta 发布后下载应用压缩包。把 RemoteFlow.app 拖入「应用程序」，打开后从菜单栏进入设置。
3. 在「隐私与安全性」中允许「辅助功能」和「输入监控」，分别用于控制键鼠和读取遥控器输入。按提示重新启动应用。
4. 选择推荐配置、空白配置，或复制原 HyperVibe 配置。原文件保持不变。配置可以运行 Shell 和 AppleScript，请只导入可信文件。
5. 打开「按键」，从左侧选中应用，点击中间的遥控器按键，在右侧指定动作。也可以开启「识别遥控器按键」，按一下实体键定位到对应设置。文本框按回车保存。

## 推荐配置

| 操作 | 功能 |
| --- | --- |
| 电视键 | 打开或关闭轮盘 |
| 触摸圆环，再按中心键 | 选中并打开应用 |
| 返回键 | 单按删除，按住连续删除。轮盘打开时取消选择 |
| 播放与暂停 | 回车 |
| 音量加、减 | 撤销、重做 |
| 电源键 | 最小化当前窗口 |
| 语音键 | 按住 Fn，通过 Mac 麦克风听写 |

在「轮盘」里添加或排序应用、快捷键和网址。若 Codex 的安装位置不同，请重新选择应用。连续快捷键用英文逗号分隔，例如 `cmd+c, cmd+v`。运行「快捷指令」时填写对应名称。点「添加」创建应用配置，未单独设置的按键会继承全局配置。空白配置保留原生操作。

Typeless 听写后自动发送默认关闭。开启后，程序可能直接按回车提交文字，目前仅适配能识别的中文 Codex 输入框。为避免误打开音乐，运行期间应用会暂停系统遥控服务，正常退出时恢复。

## 从源码编译

安装包含 macOS SDK 的 Xcode，在仓库根目录执行以下命令。

```sh
cd app
./build.sh
HYPERVIBE_VERSION=0.1.0 HYPERVIBE_SIGN_MODE=adhoc ./create_app_bundle.sh
open RemoteFlow.app
```

本地构建使用临时签名。配置保存在 `~/.config/remoteflow/config.jsonc`，可参考[推荐示例](examples/wheel.jsonc)。[上游历史文档](UPSTREAM.md)包含旧版驱动和安装脚本，请勿用来安装 RemoteFlow。

项目基于 [codex-siri-remote](https://github.com/luobosibing2/codex-siri-remote) 和 [SiriRemoteForge](https://github.com/HOLODATA-COM/SiriRemoteForge)，保留[上游署名](NOTICE)，采用 [GPL-3.0-or-later](LICENSE)。
