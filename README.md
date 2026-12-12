<div align="center">

# Luma

**让每一份算力，清晰可见。**

面向 macOS 的原生 AI 用量监控工具。

`SwiftUI` · `macOS 15+` · `Apple Silicon & Intel` · `本地优先`

</div>

Luma 将不同 AI 工具的用量、额度和费用集中到一个界面，让你随时掌握模型消耗、输出性能和项目使用情况。

> Luma 接入 35 个统计来源。本机日志与已登录千问办公的本机额度可自动读取，其他账号用量可在设置中连接。

## 功能特色

| 功能 | 说明 |
| --- | --- |
| 概览 | 汇总 Token、美元估算成本、模型数量及剩余额度 |
| 模型 | 查看模型用量、输入输出、输出速度、首字延迟和缓存命中率 |
| 额度 | 按工具显示实际支持的额度窗口、重置时间及过期状态 |
| 历史与趋势 | 额度采样历史、每日 Token 和费用图表、活跃日历 |
| 项目 | 搜索、排序和展开项目使用明细，区分路径汇总与活动记录 |
| 工具管理 | 按本地记录自动显示工具，也可手动隐藏或调整顺序 |
| 菜单栏 | 快速查看指定工具的剩余额度，无需打开主窗口 |

缺失指标显示为 `—`，不会生成虚构的用量。不同工具的统计字段及覆盖范围存在差异。

## 菜单栏

在 **设置 → 菜单栏** 中选择额度来源、额度窗口和显示样式。设置自动保存。

| 样式 | 示例 |
| --- | --- |
| 极简 | Luma 图标 + `75%` |
| 紧凑（默认） | 工具图标 + `75%` |
| 标准 | 工具图标 + `周 75%` |
| 完整 | Luma 图标 + `Codex 每周 75%` |

导入的历史额度和过期读数只在面板中查看，不显示为顶部的当前额度。额度较低时标记提醒；没有新鲜读数或关闭额度显示时，仅保留 Luma 图标。

菜单栏和主窗口优先使用 `~/.luma/tool-icons/` 内按工具 ID 命名的 PNG（如 `codex.png`），其次使用本机应用图标，缺少图标时使用系统符号。自定义图标重启后生效。

## 支持的统计来源

| 类别 | 来源 |
| --- | --- |
| 编程工具 | Claude Code、Codex、Codex Reserve、Gemini CLI、Antigravity、Cursor、GitHub Copilot、Devin、MiniMax Code、Zed |
| AI 助手 | Grok、Grok Bot、WorkBuddy、WorkBuddy Intl.、豆包 Work、Qwen Work |
| Qoder 系列 | Qoder Work、Qoder IDE、Qoder CLI、Qoder CLI CN |
| 其他编程工具 | Hermes、ZCode、MiMoCode、OpenClaw、Pi、Prime Agent、CodeBuddy、DeepSeek Harness、OpenCode、Qwen Code、Kimi Code、Muse Code、Command Code |
| 额度服务 | Sub2API、Z.ai |

新装 Luma 会尝试读取本机记录。账号来源可在「设置 → 数据状态 → 账号与额度」连接。

| 本机来源 | 额外可采集的指标 |
| --- | --- |
| Claude Code | Token、模型、每日趋势 |
| Codex | Token、模型、每日趋势，近期日志内的剩余额度与重置时间 |
| Pi、Prime Agent、Command Code | Token、模型、每日趋势，日志明确记录的美元估算 |
| WorkBuddy、WorkBuddy Intl.、CodeBuddy | Token、模型、每日趋势，日志明确记录的积分 |
| Qwen Code | 逐请求日志中的 Token、模型、每日趋势 |
| Gemini CLI、Antigravity、Grok、Codex Reserve | 从各自的日志与数据库采集用量。Grok 和 Codex Reserve 可读取日志记录的额度 |
| Qoder Work、Qoder IDE、Qoder CLI、Qoder CLI CN | 分开采集各版本可用的用量、活动或积分 |
| Hermes、ZCode、Devin、MiniMax Code、MiMoCode、OpenClaw、DeepSeek Harness、OpenCode、Kimi Code、Muse Code | 本地日志或数据库中的用量和模型统计，以来源提供的字段为准 |
| GitHub Copilot | 可确认的输出 Token 和请求活动 |
| Grok Bot、豆包 Work | 本机缓存中的会话活动 |
| Cursor | 团队管理员创建 Admin API Key，再填团队成员邮箱。个人账号可打开官方用量页 |
| Zed、Sub2API、Z.ai | 使用各服务提供的访问凭据。设置内可查看字段说明和官方入口 |
| Qwen Work | 自动从已运行且已登录的千问办公客户端读取本机额度 |

并非所有来源都提供 Token、费用、性能、项目或额度历史。Copilot 等部分来源仅有有限的用量数据，额度型来源不会将订阅余额或积分误计为 Token。项目路径汇总目前主要支持 Claude Code 和 Codex，其余适配仍在完善。

## 安装

**系统要求：** macOS 15 Sequoia 或更新版本，支持 Apple Silicon 和 Intel。

1. 从 GitHub 的 Releases 页面获取当前版本的 macOS 通用 DMG。
2. 打开 DMG，将 `Luma.app` 拖入 `Applications` 文件夹。
3. 从应用程序目录打开 Luma，在 **设置 → 数据状态** 中设置统计来源。

## 本地采集和历史导入

- 全新安装默认开启本机统计采集，无需旧目录。Luma 运行时约每分钟读取已支持的工具日志，统一保存到 `~/.luma`。关闭采集不会删除数据。
- 有历史才需要点「导入历史…」。选中兼容统计目录后，Luma 只复制允许的文件到 `~/.luma/imported-history`，不修改也不再读取原目录。为避免重复计数，已导入的区间不会再叠加原生用量；旧统计停更过早时，交接区间可能有缺口。
- 本机数据来自各工具默认位置的日志或数据库。Qwen Code 需要逐请求用量日志。记录缺失时，对应指标显示为 `—`。
- 远程账号查询由你在设置中启用，凭据保存在 macOS 钥匙串。MiniMax Code 可选择连接订阅专用额度。
- 项目路径汇总和长期额度历史使用导入记录。各工具的额度或费用取决于可用字段。

当前安装包使用临时签名，尚未经过 Apple Developer ID 签名及公证。如果系统阻止运行，请联系维护者获取正式签名版本，不要关闭系统安全保护。

## 软件更新

设置中的「软件更新」默认在启动时检查 GitHub 的最新正式 Release，也可关闭自动检查或从菜单栏手动检查。发现新版后显示更新日志，选择「下载并校验」即可指定安装包保存位置。Luma 按 GitHub 发布资产提供的 SHA-256 校验文件完整性，校验失败不保存，不覆盖已有文件；下载后由用户手动安装，不会自动替换或执行应用。该校验不是独立的发布者数字签名，也不代替 Apple Developer ID 签名及公证。

更新检查仅访问公开发布信息，无需登录 GitHub，不发送本地统计数据。

## 从源码构建

需要 macOS 15+、Xcode 工具链和 Swift 6。

在仓库根目录运行：

```bash
swift build -c release
swift run Luma --self-check
```

制作同时支持 Apple Silicon 和 Intel 的安装包：

```bash
bash scripts/package-mac.sh
```

构建产物位于 `dist/`：

```text
dist/
├── Luma.app
├── Luma-0.1.7-macos-universal.dmg
└── Luma-0.1.7-macos-universal.dmg.sha256
```

打包脚本会检查双架构、运行离线自检、验证 35 个菜单栏系统图标及安装映像完整性。安装包内置经校验的 Python 运行时，使用时无需安装 Python。测试数据仅用于自检。

## 数据与隐私

- 统计处理在本机完成，不向 GitHub 上传个人用量。
- 本机采集仅读取用量相关日志和数据库。账号查询需要在设置中开启，查询结果只保存必要的统计字段。
- API 费用为估算值，不代表实际订阅账单；美元、其他币种和原生积分保持独立。

## 开源协议

Luma 源码采用 [MIT License](LICENSE)。第三方来源、商标及其权利说明见 [ThirdParty.txt](Resources/ThirdParty.txt)。公开版本不随包分发第三方品牌图片。

## 开发进度

- [x] 原生 macOS 界面与菜单栏
- [x] 35 个统计来源的基础适配与独立离线测试
- [x] 30 个本机采集来源与 5 个可连接账号来源
- [x] 四种菜单栏显示样式及系统图标
- [x] Apple Silicon / Intel 通用安装包
- [ ] 完善独立数据采集能力
- [ ] 扩展项目统计、专属指标和额度历史覆盖
- [ ] 正式 Developer ID 签名与 Apple 公证

---

<div align="center">

Luma · 本地优先，数据可见。

</div>
