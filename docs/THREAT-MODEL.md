# 威胁模型与「不留痕」边界（THREAT-MODEL）

这份文档说清楚三件事：**保证什么**、**不保证什么**、**怎么自己验证**。

## 保护目标

- 对手：**宿主机的主人 / 取证者 / 旁观者**，以及**事后翻盘**的人。
- 资产：你和模型的对话内容、系统提示、上传给模型的文件、API key。
- 场景：在借来的电脑 / 共享电脑上，从 U 盘起一个私有 AI，用完后宿主盘上不留可读痕迹。

## 我们保证（应用层）

| 保证 | 怎么做到 | 怎么验证 |
|---|---|---|
| 不写 session | `save_session: false` + `AICHAT_SAVE_SESSION=false` | `tests/smoke.sh` 断言配置目录只剩 `config.yaml` |
| 不写对话日志 / message 文件 | `save: false` + `AICHAT_LOG_LEVEL=off` | 同上 |
| 不把 prompt 写到磁盘 | llama-server 默认只写 stderr；ollama 从不设 `OLLAMA_DEBUG_LOG_REQUESTS`；从不启用 `--log-prompts-dir` | `strace` 检查（见下） |
| 不写宿主目录 | `HOME` / `XDG_*` / `TMPDIR` / `HISTFILE` 全部指回 U 盘 | 同上 |
| 不联网 | 两个后端都绑 `127.0.0.1`；aichat 只连 `127.0.0.1`；Ollama 用 `OLLAMA_NO_CLOUD=1` + `OLLAMA_REMOTES=none` 关掉 ollama.com 的模型推荐/云模型；`PORTABLE_AI_JAIL=1` 直接 netns 隔离 | `strace -e trace=connect`；或开 jail 后 `curl` 外网应失败 |
| 不遥测 | aichat 无遥测、不自动更新；llama.cpp 无遥测；Ollama 的云端/推荐已关（`OLLAMA_NO_CLOUD=1`） | 源码 / `strace -e trace=connect`（实测 0 条非 loopback） |
| 进程退出清理 | trap 杀 server；清 `state/tmp` | `ls state/tmp` 为空 |

## 我们不保证（宿主操作系统层面）

这些不是环境变量能拦住的，**任何「改道」方案都拦不住**：

- **Windows**：USB 设备历史（注册表 `USBSTOR`、`setupapi.dev.log`）、Prefetch（`C:\Windows\Prefetch`）、事件日志（Event Log）、最近使用 / Jump List / 缩略图缓存、Windows Search 索引、**pagefile**。
- **Linux**：`journald`、`udev` 日志、`~/.bash_history`（如果你在启动器之外敲了命令）、atime 更新、**swap**。
- **macOS**：统一日志（`log show`）、最近使用项目、Spotlight 索引、**swapfile**。
- **内存 / 交换**：RAM 里的 prompt 可能被 swap/pagefile 写盘；休眠（hibernate）会把内存整块落盘。
- **硬件 / 固件**：BIOS/UEFI 启动记录、键盘记录器、摄像头——这个威胁模型管不了。
- **网络层**：如果用了 `PORTABLE_AI_API_BASE` 私有端点，链路上（TLS 之外）和服务器端的日志由你自己负责；服务端记得关 access log / body log。

## 想要「关机即无痕」→ 用 live OS

把整个环境跑在 **Tails**（amnesic live OS，关机清 RAM、无 swap、自带 LUKS 持久区）或其它 live Linux 上，宿主硬盘根本不挂载。
→ 见 [AMNESIC.md](AMNESIC.md)。

## 自查清单

### 1) 看有没有写宿主盘（Linux，需要 strace）

```sh
strace -f -e trace=openat,creat,unlink,rename -o /tmp/trace.log \
    ./scripts/start.sh "ping"

grep -E 'O_WRONLY|O_RDWR|O_CREAT' /tmp/trace.log \
  | grep -v "$PWD" \
  | grep -vE '/dev/(null|tty|urandom|random|ptmx|dri|udmabuf)|/proc/|/sys/|ENOENT'
```

> Ollama 后端会以读写方式打开 `/dev/dri/*`、`/dev/udmabuf`（GPU 设备节点，不是磁盘写入），过滤掉即可。

理想结果：没有任何指向宿主可写路径的 `openat(... O_CREAT ...)`。

### 2) 看有没有联网

```sh
strace -f -e trace=connect -o /tmp/net.log ./scripts/start.sh "ping"
grep -E 'AF_INET' /tmp/net.log | grep -v '127.0.0.1'
```

除了 `127.0.0.1` 应该没有别的 `AF_INET` 连接。

### 3) 用 netns 证明离线

```sh
PORTABLE_AI_JAIL=1 ./scripts/start.sh "ping"
# 在这个 namespace 里：
#   curl https://example.com  → 失败（只有 lo）
#   llama-server / aichat     → 正常
```

### 4) 退出后看 U 盘状态

```sh
./scripts/start.sh "hi" >/dev/null
find state -type f          # 应只有 state/aichat/config.yaml（+ state/home/.ollama 的密钥；+ debug 日志）
ls state/tmp               # 空
```

## 逐项缓解

| 残留 | 缓解 |
|---|---|
| `state/aichat/config.yaml` 含 API key（私有端点模式） | U 盘加 LUKS / VeraCrypt；或用 `PORTABLE_AI_EPHEMERAL=1` 退出即删 |
| 缓存目录 `state/home`、`state/xdg` | `PORTABLE_AI_EPHEMERAL=1` 退出即删 |
| swap / pagefile | Linux：`swapoff -a`；Windows：管理员关 pagefile / 关休眠（`powercfg /h off`）；最彻底：live OS |
| shell history（你在启动器之外敲的命令） | `set +o history`；PowerShell：`Set-PSReadLineOption -HistorySaveStyle SaveNothing` |
| Windows/USB/事件日志 | 无解，只能 live OS |
| 端点上云 | 用本地模型，或只用你自己的私有端点 |

## 判断标准

- **只想「别把聊天记录落在别人电脑上」** → 这个仓库默认配置就够了（应用层零留存 + 重定向）。
- **对手会翻系统日志 / 做取证** → 必须 live OS（Tails）+ U 盘 LUKS。
- **对手能在你运行时看内存** → 这已经不是软件能解决的范围了。
