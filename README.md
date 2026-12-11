<div align="center">

# Luma

**让每一份算力，清晰可见。**

面向 macOS 的原生 AI 用量监控工具。

`SwiftUI` · `macOS 15+` · `Apple Silicon & Intel` · `本地优先`

</div>

Luma 将不同 AI 工具的用量、额度和费用集中到一个界面，让你随时掌握模型消耗、输出性能和项目使用情况。

> 当前版本为 **v0.1.1 公开测试版**。已支持 35 个统计来源的基础展示，但尚未集成独立采集器，需要本机已有兼容的统计数据。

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
| 极简 | `75%` |
| 紧凑（默认） | 工具系统图标 + `75%` |
| 标准 | 工具系统图标 + `周 75%` |
| 完整 | `Codex 每周 75%` |

额度较低或可能过期时显示警示标记。关闭额度显示后仅保留 Luma 图标。开启菜单栏额度显示时，应用约每分钟重新读取本地统计，不主动查询账号接口。

## 支持的统计来源

| 类别 | 来源 |
| --- | --- |
| 编程工具 | Claude Code、Codex、Codex Reserve、Gemini CLI、Antigravity、Cursor、GitHub Copilot、Devin、MiniMax Code、Zed |
| AI 助手 | Grok、Grok Bot、WorkBuddy、WorkBuddy Intl.、豆包 Work、Qwen Work |
| Qoder 系列 | Qoder Work、Qoder IDE、Qoder CLI、Qoder CLI CN |
| 其他编程工具 | Hermes、ZCode、MiMoCode、OpenClaw、Pi、Prime Agent、CodeBuddy、DeepSeek Harness、OpenCode、Qwen Code、Kimi Code、Muse Code、Command Code |
| 额度服务 | Sub2API、Z.ai |

并非所有来源都提供 Token、费用、性能、项目或额度历史。Copilot 等部分来源仅有有限的用量数据，额度型来源不会将订阅余额或积分误计为 Token。项目路径汇总目前主要支持 Claude Code 和 Codex，其余适配仍在完善。

## 安装

**系统要求：** macOS 15 Sequoia 或更新版本，支持 Apple Silicon 和 Intel。

1. 从 GitHub 的 Releases 页面获取 `Luma-0.1.1-macos-universal.dmg`。
2. 打开 DMG，将 `Luma.app` 拖入 `Applications` 文件夹。
3. 从应用程序目录打开 Luma。统计目录默认为 `~/.luma`；已有兼容统计数据时，可在 **设置 → 数据状态 → 统计目录 → 选择…** 中指定现有目录。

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
├── Luma-0.1.1-macos-universal.dmg
└── Luma-0.1.1-macos-universal.dmg.sha256
```

打包脚本会检查双架构、运行离线自检、验证 35 个菜单栏系统图标及安装映像完整性。测试数据仅用于自检，不进入正式应用界面。

## 数据与隐私

- 统计处理在本机完成，不向 GitHub 上传个人用量。
- 不读取原始聊天记录、登录凭证或 API 密钥。
- 不主动调用第三方额度接口。
- API 费用为估算值，不代表实际订阅账单；美元、其他币种和原生积分保持独立。

## 开源协议

Luma 源码采用 [MIT License](LICENSE)。第三方来源、商标及其权利说明见 [ThirdParty.txt](Resources/ThirdParty.txt)。公开版本使用 macOS 内置系统图标，不随包分发第三方品牌图片。

## 开发进度

- [x] 原生 macOS 界面与菜单栏
- [x] 35 个统计来源的基础适配与独立离线测试
- [x] 四种菜单栏显示样式及系统图标
- [x] Apple Silicon / Intel 通用安装包
- [ ] 完善独立数据采集能力
- [ ] 扩展项目统计、专属指标和额度历史覆盖
- [ ] 正式 Developer ID 签名与 Apple 公证

---

<div align="center">

Luma · 本地优先，数据可见。

</div>
