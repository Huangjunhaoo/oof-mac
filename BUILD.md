# 编译 OOF! 分享版

本目录对应 0.5.36（构建 145）。普通用户直接下载 [Mac 应用](https://github.com/Huangjunhaoo/oof-mac/releases/download/v0.5.36/OOF-0.5.36.zip) 即可。

## 准备

使用 Apple 芯片 Mac、macOS 15 或更新版本、Apple 命令行开发工具和 Python 3。构建验证使用 Swift 6.2.1。

先下载上面的 OOF-0.5.36.zip，保留原文件。它提供 15 段鼓声、音色库、说明书和 3 个示范工程所需的数据。脚本只读取并核对清单中的 20 份数据文件。Swift、C 和 C++ 源码在本机编译，混响脉冲和图标在本机生成。

## 构建和检查

在源码根目录运行

```bash
bash Source/build.sh "$HOME/Downloads/OOF-0.5.36.zip"
bash Source/test.sh "$HOME/Downloads/OOF-0.5.36.zip"
```

成品位于 `build/OOF!.app`。应用使用本机签名。再次构建前，先移走这个目录里的旧应用。编译不会替换已安装的应用。自行启动构建出的应用时，它和同一分享版使用相同的工程存储位置。

## 目录

- `Source/main.swift` 和 `Source/Face.swift` 管理窗口、键盘和主界面。
- `Source/Audio.swift` 和 `Source/Sprout.c` 负责采样、调度与双轨播放。
- `Source/QuickCook.swift`、`Source/PhraseLoop.swift` 与 `Source/Unison.swift` 对应三种采样玩法。
- `Source/Onward` 包含切片与定格模块。
- `Source/resources.sha256` 列出素材校验值。录音出处见 `Source/Readme.txt`。

软件的非商用许可见 [LICENSE](LICENSE)。
