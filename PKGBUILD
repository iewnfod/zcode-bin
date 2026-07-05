# Maintainer: Iewnfod <iewnfoddd@outlook.com>
pkgname=zcode-bin
pkgver=3.2.5
pkgrel=1
pkgdesc="ZCode Desktop App - 简单、迅捷、氛围十足的 GLM 官方适配开发工具"
arch=('x86_64' 'aarch64')
url="https://zcode.z.ai"
license=('custom')

depends=(
  'alsa-lib' 'at-spi2-core' 'cairo' 'dbus' 'expat' 'glib2' 'glibc' 
  'gtk3' 'hicolor-icon-theme' 'libcups' 'libgcc' 'libnotify' 'libsecret' 
  'libstdc++' 'libx11' 'libxcb' 'libxcomposite' 'libxdamage' 'libxext' 
  'libxfixes' 'libxkbcommon' 'libxrandr' 'libxss' 'libxtst' 'mesa' 
  'nspr' 'nss' 'pango' 'systemd-libs' 'util-linux-libs' 'xdg-utils'
)

optdepends=(
  'libappindicator-gtk3: 启用系统托盘图标支持'
)

provides=("zcode")
conflicts=("zcode")

source_x86_64=("deb/ZCode-${pkgver}-linux-x64.deb")
source_aarch64=("deb/ZCode-${pkgver}-linux-arm64.deb")
# 校验和由 update.sh 下载后直接写入对应架构行；未在本机下载过的架构保持 SKIP。
sha256sums_x86_64=('3af9128c974ffbf8d59cb3c666bb5a16be56a25842c74b0533747e5b4f2306d4')
sha256sums_aarch64=('SKIP')

prepare() {
  cd "${srcdir}"
  if [ -f data.tar.xz ]; then
    tar -xf data.tar.xz
  elif [ -f data.tar.gz ]; then
    tar -xf data.tar.gz
  elif [ -f data.tar.zst ]; then
    tar -xf data.tar.zst
  fi
}

package() {
  cd "${srcdir}"

  # 官方 .deb 把程序本体装在 /opt/ZCode/，桌面项与文档装在 /usr/。
  # 二者都必须拷入 pkgdir，否则可执行文件不会被安装。
  cp -a opt "${pkgdir}/"
  cp -a usr "${pkgdir}/"

  # 官方 .deb 未在 /usr/bin 下提供软链（典型 electron-builder 行为，仅靠
  # .desktop 做菜单启动）。补一个软链，使命令行可直接运行 zcode。
  install -d "${pkgdir}/usr/bin"
  ln -s /opt/ZCode/zcode "${pkgdir}/usr/bin/zcode"
}
