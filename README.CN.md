# Lazync

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo/lazync-logo-dark.svg">
    <img src="assets/logo/lazync-logo.svg" alt="Lazync" width="420">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/shenmin/lazync/actions/workflows/build.yml"><img alt="构建状态" src="https://github.com/shenmin/lazync/actions/workflows/build.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="许可证：GPL-3.0-only" src="https://img.shields.io/badge/license-GPL--3.0--only-blue.svg"></a>
  <img alt="Free Pascal" src="https://img.shields.io/badge/Free%20Pascal-3.2.2%2B-2c5aa0.svg">
  <img alt="Linux 服务端" src="https://img.shields.io/badge/server-Linux-555.svg">
  <img alt="Windows 客户端" src="https://img.shields.io/badge/client-Windows-0078d4.svg">
  <img alt="状态：Alpha" src="https://img.shields.io/badge/status-alpha-orange.svg">
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="https://www.lazync.org">项目官网</a> ·
  <a href="DEPLOYMENT.md">部署指南</a> ·
  <a href="docs/API.md">API</a>
</p>

Lazync 是一套面向个人 NAS 和 Linux 文件服务器的开源自托管文件库与目录同步系统。服务端使用 Free Pascal 开发，Windows 桌面客户端使用 Lazarus LCL。

服务端将当前文件以普通文件形式保存在 Lazync 专属文件库中，同时维护历史版本；Windows 客户端在后台同步一个已经绑定的本地目录。Lazync 面向希望自行掌控存储位置和同步服务的用户与小型团队。

> **项目状态：Alpha。** 当前版本已经提供完整的多设备文件与文件夹双向同步（含保留身份的移动/重命名配对、并发修改冲突副本保留、基于墓碑的离线恢复及网页回收站恢复）。将 Lazync 作为重要数据的唯一副本前，请先阅读[已知限制](#已知限制)。

## 主要特性

### 自托管服务端

- 使用普通文件存储当前内容，以稳定文件身份维护历史版本；存储架构 v2 对元数据目录采用两级十六进制分片（支持启动时自动从 v1 迁移）并提供持久化分片 SHA-256 哈希索引。
- 支持 8 MiB 分块断点上传、带条件的字节范围下载、HTTP/1.1 Keep-Alive 连接复用，以及可配置的空闲上传会话清理与运维审计接口（`upload_session_retention_days`、`/api/v1/uploads/maintenance`，网页回收站绝不自动清空）。
- 使用带内存序列索引的持久增量变更日志和游标；游标过期时明确回退到完整校验。
- 使用原子替换、中断操作恢复记录和文件库单写入者锁。
- 提供用户账号、可撤销设备凭据、限时会话、登录限流，以及按目录分配的只读或读写权限。
- 中英文 Web 文件管理器支持上传、下载、新建目录、文件与显式非空目录删除到回收站、256 分片持久化删除墓碑（`tombstone_retention_days`、`/api/v1/tombstones`）、保身份回收站恢复、查看和恢复历史版本、已授权同步设备清单与远程撤销（`/web/devices`），以及管理员用户管理。
- 可直接启用 HTTPS，也可部署在 TLS 反向代理之后。

### Windows 客户端

- 中英文桌面界面，可常驻系统托盘运行。
- 当前界面支持一个账号和一个托管目录，内部绑定模型可继续扩展。
- 使用递归 `ReadDirectoryChangesW` 监听，并通过周期完整校验覆盖漏事件、离线修改和监听溢出。
- 上传与下载分别使用 FIFO 队列；两个方向可各运行一个传输任务。
- 持久保存二进制同步基线、显式工作队列与断点状态，按工作线程复用 HTTP/1.1 Keep-Alive TLS 连接，校验 SHA-256，使用 ETag 保护并发写入，并原子安装下载文件。
- “活动”页上方提供实时“工作队列”（显示字节进度，提供按项“详情...”诊断弹窗并支持跨重启保留的“立即重试”、“取消”与“忽略”操作），下方提供事件日志。
- 受保护的本地与远端双向删除传播：本地删除经过约 3 秒安全保存等待期、托管根目录绑定标记校验及大批量确认护栏（单批超过 1000 个文件或超过基线 20% 时暂停确认），通过带 `If-Match` 的条件 `DELETE` 将未改动的服务端文件移入网页回收站，远端有新版本返回 `412` 时保留并重新下载。
- 保留不可变身份的文件与文件夹重命名/移动配对（按 `(size, sha256)` 调用条件 `/api/v1/files/move`，对端客户端直接复用本地已校验文件零重传落盘），以及双向并发修改同目录冲突副本保留（`<stem> (conflict ...)<ext>`）。
- 双向同步空目录，支持文件、目录、Glob 和扩展名过滤。
- 可选安装资源管理器状态角标（上限 131,072 项，优先保留异常与活跃传输项），并为托管根目录显示 Lazync 图标。
- 设备令牌保存在 Windows Credential Manager，支持自定义设备名称与原生“管理已授权设备”远程撤销界面；密码和令牌不会写入客户端 INI。
- 自动使用 Windows 受信任根证书；私有证书无法自动验证时，必须明确核对 SHA-256 指纹并按账号绑定固定。

## 系统结构

```text
Windows 托管目录
        |
        | 文件系统通知 + 周期校验
        v
Lazync Windows 客户端  <==== HTTPS ====>  Lazync 服务端
        |                                      |
        | Credential Manager                   | 用户权限 / 历史版本
        v                                      v
本地绑定状态                            Lazync 专属文件库
```

服务端负责账号权限、文件身份、历史版本和远端变更日志。客户端只管理用户配置的托管目录，以及该目录内隐藏的 `.lazync-client` 元数据目录。

## 快速开始

### 构建 Linux 服务端

要求 Free Pascal 3.2.2 或更高版本。使用内置 HTTPS 监听时，还需要 OpenSSL 3 开发与运行库。

```bash
git clone https://github.com/shenmin/lazync.git
cd lazync
bash ./scripts/build_linux.sh
```

服务端程序生成到 `build/linux/server/lazync_server`。

生成私有配置，检查存储和 TLS 路径，然后校验并启动：

```bash
./build/linux/server/lazync_server \
  --write-example-config ./lazync-server.ini
./build/linux/server/lazync_server \
  --config ./lazync-server.ini --check-config
./build/linux/server/lazync_server \
  --config ./lazync-server.ini
```

不要通过路由器端口映射暴露明文 HTTP 监听。systemd、NAS 单目录部署、反向代理、私有 CA 和证书续期请参阅 [Linux/NAS 部署指南](DEPLOYMENT.md)。

### 构建 Windows 客户端

构建要求：

- 带 Win64 Free Pascal 编译器的 Lazarus；
- 可信的 Win64 OpenSSL 3 运行库，其中包含 `libssl-3-x64.dll` 和 `libcrypto-3-x64.dll`。

设置 `LAZARUS_DIR` 和可选的 `OPENSSL_BIN_DIR`，或者直接传入路径：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build_windows.ps1 `
  -LazarusDir D:\lazarus `
  -OpenSslBinDir "C:\Program Files\Git\mingw64\bin"
```

如需同时生成安装程序和便携包，请安装 Inno Setup 6 后运行 `scripts/package_windows.ps1`，详见 [`packaging/windows/README.md`](packaging/windows/README.md)。

便携版客户端生成到 `build/windows/client`。运行 `lazync_client.exe`，填写 HTTPS 服务端地址、账号和一个空目录或可安全恢复的 Lazync 托管目录。资源管理器角标为可选功能，注册方法参见 [`packaging/windows/README.md`](packaging/windows/README.md)。

## 安全模型

- 离开本机进程边界的连接必须使用 HTTPS。
- 服务端当前文件和历史版本均为明文；需要静态加密时应启用 NAS 卷加密。
- 服务端 INI 按设计保存由 root 管理的管理员密码，必须限制其读取权限。
- 不允许其他程序直接写入 Lazync 服务端文件库。
- 备份时必须在同一个一致性快照中包含当前文件和 `.lazync` 元数据目录。
- 手动信任证书前，应通过独立渠道向服务器管理员核对指纹。

准备从公网访问前，请阅读 [SECURITY.md](SECURITY.md)。

## 已知限制

以下功能尚未实现：

- 在桌面界面同时启用多个账号或多个托管目录；
- 二进制差量传输和自动更新。

删除、重命名与冲突行为说明：

- 连接协议 v2 服务端（支持 `conditional_file_delete` 和 `trash_restore`）时，本地删除文件或文件夹会在通过安全护栏后同步到服务端，被删除的服务端文件会移入网页回收站（`/web/trash`）并保留历史版本供随时恢复；连接旧版协议 v1 服务端时则不会传播本地删除，缺失项会被重新下载。
- 连接支持 `conditional_file_move` 的服务端时，本地文件与文件夹重命名/移动按 `(size, sha256)` 配对调用条件 `/api/v1/files/move`，直接延续文件身份与历史版本而不经过回收站。
- 双端同时修改或同名新增不同内容文件时，本地版本自动另存为同目录 `<stem> (conflict ...)<ext>` 冲突副本并在可写范围内上传，原路径下载服务端版本，双方数据均不丢失。
- 仅改变字母大小写的本地重命名会继续同步到服务端原有大小写路径，不会触发删除或重复创建。

修改后的文件仍需完整传输，但上传和下载中断后可以续传。桌面协议允许最大 2 TB 的单个文件和每个绑定最多 50 万个文件；实际能力还取决于 NAS、文件系统、网络、版本保留策略和目录结构。详见[容量与传输限制](docs/LIMITS.md)。

## 仓库结构

```text
assets/       Logo 与应用图像资源
client/       Lazarus LCL 客户端和资源管理器扩展源码
server/       Free Pascal 服务端与托管文件库源码
shared/       客户端和服务端共享单元
docs/         API、存储和容量文档
packaging/    systemd、NAS 单目录和 Windows 打包资源
scripts/      公开构建和图像生成入口
third_party/  第三方依赖及其许可证说明
```

构建产物统一生成到 `build/`，不会纳入版本管理。

## 文档

- [Linux/NAS 部署](DEPLOYMENT.md)
- [HTTP API 参考](docs/API.md)
- [存储模型](docs/STORAGE.md)
- [容量与传输限制](docs/LIMITS.md)
- [Windows 打包](packaging/windows/README.md)
- [安全策略](SECURITY.md)

## 许可证

Lazync 使用 [GNU General Public License version 3](LICENSE)（`GPL-3.0-only`）。仓库内第三方依赖保留各自兼容许可证，详见 [`third_party/synapse/README.md`](third_party/synapse/README.md) 和对应源码文件头。

Lazync 由 “Lazarus” 和 “sync” 组合而来，与 Dropbox、Synology、Microsoft 或其他存储厂商没有从属关系。
