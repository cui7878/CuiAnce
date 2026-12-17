# HexPinyin Lite Mod 构建分支

上游：kikozheng27-creator/HexPinyin tag v9.0.0-pinyin.20261204

修改（只动设置层，不动输入引擎）：
- 01 拼音实验开关默认开
- 02 听写默认 zh-Hans、键盘语言默认 [简体拼音, English]
- 03 Rime 用户词库在 App Group 不可用时回退扩展自己的 Library/Rime（适配全能签企业签名）
- 04 剪贴板历史：工具栏按钮 → 最近 30 条，点选上屏、左滑删除；存扩展自己的 Library/ClipboardHistory.json

构建：push 到本分支自动触发 GitHub Actions（macos-26），产物未签名 IPA 发布到 Release `hexpinyin-lite-mod-1`。
安装：全能签企业证书签名 → 安装 → 设置添加键盘 → 允许完全访问 → 剪贴板首次跨 App 读取可能弹「允许粘贴」。
