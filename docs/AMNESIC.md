# 关机即无痕：Tails / live OS 方案（AMNESIC）

`start.sh` 能保证「应用层不留痕」，但拦不住宿主 OS 自己的日志（USB 设备历史、Prefetch、swap……）。
想要**关机即无痕**，就把整个环境放到 live OS 上跑——宿主硬盘根本不挂载。

## 路线 A：Tails（推荐，最省心）

[Tails](https://tails.net/) 是 amnesic live OS：默认无 swap、关机清 RAM、持久区用 LUKS 加密、出网只走 Tor（可一键关网）。

### 准备（在正常机器上做，一次性）

1. 按 Tails 官方方式把 Tails 装到 U 盘（或 Ventoy + Tails ISO）。
2. 启动 Tails，开 **Persistent Storage**（加密持久区，选 *Personal Data* 就够）。
3. 把本仓库拷到持久区的家目录：`~/Persistent/portable-private-ai-agent`。
4. 一次性联网（Tails 的 Tor 就行，慢）：
   ```sh
   cd ~/Persistent/portable-private-ai-agent
   ./scripts/setup.sh --platform linux-x64
   ./scripts/fetch-model.sh qwen3.5-4b
   ```
   > 更快的做法：在普通机器上先 `./scripts/setup.sh --platform linux-x64` + 下好模型，再把整个目录拷进持久区，Tails 上全程离线。

### 使用

1. 用 U 盘启动 Tails；在欢迎页 / Tor 连接助手选 **Disable all networking**（离线模式）。
2. 终端：
   ```sh
   cd ~/Persistent/portable-private-ai-agent
   ./scripts/start.sh
   ```
3. 用完关机（Tails 会清空 RAM，持久区仍加密保存）。

### 注意

- llama.cpp 的 `ubuntu-x64` 预编译是 glibc 版本，Tails（Debian 系）可直接跑。
- Tails 的防火墙只放行 Tor；`127.0.0.1` 的 loopback 不受影响。
- Tails 上 `unshare -rn` 可能被限制，`PORTABLE_AI_JAIL` 不必开——反正已离线。
- 持久区是加密的：U 盘丢了也读不到 `state/` 和 `config/`。

## 路线 B：Ventoy + 任意 Linux live ISO（Debian live / Fedora live …）

1. Ventoy 装到 U 盘，放一个 Linux live ISO。
2. U 盘上分一个 LUKS 分区（比如 `ai-data`），放本仓库 + `bin/` + `models/`。
3. 启动 live 系统 → 解锁 LUKS → 挂载 → 跑 `./scripts/start.sh`。
4. live 系统默认不写盘；如果它自动挂载了宿主硬盘，手动 `umount` 掉。

## 路线 C：把整个系统装进 U 盘（Debian + LUKS 全盘）

适合「只用自己的 U 盘、在哪台机器都从它启动」：

- 用 Debian 安装器把系统装进 U 盘（LUKS 全盘加密，`encrypt` 安装选项）。
- 装好后把本仓库放 `~/portable-private-ai-agent`，`start.sh` 照常。
- 好处：不用每次重新解 LUKS、能常驻；坏处：U 盘就是你的「电脑」，丢了/坏了更心疼。
- 记得关闭 swap 或把 swap 也加密。

## 路线 D：不换系统，只求「少量残留可接受」

用 Tails 太重？那就接受宿主 OS 的少量痕迹（见 [THREAT-MODEL.md](THREAT-MODEL.md)），但至少：

- U 盘加 LUKS（`cryptsetup luksFormat` / VeraCrypt）。
- `PORTABLE_AI_EPHEMERAL=1`（退出即清 `state/aichat`、`state/home`、`state/xdg`）。
- Linux 上 `swapoff -a`；Windows 关休眠 `powercfg /h off`。
- 用完关掉浏览器/终端的「最近使用」记录。
