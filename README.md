# zcode-bin

非官方的 [ZCode](https://zcode.z.ai) 桌面端 Linux 打包脚本（支持 **x86_64** 与 **aarch64**），基于 Arch Linux 的 [makepkg](https://wiki.archlinux.org/title/Creating_packages) 流程，把官方 `.deb` 包重新打包为可被 `pacman` 管理的 `zcode-bin` 包。

> ZCode 是基于 GLM 的官方适配开发工具。本项目与官方无任何隶属关系，仅做打包封装，便于在 Arch / CachyOS 等 rolling 发行版上安装与随系统升级。

> 由于 Arch Linux 官方限制了 AUR 仓库的注册，我无法直接上传到 AUR，因此选择使用此等方式方便 Arch Linux 用户使用 ZCode。

## 为什么需要它

官方仅提供 `.deb`（Debian 系）安装包。直接在 Arch 上使用会面临：

- 无法被 `pacman` 统一管理（升级、查询、卸载都脱离包管理器）；
- 依赖需要手动处理；
- 升级需要去官网手动下载。

本项目用一组脚本把这套流程自动化：

1. **自动识别架构**（`x86_64`→`x64`、`aarch64`→`arm64`）；
2. **自动检查官网最新版本**，下载对应架构的 `.deb`；
3. **原地更新 PKGBUILD** 的版本号与对应架构的 sha256；
4. **一键重新打包并通过 pacman 安装**，让 ZCode 像 AUR 包一样被管理。

## 支持的架构

| `uname -m` | pacman 架构 | ZCode 文件后缀 |
|---|---|---|
| `x86_64` | `x86_64` | `linux-x64` |
| `aarch64` | `aarch64` | `linux-arm64` |

脚本启动时会自动识别架构并选择对应的 `.deb`；运行在不支持的架构上会报错退出。

> 注意：`PKGBUILD` 同时声明了两架构的 `source_*` / `sha256sums_*`。未在本机下载过的架构，其校验和保持 `SKIP`，在对应机器上首次运行 `./update.sh` 后会被填入真实值。**不要手动运行 `updpkgsums`** —— 它会删除非当前架构的校验和行，本项目的 `update.sh` 已直接写入正确校验和。

## 依赖

- Arch Linux（或兼容发行版，如 CachyOS），需要 `pacman` / `makepkg`
- `curl`、`grep`、`sed`、`sort`、`sha256sum`（核心工具，通常已预装）

## 快速开始

```bash
# 1. 克隆
git clone https://github.com/iewnfod/zcode-bin.git
cd zcode-bin

# 2. 检查更新并下载最新 .deb（运行后会自动询问是否立即安装）
./update.sh
```

`update.sh` 在更新完成后会提示：

```
==> 是否直接执行 ./install.sh 进行安装？[Y/n]
```

直接回车（默认 **Y**）即重新打包安装；输入 `n` 跳过，可稍后手动运行 `./install.sh`。

## 详细说明

### update.sh — 检查并拉取更新

| 选项 | 作用 |
|------|------|
| `./update.sh` | 检查并在有新版本时下载、更新 PKGBUILD |
| `./update.sh -f` | 即使版本相同，也强制重新下载并刷新校验和 |
| `./update.sh -n` | dry-run，只报告最新版本，不下载、不改动文件 |
| `./update.sh -h` | 查看帮助 |

工作流程：

1. 识别当前架构（`x86_64`→`x64`，`aarch64`→`arm64`）；
2. 抓取 [zcode.z.ai/cn](https://zcode.z.ai/cn) 页面，解析其中内嵌的发布列表，得到最新版本号与对应架构 `.deb` 直链；
3. 与 PKGBUILD 中的 `pkgver` 比较，存在更新时下载新包到 `./deb/`，计算 sha256，并原地更新 PKGBUILD 的 `pkgver` 与 **当前架构**的 `sha256sums_*`；
4. 清理 `./deb/` 中本架构旧版本的 `.deb`；
5. 询问是否立即运行 `install.sh`。

### install.sh — 打包并安装

```bash
./install.sh
```

由于 makepkg 对本地 `source=()` 只按 basename 在 PKGBUILD 所在目录查找，而本项目的 `.deb` 存放在 `./deb/` 子目录，`install.sh` 会在运行 makepkg 前把当前版本的 `.deb` 临时软链到仓库根目录，结束后自动清理。

它内部执行：

```bash
makepkg -si
```

校验和已由 `update.sh` 直接写入 PKGBUILD 对应架构行，故不再使用 `updpkgsums`（它会误删另一架构的校验和行）。`makepkg -si` 构建包并以 `sudo` 安装（会提示输入密码）。

**安装成功后会自动清理** makepkg 产生的临时文件：

- `src/` —— 解包工作目录
- `pkg/` —— 打包暂存目录
- `zcode-bin-<pkgver>-<pkgrel>-<arch>.pkg.tar.*` —— 生成的包文件（含可能的 `.sig`）

> 若打包或安装失败，`src/` 会被保留以便排查。

后续升级只需在仓库目录里再次运行 `./update.sh`。

## 卸载

```bash
sudo pacman -Rns zcode-bin
```

## 备注

- 官方 `.deb` 把可执行文件装在 `/opt/ZCode/zcode`，且未在 `/usr/bin` 下提供软链（典型 electron-builder 行为，仅依赖 `.desktop` 做菜单启动）。为方便命令行使用，本项目的 PKGBUILD 额外创建了 `/usr/bin/zcode → /opt/ZCode/zcode` 软链，因此可直接在终端运行 `zcode`。

## 许可证

本项目的打包脚本以 MIT 方式发布，可自由使用与修改。ZCode 软件本身的所有权与许可证归其官方所有，请从 [官方渠道](https://zcode.z.ai) 获取并遵守其条款。
