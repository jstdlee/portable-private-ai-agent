# Portable Private AI Agent

一个能塞进 U 盘、即插即用、完全离线、几乎不留痕的私有 AI 对话环境。

- **离线** — 模型和推理引擎（默认 [Ollama](https://ollama.com)，可选 llama.cpp）都在 U 盘上，运行时只走 `127.0.0.1`。
- **便携** — 零安装；配置、缓存、临时文件全部重定向回 U 盘自己的 `state/`，拔下来就走。
- **私密** — 不写 session、不写对话日志、不落 message 文件、没有遥测。
- **跨平台** — Linux / macOS / Windows，各有启动器和一键下载脚本。

> 对话壳 [aichat](https://github.com/sigoden/aichat)（Rust 单文件 CLI）+ 本地推理后端：默认 **Ollama**（`PORTABLE_AI_BACKEND=ollama`），可选 **llama.cpp** 的 `llama-server`（`=llama`）。两者都暴露 OpenAI 兼容 API。

---

## Quick start

### Linux / macOS

```sh
# 1) 把仓库放进 U 盘（或任意目录）
git clone https://github.com/jstdlee/portable-private-ai-agent
cd portable-private-ai-agent

# 2) 下载当前平台的 aichat + ollama（约 1.7 GB，一次性）
./scripts/setup.sh

# 3) 下模型：Qwen4 35B-A3B（MoE，3B 激活）Q4_K_M，37 GB
./scripts/fetch-model.sh qwen4:35b-a3b-q4_K_M

# 4) 开聊
./scripts/start.sh
```

> 先用小模型验证一下管道？`./scripts/fetch-model.sh qwen3:0.6b`（0.5 GB），
> 然后 `PORTABLE_AI_OLLAMA_MODEL=qwen3:0.6b ./scripts/start.sh`。
>
> 想用 llama.cpp 后端：`./scripts/setup.sh --backend llama`，再 `./scripts/fetch-model.sh qwen3.5-4b`（GGUF，2.7 GB），并在 `config/portable.env` 里设 `PORTABLE_AI_BACKEND=llama`。

### Windows

```powershell
.\scripts\setup.ps1
.\scripts\fetch-model.ps1 qwen4:35b-a3b-q4_K_M
.\scripts\start.bat
```

`start.sh` / `start.bat` 会把后面的参数原样传给 aichat，所以 CMD 模式也能用：

```sh
./scripts/start.sh "用三句话解释 QUIC"        # 非交互，打印回答后退出
./scripts/start.sh -f notes.md "总结一下"      # 把文件喂给模型
```

---

## 目录结构

```
portable-private-ai-agent/          # ← 整个 U 盘就这一份目录
├── scripts/        start.*  setup.*  fetch-model.*  reflect.sh  doctor.sh
├── config/         aichat.yaml  portable.env  models.txt  ollama-models.txt
├── skills/         4 个内置 role：reflection / grill-me / the-fool / behavior-review
├── reflections/    reflection 记录（./scripts/reflect.sh 生成，git 忽略）
├── bin/<platform>/ aichat  ollama -> ollama-dist/…  (llama-server)  （下载得到，git 忽略）
├── models/         *.gguf  ollama/               （下载得到，git 忽略）
├── state/          运行时状态，全部落在这里      （git 忽略）
│   ├── aichat/       每次启动渲染的 config.yaml（唯一的常驻文件）
│   ├── tmp/          退出时清空
│   └── home/ xdg/    被重定向的 HOME / XDG 目录
├── tests/          smoke.sh  mock_openai.py
├── docs/           DESIGN.md  THREAT-MODEL.md  AMNESIC.md
└── versions.env    钉住的上游版本
```

平台名：`linux-x64`、`linux-arm64`、`macos-arm64`、`macos-x64`、`windows-x64`、`windows-arm64`。
`./scripts/setup.sh --all-platforms` 可一次把 5 个平台的二进制都拉进 U 盘（macOS x64 没有 llama.cpp 官方包，会跳过）。

---

## 它是怎么做到「不留痕」的

启动器在跑 aichat / llama-server 之前，把宿主环境里一切可能写盘的位置都搬到了 U 盘内：

| 原本会写盘的 | 默认位置 | 被重定向到 |
|---|---|---|
| aichat 配置/角色/会话目录 | `~/.config/aichat` | `AICHAT_CONFIG_DIR=state/aichat` |
| aichat session 文件 | `state/aichat/sessions/*.yaml` | **永不写**：`save_session: false` + `AICHAT_SAVE_SESSION=false` |
| aichat message 文件 | `messages.md` | **永不写**：`save: false` |
| aichat 日志 | `aichat.log` | **永不写**：`AICHAT_LOG_LEVEL=off` |
| aichat `-e` 追加的 shell history | `~/.bash_history` 等 | **永不写**：`AICHAT_SAVE_SHELL_HISTORY=false` |
| bash/zsh 历史 | `~/.bash_history`、`~/.zsh_history` | `HISTFILE=/dev/null` |
| HOME / XDG 各目录 | `~/`、`~/.config`、`~/.cache` … | `state/home`、`state/xdg/*` |
| `TMPDIR` / `TEMP` / `TMP` | `/tmp`、`%TEMP%` | `state/tmp`（退出时清空） |
| Ollama 模型存储 | `~/.ollama/models` | `OLLAMA_MODELS=models/ollama` |
| Ollama 身份密钥 | `~/.ollama/id_ed25519` | `HOME=state/home` → `state/home/.ollama/` |
| Ollama KV 缓存 | 系统缓存目录 | `OLLAMA_KV_CACHE_DIR=state/ollama/kv` |
| Ollama 日志 | stderr | `/dev/null`（`PORTABLE_AI_DEBUG=1` 才写 `state/server.log`） |
| Ollama 云端/推荐/远程 | `ollama.com` | `OLLAMA_NO_CLOUD=1`、`OLLAMA_REMOTES=none` 关闭 |
| Ollama readline 历史 | 历史文件 | **永不写**：`OLLAMA_NOHISTORY=1` |
| llama-server 日志 | stderr | `/dev/null`（`PORTABLE_AI_DEBUG=1` 才写 `state/server.log`） |

另外：

- aichat 没有遥测，也不自动检查更新（`--sync-models` 是手动命令）。
- llama-server 只绑 `127.0.0.1`，并且默认 `--no-webui`；prompt 落盘开关（`--log-prompts-dir`）我们从不启用。
- Ollama 只绑 `127.0.0.1`，`OLLAMA_DEBUG_LOG_REQUESTS`（把请求体写文件）从不开启。默认它会连 ollama.com 做模型推荐/云模型——我们用 `OLLAMA_NO_CLOUD=1` + `OLLAMA_REMOTES=none` 关掉，strace 实测启动后无外连。
- 想用操作系统级别的证明？`PORTABLE_AI_JAIL=1 ./scripts/start.sh` 会在 Linux 的 user+net namespace 里跑，只有 loopback 可用——物理断网。

---

## 两个本地后端 + 一种远端模式

| `PORTABLE_AI_BACKEND` | 本地引擎 | 模型 |
|---|---|---|
| `ollama`（默认） | `ollama serve` @ `127.0.0.1:8765` | ollama tag → `models/ollama/` |
| `llama` | `llama-server` @ `127.0.0.1:8765` | `models/*.gguf` |

1. **本地离线（默认）**：启动本地 server，aichat 通过 OpenAI 兼容接口连它。全程无网络。
2. **私有端点**：在 `config/portable.env` 里设 `PORTABLE_AI_API_BASE=https://…/v1`（和 `PORTABLE_AI_API_KEY`）→ 不启本地模型，aichat 直连你的私有端点。

> `PORTABLE_AI_API_BASE` 设了就以它为准（不启本地模型）。

## 开关：`config/portable.env`

| 变量 | 默认 | 作用 |
|---|---|---|
| `PORTABLE_AI_BACKEND` | `ollama` | `ollama` 或 `llama` |
| `PORTABLE_AI_OLLAMA_MODEL` | `qwen4:35b-a3b-q4_K_M` | ollama 后端用的 tag |
| `PORTABLE_AI_PORT` | `8765` | 本地 server 端口 |
| `PORTABLE_AI_CTX` | `8192` | 上下文长度（ollama：`OLLAMA_CONTEXT_LENGTH`） |
| `PORTABLE_AI_MODEL_NAME` | `local-model` | 模型别名（llama 后端 `--alias`） |
| `PORTABLE_AI_LLAMA_ARGS` | 空 | 追加给 llama-server 的参数，如 `--n-gpu-layers 99` |
| `PORTABLE_AI_API_BASE` | 空 | 非空则改用私有端点 |
| `PORTABLE_AI_API_KEY` | `local` | 私有端点的 key |
| `PORTABLE_AI_DEBUG` | `0` | `1` 时保留 `state/server.log`（ollama 同时开 `OLLAMA_DEBUG=1`） |
| `PORTABLE_AI_EPHEMERAL` | `0` | `1` 时退出后清掉 `state/aichat`、`state/home`、`state/xdg` |
| `PORTABLE_AI_JAIL` | `0` | Linux：`1` 时用 `unshare -rn` 网络隔离（只留 loopback） |

`PORTABLE_AI_MODEL=/path/to/x.gguf` 可以手动指定 llama 后端的模型文件（`models/` 里有多个时默认取第一个）。
任何变量都可以用环境变量当场覆盖，例如 `PORTABLE_AI_OLLAMA_MODEL=qwen3:0.6b ./scripts/start.sh`。

---

## 内置 skills（aichat roles）

`skills/` 里是 4 个内置 role（= aichat 的 system prompt）。启动器通过 `AICHAT_ROLES_DIR` 直接指过去，不改 `state/`。

| role | 干什么 | 用法 |
|---|---|---|
| `reflection` | 第三人称模式审视：行为 / 脆弱性 / 人格社交 / 家庭亲子 / 财务 / 风险与外部趋势；每个维度都看「个体模型 + 家庭模型」，问卷补信息，产出可对比的 Reflection Record | `./scripts/reflect.sh` |
| `grill-me` | 设计树 + frontier 回合，拷问你的计划直到共识 | `./scripts/start.sh -r grill-me` |
| `the-fool` | 唱反调：挖假设 / 站对面 / pre-mortem / 红队 / 审证据 | `./scripts/start.sh -r the-fool` |
| `behavior-review` | 复盘这场对话里用户的每次纠正 → 五类归类 → 可复用规则 | `./scripts/start.sh -r behavior-review` |

- REPL 里切换：`.role grill-me`（`.role` 单独敲 = 取消）；`./scripts/start.sh --list-roles` 列出全部。
- 平时对话不带 `-r` 照旧。

### reflection 的记录 & 对比

`./scripts/reflect.sh` = `start.sh -r reflection -s reflect-YYYY-MM-DD`，退出后把会话（aichat 的 session yaml）拷进 `reflections/`：

- 每次一份：`reflections/reflect-YYYY-MM-DD.yaml` —— **有迹可查**（git 忽略，只留在 U 盘）
- 启动时会提示上一份记录的路径；在 aichat 里 `.file reflections/reflect-<上一次>.yaml` 贴进去，模型逐条核对上次的行动并给出 Δ 分数
- 结尾输出固定标题的 `Reflection Record` 代码块，方便两次 diff
- `./scripts/reflect.sh --date 2026-12-20` 可以补记某一天

> 来源标注：`grill-me` 改编自 [mattpocock/skills](https://skills.sh/mattpocock/skills/grilling)（MIT）、`the-fool` 改编自 [jeffallan/claude-skills](https://skills.sh/jeffallan/claude-skills/the-fool)（MIT）、`behavior-review` 改编自 [jwilger/agent-skills](https://skills.sh/jwilger/agent-skills/session-reflection)（CC0）；`reflection` 为本仓库原创。

---

## 模型预设

`./scripts/fetch-model.sh --list` 看全部预设。

**Ollama tags（默认后端，`config/ollama-models.txt`）**

| tag | 大小 | 备注 |
|---|---|---|
| `qwen4:35b-a3b-q4_K_M` | 37 GB | 默认 —— Qwen4 35B MoE（3B 激活），Q4_K_M，需 ~40 GB 空间 + 32 GB 内存 |
| `qwen4:35b-a3b` | 37 GB | 同上（frontier 默认 tag） |
| `qwen3:0.6b` | 0.5 GB | 小模型，用来验证 ollama 管道 |

**GGUF 预设（`backend=llama`，`config/models.txt`）**

| 预设 | 大小 | 备注 |
|---|---|---|
| `tiny` | 19 MB | 冒烟测试用，输出是乱码，别当真 |
| `qwen3.5-4b` | 2.7 GB | 8 GB 内存可跑 |
| `qwen3.5-9b` | 5.7 GB | 建议 16 GB 内存 |
| `qwen3.8-27b` | 16.6 GB | 需要 24 GB 内存 |

也可以直接喂任意 GGUF URL：`./scripts/fetch-model.sh https://…/model.gguf`。

U 盘读速很重要：**USB 3.0 起步**。

---

## 验证

```sh
./scripts/doctor.sh          # 检查二进制 / 模型 / 配置是否齐全
./tests/smoke.sh             # mock OpenAI 服务，验证配置模板 + 不落任何文件
PORTABLE_AI_OLLAMA_MODEL=qwen3:0.6b SMOKE_FULL=1 ./tests/smoke.sh   # 整条链路（ollama → aichat）跑一遍
```

想亲眼确认「不写宿主盘、不连外网」：

```sh
strace -f -e trace=openat,connect -o /tmp/trace.log ./scripts/start.sh "hi"
grep -E 'O_WRONLY|O_RDWR|O_CREAT' /tmp/trace.log | grep -v "$PWD" \
  | grep -vE '/dev/(null|tty|urandom|random|ptmx|dri|udmabuf)|/proc/|/sys/'
grep 'connect(' /tmp/trace.log | grep 'AF_INET' | grep -v '127\.0\.0\.1'
```

后一条命令应该**没有输出**（没有非 loopback 连接）。

## 安全边界（一句话版）

应用层零留存是我们能保证的：aichat 的配置、会话、日志、历史都不会离开 U 盘。
**宿主操作系统自己的痕迹清不掉**：Windows 的 USB 设备历史/注册表、prefetch、事件日志，Linux 的 udev/journal，以及 swap/pagefile 可能把内存里的 prompt 落盘。
要真正「关机即无痕」，请用 live OS 方案 → [docs/AMNESIC.md](docs/AMNESIC.md)（Tails / Ventoy，带 LUKS 加密持久区）。
细节与逐项缓解措施 → [docs/THREAT-MODEL.md](docs/THREAT-MODEL.md)。

U 盘本身记得加密（LUKS / VeraCrypt）：`state/aichat/config.yaml` 在私有端点模式下会含 API key。

---

## 更新上游

改 `versions.env` 里的 `AICHAT_VERSION` / `OLLAMA_VERSION` / `LLAMA_CPP_TAG`，然后：

```sh
./scripts/setup.sh --force
```

## 文档

- [docs/DESIGN.md](docs/DESIGN.md) — 组件、数据流、每个重定向的来由
- [docs/THREAT-MODEL.md](docs/THREAT-MODEL.md) — 保证什么、不保证什么、怎么自查
- [docs/AMNESIC.md](docs/AMNESIC.md) — Tails / live OS 的「关机即无痕」玩法

## 致谢 / License

基于 [aichat](https://github.com/sigoden/aichat)（MIT/Apache-2.0）、[Ollama](https://github.com/ollama/ollama)（MIT）和 [llama.cpp](https://github.com/ggml-org/llama.cpp)（MIT）。
本仓库代码为 MIT License。
