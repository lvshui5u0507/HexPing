# HexPing

> 仿《英雄联盟》信号轮盘的 macOS 桌面悬浮球 —— 甩出一个 `? / ! / ↗ / ⚑`，让 AI 结合当前屏幕与会话上下文，为你即时生成精准指令并填入任意 Agent 对话框。

## 为什么做 HexPing？

和 AI Agent（Antigravity、Codex、Cursor、Claude、终端等）协作时，我们经常冒出很抽象但高频的瞬间情绪：
- **「这改的啥？为什么这么写？」** → 往左甩一个 **`?`**
- **「等等，方向偏了 / 改太复杂了，先停！」** → 往上顶一个 **`!`**
- **「思路对了，顺着继续做完并验证」** → 往右拉一个 **`↗`**
- **「这块报错/代码我没看懂，帮我讲明白」** → 往下划一个 **`⚑`**

HexPing 把 LOL 刻进肌肉记忆的四向信号轮盘搬到 macOS 桌面：**不抢输入框焦点**，结合当前上下文，把一个抽象信号瞬间“翻译”成紧扣具体文件名、报错与上下文的自然语言指令，直接填入 Agent 输入框。

---

## 核心特性

- **原汁原味 LOL 四向信号轮盘**
  - 原版游戏贴图图标 + 原版 44.1kHz 游戏音效（`MIA` / `Danger` / `OnMyWay` / `ComeHere` / `Click`）
  - 中心→光标实时能量引导线 + 参差下落多图标动效与多音轨重叠原声 + 触控板震动反馈
- **同会话情绪递增阶梯（Lv.1 → Lv.3 MAX）**
  - 300s 冷却期内，在同一窗口/会话连续触发同方向信号自动逐级升级（`×2` / `×3 MAX`），轮盘扇区多图标集群预告、释放参差下落连发与多音轨重叠原声同步拉满，AI 语气紧迫度按图标动态升级；切会话独立计时、互不串台
- **AI 上下文解读 + 固定命令双模式**
  - 4 个槽位默认留空，可一键填入 **LOL 原版四向预设**，也可自由切换「AI 解读」或「固定命令（支持 `{{clipboard}}`）」
  - **全量低噪会话骨架 + 用户真实语气模仿**：完整保留全部历史用户原话与每轮助手最终结论、提取用户真实表达样本模仿口吻，上下文不足时按图标基础含义自然兜底不胡编
  - 多层上下文自动采集（**无需手动选中文字**）：前台窗口截图（`ScreenCaptureKit`）、Antigravity / Codex 本地会话历史（Codex 按 `session_index.jsonl` 精准切会话，查看旧对话不串台）、窗口可见文本（AX）、可选选中文本
- **双协议模型接入**
  - **OpenAI 兼容接口**：GPT-6 Luna / Sol、GPT-4o-mini、DeepSeek、OpenRouter、自建网关、本地 Ollama
  - **Google Gemini 原生接口**：`gemini-2.5-flash` 等
- **极简无打扰的原生体验**
  - 原生 SwiftUI + `.nonactivatingPanel` 悬浮窗，全程不抢焦点
  - 静默半透明悬浮球 + `⌘/⌥` 拖动 + 边缘自动磁吸 + 灵动胶囊提示
  - 自由录制自定义全局热键，并内置 **3 种零冲突纯 `⌘` 单键呼出**（`按住右 ⌘`、`长按 ⌘`、`双击 ⌘`）
- **执行统计 & 上下文解剖器**
  - 记录每次执行的耗时、成功率、上下文命中率、喂给 AI 的原图截图与提取原文，支持 👍 / 👎 标注以持续调优 Prompt

---

## 快速开始（macOS 14+）

### 1. 构建并打包 `.app`
需要安装 macOS Command Line Tools（Swift 6.0+）：

```bash
./scripts/build_app.sh
open ./dist/HexPing.app
```

> 可选：拷贝到 `/Applications` 以便通过 Spotlight 启动或加入开机登录项：
> ```bash
> cp -R ./dist/HexPing.app /Applications/
> ```

### 2. 新人首次配置（2 分钟）
1. **开启系统权限**（右键悬浮球或点击顶部菜单栏问号 → `槽位与设置...`）：
   - **辅助功能（必选）**：点击底栏「授权辅助功能」，用于自动粘贴指令与提取窗口文本；
   - **屏幕录制（推荐）**：开启「前台窗口截图」时授权并重启一次（若仅使用纯文本模型如 DeepSeek，可关闭截图开关跳过此权限）。
2. **配置 AI 模型（`模型` 页）**：
   - 选择 OpenAI 兼容或 Gemini 原生，填入 `Base URL`、`Model`、`API Key`（本地 Ollama 可留空），点击「测试连接」确认成功。
3. **配置 4 个槽位（`槽位` 页）**：
   - 点击左下角 **「LOL 预设」** 一键加载原版四向信号，或按需自定义每个方向的意图与图标。
4. **自定义热键（底栏，可选）**：
   - 默认 `⌃G`，点击热键胶囊即可自由录制组合键，或选择 `按住右 ⌘` / `长按 ⌘` / `双击 ⌘`。

---

## 隐私与本地数据说明

- HexPing 为纯本地桌面工具，**不包含任何遥测、统计上报或中转服务器**。
- 所有配置（含你填写的 API Key）与执行日志仅保存在你本机的：
  `~/Library/Application Support/AgentPingWheel/`
- 上下文仅在你主动触发 AI 槽位时采集，并直接发送至你自己配置的模型接口（支持本地 Ollama 完全离线运行）。

> **开发者提示（避免每次重编译掉权限）**：在「钥匙串访问 → 证书助理 → 创建证书」中创建一张名为 `HexPing Dev` 的自签名「代码签名」证书并设为「始终信任」，之后运行 `./scripts/build_app.sh` 会自动使用该证书签名，重打包不再丢失辅助功能与录屏权限。

---

## 开源协议与素材声明

- 本项目全部原创源代码采用 **MIT License** 开源，详见 [LICENSE](./LICENSE)。
- 音频与图标素材参考自开源项目 [darrenprx/lolPing](https://github.com/darrenprx/lolPing)。
- **Riot Games Legal Jibber Jabber 声明**：
  > HexPing was created under Riot Games' "Legal Jibber Jabber" policy using assets owned by Riot Games. Riot Games does not endorse or sponsor this project.
  > 本项目使用的《英雄联盟》信号图标与音效版权归 Riot Games, Inc. 所有，仅作非商业个人学习与开源交流用途，严禁用于任何商业场景。
