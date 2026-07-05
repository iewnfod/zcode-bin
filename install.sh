#!/usr/bin/env bash
#
# install.sh — 基于 PKGBUILD 重新打包并安装 zcode-bin
#
# 自动识别当前架构（x86_64→x64，aarch64→arm64）。
#
# 说明：makepkg 对本地 source 文件按 basename（仅文件名）在 PKGBUILD
# 所在目录查找，而 update.sh 把 .deb 存放在 ./deb/ 子目录中，二者路径
# 不一致。因此这里先把当前版本、当前架构对应的 .deb 软链到仓库根目录，
# 再交给 makepkg。
#
# 校验和已由 update.sh 直接写入 PKGBUILD（updpkgsums 会误删另一架构的
# sha256sums 行，故不使用）。
#
# 安装成功后会清理 makepkg 产生的临时文件：
#   src/  pkg/  zcode-bin-<ver>-<rel>-<arch>.pkg.tar.*
# 失败则保留 src/ 以便排查。根目录的临时软链无论成败都会清理。
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m==> 错误:\033[0m %s\n' "$*" >&2; exit 1; }

# ─── 架构检测 ──────────────────────────────────────────────────────────────
machine_arch="$(uname -m)"
case "$machine_arch" in
  x86_64)  suffix='x64'   ;;
  aarch64) suffix='arm64' ;;
  *) die "不支持的架构：$machine_arch（仅支持 x86_64 / aarch64）" ;;
esac
parch="$machine_arch"   # pacman 架构名（= uname -m）

PKGBUILD="${SCRIPT_DIR}/PKGBUILD"
DEB_DIR="${SCRIPT_DIR}/deb"

[[ -f "$PKGBUILD" ]] || die "未找到 PKGBUILD"

# 从 PKGBUILD 读取版本信息（取首个赋值，去掉可能的引号）
read_field() {
  command grep -E "^$1=" "$PKGBUILD" | head -n1 \
    | sed -E "s/^$1=//; s/^[\"']//; s/[\"']$//"
}
pkgver="$(read_field pkgver)"
pkgrel="$(read_field pkgrel)"
pkgname="$(read_field pkgname)"
[[ -n "$pkgver" ]] || die "无法从 PKGBUILD 解析 pkgver"
[[ -n "$pkgrel" ]] || die "无法从 PKGBUILD 解析 pkgrel"
[[ -n "$pkgname" ]] || die "无法从 PKGBUILD 解析 pkgname"

deb="${DEB_DIR}/ZCode-${pkgver}-linux-${suffix}.deb"
[[ -f "$deb" ]] || die "缺少 $deb，请先运行 ./update.sh"

log "架构：$parch（$suffix）｜版本：$pkgver-$pkgrel"

# makepkg 按 basename 查找 source，故在仓库根目录建立指向 deb/ 的软链
link="$(basename "$deb")"

# 顺手清理根目录中遗留的、已失效的同模式软链（切架构时也清掉另一架构软链）
shopt -s nullglob
for old in ZCode-*-linux-*.deb; do
  [[ "$old" == "$link" ]] && continue
  [[ -L "$old" && ! -e "$old" ]] && rm -f "$old"
done
shopt -u nullglob

ln -sf "deb/${link}" "$link"

# 清理 makepkg 产生的临时文件（仅在安装成功后调用）
# 文件名格式：zcode-bin-<pkgver>-<pkgrel>-<arch>.pkg.tar.<ext>
cleanup() {
  rm -rf "${SCRIPT_DIR}/src" "${SCRIPT_DIR}/pkg"
  rm -f "${SCRIPT_DIR}/${pkgname}-${pkgver}-${pkgrel}-"*.pkg.tar.*
}

# 无论成功失败都清理根目录临时软链
trap 'rm -f "$link"' EXIT

# --noconfirm：安装提示自动确认。脚本由用户主动触发，默认即“安装”，
# 且避免在管道/重定向等非 tty 环境下 sudo pacman -U 因读不到 stdin 而失败。
if makepkg -si --noconfirm; then
  log "安装成功，清理临时文件…"
  cleanup
  log "完成。"
else
  die "打包或安装失败（保留 src/ 供排查）"
fi
