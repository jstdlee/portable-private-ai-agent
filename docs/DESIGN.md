# 设计说明（DESIGN）

## 一句话

`start.sh` / `start.ps1` 先把宿主环境里**所有可写位置重定向到 U 盘自己的 `state/`**，再在 `127.0.0.1` 拉起 `llama-server`（OpenAI 兼容），最后把 `aichat` 作为唯一对话界面接上去。退出时杀掉 server、清掉 `state/tmp`。

## 组件

| 组件 | 负责什么 | 为什么是它 |
|---|---|---|
| [aichat](https://github.com/sigoden/aichat) | 对话壳：REPL / CMD / 角色 / RAG | Rust 单文件预编译；`AICHAT_CONFIG_DIR` 可整体改道；session 是可选功能（默认不存）；无遥测、不自动更新 |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) `llama-server` | 本地推理，暴露 `/v1/chat/completions` | 一份归档搞定 CPU / Metal / Vulkan / CUDA 构建；只往 stdout 写日志；prompt 落盘要显式开 `--log-prompts-dir`，我们从不启用 |
| GGUF 模型 | 权重 | 单个文件、可整文件拷贝、无外部依赖 |

## 数据流

```
  start.sh
    │  1. source config/portable.env
    │  2. 重定向 HOME / XDG_* / TMPDIR / HISTFILE / AICHAT_*
    │  3. 渲染 config/aichat.yaml → state/aichat/config.yaml
    │
    ├─(有 GGUF)─▶ llama-server -m models/x.gguf --host 127.0.0.1 --port 8765
    │                --alias local-model --ctx-size 8192 --no-webui
    │                （stderr → /dev/null，除非 PORTABLE_AI_DEBUG=1）
    │
    └─▶ aichat（OpenAI-compatible client → http://127.0.0.1:8765/v1）
             │
             └─ 退出 → trap: kill llama-server，清 empty state/tmp
```

没有 GGUF、但 `PORTABLE_AI_API_BASE` 非空时，第 3 步之后的地址就是你的私有端点，不启本地 server。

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
| llama-server 日志 | stderr | 丢弃（`PORTABLE_AI_DEBUG=1` 才落 `state/llama-server.log`） |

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

- `llama-server` 显式 `--host 127.0.0.1`；aichat 的 `api_base` 是 `http://127.0.0.1:8765/v1`。
- 没有更新检查、没有遥测、没有下载请求。
- `PORTABLE_AI_JAIL=1`（Linux）：整个进程树放进 `unshare -rn`（user + network namespace），只把 `lo` 起起来。除了 loopback，什么网都出不去。想验证「真的离线」就用这一档。
  - 需要内核允许非特权 user namespace（很多发行版默认允许；Ubuntu 24.04 默认的 AppArmor 限制会挡住，脚本会检测并降级为警告）。

## 取舍

- **为什么不用 Ollama？** 它是个常驻服务 + 自己的状态目录（`~/.ollama`），还要 `OLLAMA_MODELS` + `HOME` 双重重定向；llama.cpp 单文件更「便携」。
- **为什么不用 lm studio / Jan / GPT4All？** 桌面 App，体积大、配置目录多、更新/遥测不可控。
- **为什么模型不放进 git？** 2.7 GB 起，~~git 会哭~~；`fetch-model.sh` 按需下到 `models/`，已 ignore。
- **为什么 macOS x64 没有 llama.cpp？** 上游不再发这个平台的预编译包；可以用 aichat + 私有端点（`setup.sh` 会跳过并提示）。
