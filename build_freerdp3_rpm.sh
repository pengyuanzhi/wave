#!/bin/bash
#===============================================================================
# FreeRDP3 RPM 一键编译脚本
# 适用于 openEuler 24.03 (LTS-SP2) / RHEL / CentOS 等 RPM 发行版
# 自动检查并安装依赖，下载最新源码，编译生成 RPM 包
#
# 用法: sudo bash build_freerdp3_rpm.sh [版本号]
# 示例: sudo bash build_freerdp3_rpm.sh          # 自动获取最新版本
#        sudo bash build_freerdp3_rpm.sh 3.26.0   # 指定版本
#===============================================================================

set -euo pipefail

#---------------------------
# 配置区
#---------------------------
FREERDP_VERSION="${1:-}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${SCRIPT_DIR}/build"
SOURCE_DIR="${BUILD_DIR}/FreeRDP"
RPMBUILD_DIR="${SCRIPT_DIR}/rpmbuild"
NPROC="$(nproc)"
LOG_FILE="${SCRIPT_DIR}/build_$(date +%Y%m%d_%H%M%S).log"

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

#---------------------------
# 工具函数
#---------------------------
log()    { echo -e "${GREEN}[INFO]${NC} $*" | tee -a "$LOG_FILE"; }
warn()   { echo -e "${YELLOW}[WARN]${NC} $*" | tee -a "$LOG_FILE"; }
error()  { echo -e "${RED}[ERROR]${NC} $*" | tee -a "$LOG_FILE"; exit 1; }
step()   { echo -e "${BLUE}=====> $* <=====${NC}" | tee -a "$LOG_FILE"; }

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "此脚本需要 root 权限运行，请使用 sudo 执行"
    fi
}

#---------------------------
# 步骤 1: 获取最新版本号
#---------------------------
get_latest_version() {
    step "获取 FreeRDP 最新版本号"
    if [[ -n "${FREERDP_VERSION}" ]]; then
        log "使用指定版本: ${FREERDP_VERSION}"
        return
    fi

    log "正在从 GitHub 获取最新 Release 信息..."
    local latest
    latest=$(curl -sL "https://api.github.com/repos/FreeRDP/FreeRDP/releases/latest" \
        2>/dev/null | grep '"tag_name"' | head -1 | sed -E 's/.*"([^"]+)".*/\1/')

    if [[ -z "${latest}" ]]; then
        warn "无法从 GitHub API 获取版本号，尝试备用方法..."
        latest=$(curl -sL "https://api.github.com/repos/FreeRDP/FreeRDP/tags" \
            2>/dev/null | grep '"name"' | head -1 | sed -E 's/.*"([^"]+)".*/\1/')
    fi

    if [[ -z "${latest}" ]]; then
        warn "无法自动获取版本号，使用默认版本 3.26.0"
        FREERDP_VERSION="3.26.0"
    else
        FREERDP_VERSION="${latest}"
    fi
    log "最新版本: ${FREERDP_VERSION}"
}

#---------------------------
# 步骤 2: 检查并安装依赖
#---------------------------
install_dependencies() {
    step "检查并安装编译依赖"

    # 基本 RPM 构建工具
    local base_packages=(
        rpm-build
        cmake
        gcc
        gcc-c++
        make
        ninja-build
        curl
        wget
        tar
    )

    # 核心编译依赖 (必需)
    local required_packages=(
        openssl-devel
        libicu-devel
        zlib-devel
    )

    # X11 相关依赖
    local x11_packages=(
        libX11-devel
        libXext-devel
        libXi-devel
        libXrandr-devel
        libXrender-devel
        libXinerama-devel
        libXcursor-devel
        libXfixes-devel
        libXv-devel
        libXdamage-devel
        libxkbfile-devel
        libXtst-devel
    )

    # 可选但推荐的功能依赖
    local optional_packages=(
        alsa-lib-devel
        pulseaudio-libs-devel
        opus-devel
        ffmpeg-devel
        libjpeg-turbo-devel
        krb5-devel
        pcsc-lite-devel
        libusbx-devel
        wayland-devel
        wayland-protocols-devel
        libxkbcommon-devel
        SDL2-devel
        cups-devel
        cairo-devel
        fuse3-devel
        systemd-devel
        pam-devel
        cjson-devel
        uriparser-devel
        libpng-devel
        libwebp-devel
        xmlto
        docbook-style-xsl
    )

    # 某些发行版可能不存在或名称不同的包
    local extra_packages=(
        openh264-devel
        pkcs11-helper-devel
        gsm-devel
        lame-devel
        faac-devel
        faad2-devel
        fdk-aac-devel
        soxr-devel
        libv4l-devel
        libaom-devel
    )

    log "安装核心依赖包..."
    install_package_list "${base_packages[@]}" "${required_packages[@]}" "${x11_packages[@]}"

    log "安装推荐功能依赖包..."
    install_package_list "${optional_packages[@]}"

    log "尝试安装额外可选依赖（如不可用则跳过）..."
    for pkg in "${extra_packages[@]}"; do
        if dnf install -y "$pkg" 2>/dev/null; then
            log "  已安装: $pkg"
        else
            warn "  跳过不可用的包: $pkg"
        fi
    done

    log "依赖安装完成"
}

install_package_list() {
    local to_install=()
    for pkg in "$@"; do
        if ! rpm -q "$pkg" &>/dev/null; then
            to_install+=("$pkg")
        fi
    done

    if [[ ${#to_install[@]} -gt 0 ]]; then
        log "需要安装 ${#to_install[@]} 个包: ${to_install[*]}"
        dnf install -y "${to_install[@]}" 2>&1 | tee -a "$LOG_FILE"
    else
        log "所有依赖包已安装"
    fi
}

#---------------------------
# 步骤 3: 下载源码
#---------------------------
download_source() {
    step "下载 FreeRDP ${FREERDP_VERSION} 源码"

    mkdir -p "${BUILD_DIR}"
    local tarball="freerdp-${FREERDP_VERSION}.tar.gz"
    local tarball_path="${BUILD_DIR}/${tarball}"

    if [[ -f "${tarball_path}" ]]; then
        log "源码包已存在，跳过下载: ${tarball_path}"
    else
        # 尝试多个下载源
        local urls=(
            "https://pub.freerdp.com/releases/${tarball}"
            "https://github.com/FreeRDP/FreeRDP/releases/download/${FREERDP_VERSION}/${tarball}"
            "https://github.com/FreeRDP/FreeRDP/archive/refs/tags/${FREERDP_VERSION}.tar.gz"
        )

        local downloaded=false
        for url in "${urls[@]}"; do
            log "尝试下载: ${url}"
            if curl -fSL --connect-timeout 30 --max-time 600 -o "${tarball_path}" "${url}" 2>&1 | tee -a "$LOG_FILE"; then
                downloaded=true
                log "下载成功"
                break
            fi
            warn "下载失败，尝试下一个源..."
            rm -f "${tarball_path}"
        done

        if [[ "${downloaded}" != true ]]; then
            error "所有下载源均失败，请检查网络或手动下载源码到 ${BUILD_DIR}/"
        fi
    fi

    # 解压
    log "解压源码..."
    rm -rf "${SOURCE_DIR}"

    tar -xzf "${tarball_path}" -C "${BUILD_DIR}"

    # 找到解压后的实际目录并重命名为 FreeRDP
    local extracted_dir
    extracted_dir=$(find "${BUILD_DIR}" -maxdepth 1 -type d ! -path "${BUILD_DIR}" | head -1)
    if [[ -n "${extracted_dir}" && "${extracted_dir}" != "${SOURCE_DIR}" ]]; then
        rm -rf "${SOURCE_DIR}"
        mv "${extracted_dir}" "${SOURCE_DIR}"
    fi

    log "源码已解压到: ${SOURCE_DIR}"
}

#---------------------------
# 步骤 4: 创建 RPM Spec 文件
#---------------------------
create_spec_file() {
    step "生成 RPM Spec 文件"

    mkdir -p "${RPMBUILD_DIR}"/{SOURCES,SPECS,BUILD,RPMS,SRPMS}

    # 复制源码到 SOURCES
    local tarball="freerdp-${FREERDP_VERSION}.tar.gz"
    cp "${BUILD_DIR}/${tarball}" "${RPMBUILD_DIR}/SOURCES/"

    local build_date
    build_date=$(LC_ALL=C date '+%a %b %d %Y')

    cat > "${RPMBUILD_DIR}/SPECS/freerdp3.spec" << SPEC_EOF
Name:           freerdp3
Epoch:          2
Version:        ${FREERDP_VERSION}
Release:        1%{?dist}
Summary:        FreeRDP 3.x Client - A Free Remote Desktop Protocol Client

License:        Apache-2.0 AND HPND AND LGPL-2.1-or-later
URL:            https://www.freerdp.com/
Source0:        freerdp-%{version}.tar.gz

BuildRequires:  cmake >= 3.13
BuildRequires:  gcc, gcc-c++, make, ninja-build
BuildRequires:  openssl-devel, libicu-devel, zlib-devel
BuildRequires:  libX11-devel, libXext-devel, libXi-devel, libXrandr-devel
BuildRequires:  libXrender-devel, libXinerama-devel, libXcursor-devel
BuildRequires:  libXfixes-devel, libXv-devel, libXdamage-devel
BuildRequires:  libxkbfile-devel, libXtst-devel

%description
FreeRDP is a free implementation of the Remote Desktop Protocol (RDP),
released under the Apache license. This package provides the client binaries
and all required runtime libraries.

%prep
%setup -q -n freerdp-%{version}

%build
mkdir -p %{_vpath_builddir}
%cmake -S . -B %{_vpath_builddir} \\
    -DCMAKE_BUILD_TYPE=Release \\
    -DCMAKE_INSTALL_LIBDIR:PATH=%{_lib} \\
    -DCMAKE_SKIP_INSTALL_RPATH=ON \\
    -DWITH_CLIENT=ON \\
    -DWITH_CLIENT_SDL=OFF \\
    -DWITH_X11=ON \\
    -DWITH_WAYLAND=ON \\
    -DWITH_CHANNELS=ON \\
    -DBUILTIN_CHANNELS=OFF \\
    -DWITH_SERVER=OFF \\
    -DWITH_ALSA=ON \\
    -DWITH_PULSE=ON \\
    -DWITH_DSP_FFMPEG=ON \\
    -DWITH_FFMPEG=ON \\
    -DWITH_VIDEO_FFMPEG=ON \\
    -DWITH_CAIRO=ON \\
    -DWITH_SWSCALE=ON \\
    -DWITH_OPENSSL=ON \\
    -DWITH_KRB5=ON \\
    -DWITH_PCSC=ON \\
    -DCHANNEL_URBDRC=ON \\
    -DWITH_CUPS=ON \\
    -DWITH_FUSE=ON \\
    -DWITH_JPEG=ON \\
    -DWITH_MANPAGES=ON \\
    -DWITH_SAMPLE=OFF \\
    -DWITH_LIBSYSTEMD=ON \\
    -DWINPR_UTILS_IMAGE_PNG=ON \\
    -DWINPR_UTILS_IMAGE_JPEG=ON \\
    -DUWAC_FORCE_STATIC_BUILD=ON \\
    -DWITH_BINARY_VERSIONING=ON \\
    -DWITH_RESOURCE_VERSIONING=ON \\
    -DWITH_VERBOSE_WINPR_ASSERT=OFF \\
    -DCHANNEL_RDPECAM=ON \\
    -DCHANNEL_RDPEAR=ON \\
    -DCHANNEL_SSHAGENT=ON
%cmake_build

%install
%cmake_install

find %{buildroot} -name '*.a' -delete -print || true
find %{buildroot} -name '*.la' -delete -print || true
rm -rf %{buildroot}%{_includedir}
rm -rf %{buildroot}%{_libdir}/cmake
rm -rf %{buildroot}%{_libdir}/pkgconfig
rm -f %{buildroot}%{_libdir}/*.so

%files
%license LICENSE
%doc README.md ChangeLog
%{_bindir}/xfreerdp3
%{_bindir}/wlfreerdp3
%{_bindir}/winpr-hash3
%{_bindir}/winpr-makecert3
%{_mandir}/man1/*
%{_mandir}/man7/*
%{_libdir}/lib*.so.*

%changelog
* ${build_date} FreeRDP Builder <builder@localhost> - ${FREERDP_VERSION}-1
- Automated build of FreeRDP ${FREERDP_VERSION}
SPEC_EOF

    log "Spec 文件已生成: ${RPMBUILD_DIR}/SPECS/freerdp3.spec"
}

#---------------------------
# 步骤 5: 编译 RPM 包
#---------------------------
build_rpm() {
    step "编译 RPM 包 (使用 ${NPROC} 个核心)"

    cd "${RPMBUILD_DIR}"

    log "开始 rpmbuild -bb ..."
    rpmbuild -bb \
        --define "_topdir ${RPMBUILD_DIR}" \
        --define "_build_name_fmt %%{NAME}-%%{VERSION}-%%{RELEASE}.%%{ARCH}.rpm" \
        SPECS/freerdp3.spec \
        2>&1 | tee -a "$LOG_FILE"

    log "RPM 构建完成"
}

#---------------------------
# 步骤 6: 展示结果
#---------------------------
show_results() {
    step "构建结果"

    echo ""
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}   FreeRDP ${FREERDP_VERSION} RPM 构建完成!${NC}"
    echo -e "${GREEN}========================================${NC}"
    echo ""
    echo "生成的 RPM 包:"
    find "${RPMBUILD_DIR}/RPMS" -name "*.rpm" -type f 2>/dev/null | while read -r rpm; do
        local size
        size=$(du -h "$rpm" | cut -f1)
        echo "  ${rpm}  (${size})"
    done
    echo ""
    echo "安装方式:"
    echo "  sudo dnf install ${RPMBUILD_DIR}/RPMS/x86_64/freerdp3-*.rpm"
    echo ""
    echo "日志文件: ${LOG_FILE}"
    echo ""
}

#---------------------------
# 主流程
#---------------------------
main() {
    echo -e "${BLUE}"
    echo "  ========================================"
    echo "    FreeRDP 3.x RPM 一键编译脚本"
    echo "    适用于 openEuler / RHEL / CentOS"
    echo "  ========================================"
    echo -e "${NC}"

    check_root
    get_latest_version
    install_dependencies
    download_source
    create_spec_file
    build_rpm
    show_results
}

main "$@"
