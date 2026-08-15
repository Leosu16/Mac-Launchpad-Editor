# Mac Launchpad Editor

[English](README.md)

是否因为苹果在 macOS 26 中取消了 Launchpad，你一直在寻找不同的第三方替代品？是否受够了每次好不容易调整完布局，换到下一个产品又得重新调整一遍的痛苦？

**Mac Launchpad Editor** 可以可视化管理 macOS 仍然保留的旧版 Launchpad 布局，让兼容的第三方启动台复用相同的页面、文件夹和应用顺序。

> 本应用只编辑遗留布局数据，不会恢复苹果原版 Launchpad 界面。

## 主要功能

- 在经典的 7 × 5 Launchpad 网格中调整页面、文件夹和应用顺序。
- 使用滚轮切换页面、拖动整页排序，并可跨页或拖入文件夹整理应用。
- 查看已安装应用的图标、名称、Bundle ID，并可在 Finder 中定位。
- 识别失效应用，并阻止写入超出容量或不符合规则的布局。
- 支持创建、改名、定位和恢复布局备份。
- 支持英文和简体中文，并记住最新语言选择。
- 同时支持 Apple Silicon 和 Intel Mac。

需要 **macOS 26 或更高版本**。

## 下载与安装

1. 打开 GitHub 项目的 **Releases** 页面。
2. 下载 `Mac-Launchpad-Editor-macOS-universal.dmg`。
3. 打开 DMG，将 **Mac Launchpad Editor** 拖到 **Applications**。
4. 前往“应用程序”并打开 Mac Launchpad Editor。
5. 如果 macOS 首次阻止运行，请右键应用并选择“打开”，再确认一次。

Releases 页面同时提供 ZIP 版本。

## 基本使用

1. 调整页面、应用和文件夹布局。
2. 检查失效应用或超出容量的页面。
3. 点击“应用到原生数据库”。
4. 在第三方启动台中刷新布局。

写入或恢复前默认会创建备份，所有布局数据都保留在本机。

## 从源代码构建

在已安装 Apple Command Line Tools 的 macOS 上运行：

```sh
./scripts/build-macos-app.sh
```

## 开源许可证

[BSD 3-Clause](LICENSE) —— 允许修改和商用，但再分发时必须保留 **LeoSu** 的版权声明及许可证文本。
