# 设计说明（DESIGN）

## 一句话

`start.sh` / `start.ps1` 先把宿主环境里**所有可写位置重定向到 U 盘自己的 `state/`**，再在 `127.0.0.1` 拉起本地推理服务（默认 Ollama，可选 llama-server，都是 OpenAI 兼容 API），最后把 `aichat` 作为唯一对话界面接上去。退出时杀掉 server、清掉 `state/tmp`。

## 组件

| 组件 | 负责什么 | 为什么是它 |
|---|---|---|
| [aichat](https://github.com/sigoden/aichat) | 对话壳：REPL / CMD / 角色 / RAG | Rust 单文件预编译；`AICHAT_CONFIG_DIR` 可整体改道；session 是可选功能（默认不存）；无遥测、不自动更新 |
| [Ollama](https://github.com/ollama/ollama)（默认后端） | 本地推理，`ollama serve` 暴露 `/v1/chat/completions` | `OLLAMA_MODELS` / `OLLAMA_HOST` / `OLLAMA_NOHISTORY` 等一整套环境变量可完整改道；模型管理（`ollama pull`）现成；官方有 Linux/Windows/macOS 包 |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) `llama-server`（可选后端） | 本地推理，暴露 `/v1/chat/completions` | 一份归档搞定 CPU / Metal / Vulkan / CUDA 构建；只往 stdout 写日志；prompt 落盘要显式开 `--log-prompts-dir`，我们从不启用 |
| 模型（ollama tag / GGUF） | 权重 | Ollama 存 `models/ollama/`；GGUF 单文件放 `models/` |

## 数据流

```
  start.sh
    │  1. load config/portable.env（环境变量优先）
    │  2. 重定向 HOME / XDG_* / TMPDIR / HISTFILE / AICHAT_*
    │  3. 渲染 config/aichat.yaml → state/aichat/config.yaml
    │
    ├─(backend=ollama)─▶ ollama serve  (OLLAMA_HOST=127.0.0.1:8765)
    │                     OLLAMA_MODELS=models/ollama
    │                     OLLAMA_NO_CLOUD=1, OLLAMA_REMOTES=none, OLLAMA_NOHISTORY=1
    │                     OLLAMA_CONTEXT_LENGTH=$CTX, OLLAMA_KV_CACHE_DIR=state/ollama/kv
    │                     stderr → /dev/null（除非 PORTABLE_AI_DEBUG=1）
    │
    ├─(backend=llama)──▶ llama-server -m models/x.gguf --host 127.0.0.1 --port 8765
    │                     --alias local-model --ctx-size 8192 --no-webui
    │
    └─▶ aichat（OpenAI-compatible client → http://127.0.0.1:8765/v1）
             │
             └─ 退出 → trap: kill server，清空 state/tmp
```

`PORTABLE_AI_API_BASE` 非空时，不启本地 server，aichat 直接连你的私有端点。

## 重定向清单（逐项来由）

| 写盘点 | 默认行为 | 我们的处理 |
|---|---|---|
| aichat config / roles / macro / rag | `~/.config/aichat`（或 `%APPDATA%\aichat`） | `AICHAT_CONFIG_DIR=state/aichat`（源码 `config_dir()` 第一优先级就是它） |
| aichat session | `state/aichat/sessions/*.yaml`（要 `-s` 才会建） | 配置里 `save_session: false`；同时 `AICHAT_SAVE_SESSION=false`。双重保险，退出时也不会询问 |
| aichat message 文件 | 无 session 时追加 `messages.md` | 配置里 `save: false` |
| aichat 日志 | 非 serve 模式默认 `Off` | 显式 `AICHAT_LOG_LEVEL=off` |
| aichat `-e` 追加 shell history | 写 `~/.bash_history` 等 | `AICHAT_SAVE_SHELL_HISTORY=false` |
| 外层 shell history | `~/.bash_history` / `~/.zsh_history` | 启动器 `HISTFILE=/dev/null` |
| HOME | 用户家目录 | `HOME=state/home`（Windows: `USERPROFILE`/`APPDATA`/`LOCALAPPDATA`） |
| XDG 目录 | `~/.config` `~/.cache` `~/.local/share` … | `XDG_*` 全部指到 `state/xdg/*` |
| 临时文件 | `/tmp` / `%TEMP%` | `TMPDIR` / `TMP` / `TEMP` = `state/tmp`，退出清空 |
| Ollama 模型存储 | `~/.ollama/models` | `OLLAMA_MODELS=models/ollama` |
| Ollama 身份密钥 | `~/.ollama/id_ed25519` | `HOME` 已改道 → `state/home/.ollama/id_ed25519` |
| Ollama KV 缓存 | 系统缓存目录 | `OLLAMA_KV_CACHE_DIR=state/ollama/kv` |
| Ollama 日志 | stderr | 丢弃（`PORTABLE_AI_DEBUG=1` 才落 `state/server.log`，并带 `OLLAMA_DEBUG=1`） |
| Ollama 云端/推荐/远程 | 会连 `ollama.com` | `OLLAMA_NO_CLOUD=1` + `OLLAMA_REMOTES=none`（源码：cloud disabled 时跳过 model-recommendations 刷新） |
| Ollama 请求体落盘 | 需显式开 `OLLAMA_DEBUG_LOG_REQUESTS` | 从不开启 |
| Ollama readline 历史 | 历史文件 | `OLLAMA_NOHISTORY=1` |
| llama-server 日志 | stderr | 丢弃（`PORTABLE_AI_DEBUG=1` 才落 `state/server.log`） |

## 为什么 aichat 的「不落 session」是可信的

看它源码（v0.30.0）：

- `src/config/mod.rs`：`Config::config_dir()` → 先看 `AICHAT_CONFIG_DIR`，否则 `XDG_CONFIG_HOME/aichat`，否则 `dirs::config_dir()/aichat`。
- 只有启动时带了 `-s/--session` 才会创建 `Session`；不带就没有任何 session 概念。
- `Session::exit()`（`src/config/session.rs`）里：`save_session == Some(false)` 就直接 `return Ok(())`，不写文件。
- `save_message()`：有 session 时 `return Ok(())` 提前返回，不碰 message 文件；`self.save == false` 也直接返回。
- `log_config()`：release 构建、非 `--serve` 时 `LevelFilter::Off`，不会创建 `aichat.log`。
- REPL 用 `reedline::Reedline::create()`，其默认 history 是 `FileBackedHistory::default()` → 内存实现（`FileBackedHistory::new()`），不落文件。

`tests/smoke.sh` 就是拿真实二进制 + 真实模板跑一次，然后断言配置目录里没有多出任何文件。

## 为什么离线是「物理」的

- 两个本地后端都显式绑 `127.0.0.1`；aichat 的 `api_base` 是 `http://127.0.0.1:8765/v1`。
- Ollama 默认会连 ollama.com 拉「模型推荐」和云模型：`OLLAMA_NO_CLOUD=1` + `OLLAMA_REMOTES=none` 把它关掉（`server/model_recommendations.go`：cloud disabled 时跳过刷新）。strace 实测启动后 0 条非 loopback 连接。
- 没有更新检查、没有遥测、没有下载请求。
- `PORTABLE_AI_JAIL=1`（Linux）：整个进程树放进 `unshare -rn`（user + network namespace），只把 `lo` 起起来。除了 loopback，什么网都出不去。想验证「真的离线」就用这一档。
  - 需要内核允许非特权 user namespace（很多发行版默认允许；Ubuntu 24.04 默认的 AppArmor 限制会挡住，脚本会检测并降级为警告）。

## 取舍

- **为什么默认 Ollama？** 模型管理（`ollama pull`）现成、`qwen4:35b-a3b-q4_K_M` 这种带视觉 projector 的模型开箱即用、环境变量覆盖点完整（`OLLAMA_MODELS/HOST/NOHISTORY/NO_CLOUD/...`）。代价是包大（~1.7 GB，带 CUDA 库）。
- **为什么还留着 llama.cpp？** 它更轻（~30 MB，单归档）、纯 CPU 也能跑、裸 GGUF 不用走 ollama 的存储格式；有的机器上 Ollama 装不下（U 盘小）就用它。`PORTABLE_AI_BACKEND=llama` 切换。
- **为什么不用 lm studio / Jan / GPT4All？** 桌面 App，体积大、配置目录多、更新/遥测不可控。
- **为什么模型不放进 git？** 2.7 GB（GGUF）到 37 GB（qwen4）；`fetch-model.sh` 按需下，已 ignore。
- **为什么 macOS x64 没有 llama.cpp？** 上游不再发这个平台的预编译包；Ollama 的 macOS 包（`ollama-darwin.tgz`）是通用包，macOS 用 ollama 后端即可。
