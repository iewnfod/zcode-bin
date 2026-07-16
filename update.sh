#!/usr/bin/env bash
#
# update.sh — 自动检查并拉取 ZCode 官方 Linux .deb 更新（x64 / arm64）
#
# 工作流程：
#   1. 自动识别当前架构（x86_64→x64，aarch64→arm64）。
#   2. 抓取 ZCode 官网 SSR HTML，解析其中内嵌的发布列表，得到最新版本号
#      及对应的 .deb 下载链接（托管于 cdn-zcode.z.ai）。
#   3. 与 PKGBUILD 中的 pkgver 比较，存在更新时下载新包到 ./deb/，
#      计算 sha256，并原地更新 PKGBUILD 的 pkgver、对应架构的 source_*
#      与 sha256sums_*。
#   4. 清理 ./deb/ 中本架构旧版本的 .deb，保持目录只含当前版本。
#
# 用法：
#   ./update.sh            # 检查并在有更新时执行更新
#   ./update.sh -f         # 即使版本相同也强制重新下载并刷新校验和
#   ./update.sh -n         # dry-run，只报告最新版本，不下载、不改动文件
#
# 依赖：bash 4+、curl、grep、sed、sort、sha256sum（均为常见核心工具）。
#
set -euo pipefail

# ─── 工具函数 ──────────────────────────────────────────────────────────────
log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
note() { printf '\033[1;36m  ->\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!>\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m==> 错误:\033[0m %s\n' "$*" >&2; exit 1; }

# ─── 架构检测 ──────────────────────────────────────────────────────────────
# uname -m   → pacman arch = ZCode 文件后缀映射：
#   x86_64   → x86_64  / x64
#   aarch64  → aarch64 / arm64
machine_arch="$(uname -m)"
case "$machine_arch" in
  x86_64)  suffix='x64'   ;;
  aarch64) suffix='arm64' ;;
  *) die "不支持的架构：$machine_arch（仅支持 x86_64 / aarch64）" ;;
esac
parch="$machine_arch"   # pacman 架构名（= uname -m）
# 转义给 BRE 正则用（值均为纯字母，当前无需转义，保留以便扩展）
suffix_re="$suffix"
log "架构：$parch（ZCode 后缀 linux-$suffix）"

# ─── 配置 ──────────────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKGBUILD="${SCRIPT_DIR}/PKGBUILD"
DEB_DIR="${SCRIPT_DIR}/deb"
DOWNLOAD_PAGE="https://zcode.z.ai/cn"
USER_AGENT="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"

# 从官网 HTML 中提取版本号时所匹配的发布文件名片段，例如 ZCode-3.2.5
VERSION_RE='ZCode-[0-9]+\.[0-9]+\.[0-9]+'
# 当前架构对应的 .deb 下载链接正则（host 固定为 cdn-zcode.z.ai）
# 注意 3.3.6 起官网 CDN 路径新增了一层 linux-${suffix}/ 子目录：
#   .../releases/<ver>/linux-x64/ZCode-<ver>-linux-x64.deb
DEB_URL_RE="https://cdn-zcode\.z\.ai/zcode/electron/releases/[0-9]+\.[0-9]+\.[0-9]+/linux-${suffix_re}/ZCode-[0-9]+\.[0-9]+\.[0-9]+-linux-${suffix_re}\.deb"

# ─── 参数解析 ──────────────────────────────────────────────────────────────
FORCE=0
DRY_RUN=0
while getopts ":fnh" opt; do
  case "$opt" in
    f) FORCE=1 ;;
    n) DRY_RUN=1 ;;
    h)
      sed -n '2,/^$/p' "$0" | sed 's/^# \?//'
      exit 0
      ;;
    \?)
      echo "未知选项: -$OPTARG（使用 -h 查看帮助）" >&2
      exit 2
      ;;
  esac
done

# 依赖自检
for dep in curl grep sed sort sha256sum; do
  command -v "$dep" >/dev/null 2>&1 || die "缺少依赖：$dep"
done
[[ -f "$PKGBUILD" ]] || die "未找到 PKGBUILD：$PKGBUILD"
mkdir -p "$DEB_DIR"

# 读取当前 pkgver（取首个 pkgver= 赋值，去掉可能的引号）
current_pkgver="$(command grep -E '^pkgver=' "$PKGBUILD" | head -n1 | sed -E 's/^pkgver=//; s/^["'\'']//; s/["'\'']$//')"
[[ -n "$current_pkgver" ]] || die "无法从 PKGBUILD 中解析 pkgver"

log "当前 pkgver：$current_pkgver"

# ─── 1. 抓取官网并解析最新版本 ─────────────────────────────────────────────
note "抓取 $DOWNLOAD_PAGE"
html="$(curl -fsSL -A "$USER_AGENT" "$DOWNLOAD_PAGE")" \
  || die "抓取官网失败，请检查网络连接"

# 从发布列表中提取所有版本号并取最大值（sort -V 语义版本排序）
mapfile -t versions < <(printf '%s\n' "$html" \
  | command grep -oE "$VERSION_RE" \
  | sed 's/^ZCode-//' \
  | sort -uV)

(( ${#versions[@]} > 0 )) || die "未能从官网 HTML 中解析到任何版本号（页面结构可能已变更）"

latest="${versions[-1]}"
note "官网最新版本：$latest"

# 从 HTML 中提取最新版本对应的 linux-${suffix} .deb 直链
# 末尾 || true 必需：set -e + pipefail 下，grep 无匹配会返回 1，
# 令整个命令替换失败而静默退出脚本。这里吞掉该失败，交由下方兜底处理。
download_url="$(printf '%s\n' "$html" \
  | command grep -oE "$DEB_URL_RE" \
  | command grep -F "ZCode-${latest}-linux-${suffix}.deb" \
  | head -n1 || true)"

# 兜底：官网未直接给出该链接时，按既定规则拼装（cdn 路径稳定）
if [[ -z "$download_url" ]]; then
  download_url="https://cdn-zcode.z.ai/zcode/electron/releases/${latest}/linux-${suffix}/ZCode-${latest}-linux-${suffix}.deb"
  warn "未在页面中找到直链，使用推断 URL：$download_url"
fi
note "下载链接：$download_url"

# dry-run：只报告，不改动
if (( DRY_RUN )); then
  log "dry-run 模式：不下载、不修改文件"
  if [[ "$latest" != "$current_pkgver" ]]; then
    echo "  发现新版本：$current_pkgver → $latest"
  else
    echo "  已是最新版本"
  fi
  exit 0
fi

# ─── 2. 版本比较 ───────────────────────────────────────────────────────────
is_newer() {
  # 当 $1 严格大于 $2 时返回 0（真），采用 sort -V 比较
  local newest
  newest="$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)"
  [[ "$newest" == "$1" && "$1" != "$2" ]]
}

if (( ! FORCE )) && [[ "$latest" == "$current_pkgver" ]]; then
  log "已是最新版本（$latest），无需更新。使用 -f 可强制刷新。"
  exit 0
fi

if is_newer "$latest" "$current_pkgver"; then
  log "发现新版本：$current_pkgver → $latest"
elif (( FORCE )); then
  log "强制刷新当前版本：$latest"
else
  # 理论上不会走到这里（上方已处理相等情况）
  warn "官网版本 ($latest) 不高于当前版本 ($current_pkgver)，跳过。"
  exit 0
fi

# ─── 3. 下载新包到 ./deb/ ──────────────────────────────────────────────────
deb_file="${DEB_DIR}/ZCode-${latest}-linux-${suffix}.deb"
log "下载 .deb 到 $deb_file"
# 先写到临时文件，成功后再原子替换，避免半成品
tmp_file="${deb_file}.part"
curl -fSL -A "$USER_AGENT" -o "$tmp_file" "$download_url" \
  || { rm -f "$tmp_file"; die "下载失败：$download_url"; }
mv -f "$tmp_file" "$deb_file"

# 校验确实是 deb（ar 归档以 "!<arch>\n" 起始）
if ! head -c 8 "$deb_file" | command grep -q '^!<arch>'; then
  rm -f "$deb_file"
  die "下载的文件不是有效的 .deb 归档，已删除"
fi

# 计算 sha256
sha256="$(sha256sum "$deb_file" | awk '{print $1}')"
note "sha256：$sha256"

# ─── 4. 更新 PKGBUILD（pkgver + 当前架构的 sha256sums_${parch}）──────────────
log "更新 PKGBUILD"

# pkgver：仅替换首个匹配行。
# 注意 source_${parch}=() 引用 ${pkgver}，因此文件名会自动跟随，无需单独改 source 行。
if command grep -qE '^pkgver=' "$PKGBUILD"; then
  # 使用临时变量 + sed 替换，兼容 GNU 与 BSD sed
  new_pkgbuild="$(sed -E "0,/^pkgver=.*/ s//pkgver=${latest}/" "$PKGBUILD")"
else
  die "PKGBUILD 中找不到 pkgver= 行"
fi

# sha256sums_${parch}：只更新当前架构的校验和，保留另一架构不动。
# 支持多种写法：sha256sums_x86_64=('...') / ="..." / =(...)
sums_line="sha256sums_${parch}"
if printf '%s\n' "$new_pkgbuild" | command grep -qE "^${sums_line}="; then
  new_pkgbuild="$(printf '%s\n' "$new_pkgbuild" \
    | sed -E "0,/^${sums_line}=.*/ s//${sums_line}=('${sha256}')/")"
else
  # 无对应架构的 sha256sums 行，则在 source_${parch}= 行之后追加
  if printf '%s\n' "$new_pkgbuild" | command grep -qE "^source_${parch}="; then
    new_pkgbuild="$(printf '%s\n' "$new_pkgbuild" \
      | sed -E "/^source_${parch}=/ a ${sums_line}=('${sha256}')")"
  else
    die "PKGBUILD 中找不到 ${sums_line}= 或 source_${parch}= 行"
  fi
fi

printf '%s\n' "$new_pkgbuild" > "$PKGBUILD"
note "已写入 pkgver=${latest} 与 ${sums_line}=('${sha256}')"

# ─── 5. 清理旧版本 .deb（仅本架构）────────────────────────────────────────
shopt -s nullglob
for old in "$DEB_DIR"/ZCode-*-linux-${suffix}.deb; do
  [[ "$old" == "$deb_file" ]] && continue
  warn "移除旧版本包：$(basename "$old")"
  rm -f "$old"
done
shopt -u nullglob

log "完成。"

# ─── 6. 询问是否立即安装 ────────────────────────────────────────────────────
# 默认 Y：直接回车即执行 install.sh，输入 n 或其他则跳过。
read -r -p $'\033[1;34m==>\033[0m 是否直接执行 ./install.sh 进行安装？[Y/n] ' answer
case "${answer:-Y}" in
  [Nn]*)
    log "已跳过安装。可稍后手动运行 ./install.sh"
    ;;
  *)
    log "执行 ./install.sh"
    bash "${SCRIPT_DIR}/install.sh" || die "安装失败"
    ;;
esac
