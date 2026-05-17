#!/bin/bash

# RPM 打包脚本 - 将编译后的二进制打包成 RPM 包

set -e

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

# 配置
# 优先级: 环境变量 > 命令行参数 > 脚本所在目录
if [ -n "$WAVE_DIR" ]; then
    SOURCE_DIR="$WAVE_DIR"
elif [ -n "$1" ]; then
    SOURCE_DIR="$1"
else
    SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

BUILD_DIR="${SOURCE_DIR}/build"
RPM_BUILD_DIR="${SOURCE_DIR}/rpmbuild"
SPEC_FILE="${SOURCE_DIR}/wave.spec"
PACKAGE_NAME="wave"
VERSION="${WAVE_VERSION:-1.0.0}"
RELEASE="${WAVE_RELEASE:-1}"

# 安装路径（可通过环境变量覆盖）
WAVE_INSTALL_DIR="${WAVE_INSTALL_DIR:-/opt/wave}"

# 编译后的二进制文件列表（无扩展名）
COMPILED_BINARIES=(
    "wave-launcher"
    "wave-app"
    "wave-connect"
    "wave-license"
    "wave-installer"
    "wave-config"
    "wave-console"
)

echo -e "${BLUE}=========================================${NC}"
echo -e "${BLUE}RPM 打包脚本${NC}"
echo -e "${BLUE}=========================================${NC}"
echo ""
echo "源目录: ${SOURCE_DIR}"
echo "构建目录: ${BUILD_DIR}"
echo "RPM 构建目录: ${RPM_BUILD_DIR}"
echo "安装路径: ${WAVE_INSTALL_DIR}"
echo "包版本: ${VERSION}-${RELEASE}"
echo ""

# 显示环境变量提示
if [ -n "$WAVE_DIR" ]; then
    echo -e "${YELLOW}使用自定义工作区目录: ${WAVE_DIR}${NC}"
fi
if [ -n "$WAVE_INSTALL_DIR" ]; then
    echo -e "${YELLOW}使用自定义安装路径: ${WAVE_INSTALL_DIR}${NC}"
fi
echo ""

# 检查是否已编译
if [ ! -d "$BUILD_DIR" ] || [ -z "$(find "$BUILD_DIR" -maxdepth 1 -type f -executable 2>/dev/null | head -1)" ]; then
    echo -e "${YELLOW}⚠ 未找到编译的二进制文件${NC}"
    echo -e "${YELLOW}先运行 ./compile.sh 进行编译${NC}"
    read -p "是否现在运行编译? \(y/N\): " compile_now
    if [[ "$compile_now" =~ ^[Yy]$ ]]; then
        echo ""
        ./compile.sh
    else
        exit 1
    fi
fi

# 步骤 1: 检查 rpmbuild
echo -e "${BLUE}[1/6] 检查构建工具...${NC}"

if ! command -v rpmbuild >/dev/null 2>&1; then
    echo -e "${YELLOW}⚠ rpmbuild 未安装${NC}"
    echo "安装 rpm-build 包..."
    if command -v dnf >/dev/null 2>&1; then
        sudo dnf install -y rpm-build
    elif command -v yum >/dev/null 2>&1; then
        sudo yum install -y rpm-build
    else
        echo -e "${RED}✗ 无法安装 rpmbuild${NC}"
        exit 1
    fi
    echo -e "${GREEN}✓ rpmbuild 已安装${NC}"
else
    echo -e "${GREEN}✓ rpmbuild 已安装${NC}"
fi

echo ""

# 步骤 2: 准备 rpmbuild 目录结构
echo -e "${BLUE}[2/6] 准备 rpmbuild 目录结构...${NC}"

mkdir -p "${RPM_BUILD_DIR}"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
echo -e "${GREEN}✓ 目录结构已创建${NC}"

echo ""

# 步骤 3: 检查并清理已存在的安装目录
echo -e "${BLUE}[3/6] 检查并清理已存在的安装目录...${NC}"

if [ -d "${WAVE_INSTALL_DIR}" ]; then
    echo -e "${YELLOW}⚠ 检测到已存在的安装目录: ${WAVE_INSTALL_DIR}${NC}"
    echo -e "${YELLOW}⚠ 构建前将清理该目录以避免冲突${NC}"
    echo ""
    read -p "是否继续? \(y/N\): " confirm_clean
    if [[ "$confirm_clean" =~ ^[Yy]$ ]]; then
        echo "正在清理..."
        sudo rm -rf "${WAVE_INSTALL_DIR}"
        echo -e "${GREEN}✓ 已清理: ${WAVE_INSTALL_DIR}${NC}"
    else
        echo -e "${RED}✗ 用户取消操作${NC}"
        exit 1
    fi
else
    echo -e "${GREEN}✓ 安装目录不存在，无需清理${NC}"
fi

echo ""

# 步骤 4: 创建源码 tarball
echo -e "${BLUE}[4/6] 创建源码 tarball...${NC}"

# 创建临时目录用于打包
TEMP_DIR="${RPM_BUILD_DIR}/temp/${PACKAGE_NAME}-${VERSION}"
mkdir -p "$TEMP_DIR"

# 创建目录结构
mkdir -p "$TEMP_DIR/bin"
mkdir -p "$TEMP_DIR/apps"
mkdir -p "$TEMP_DIR/etc"

# 复制编译后的二进制文件到 bin 目录
BIN_COUNT=0
for binary in "${COMPILED_BINARIES[@]}"; do
    if [ -f "${BUILD_DIR}/${binary}" ]; then
        cp "${BUILD_DIR}/${binary}" "$TEMP_DIR/bin/"
        BIN_COUNT=$((BIN_COUNT + 1))
        echo -e "  ${GREEN}✓ 已复制: ${binary}${NC}"
    fi
done

# 复制内嵌的 FreeRDP3
if [ -d "${BUILD_DIR}/freerdp3" ]; then
    cp -a "${BUILD_DIR}/freerdp3" "$TEMP_DIR/"
    FREERDP3_BIN_SIZE=$(du -sh "${BUILD_DIR}/freerdp3" 2>/dev/null | cut -f1)
    echo -e "  ${GREEN}✓ 已复制: freerdp3/ (${FREERDP3_BIN_SIZE})${NC}"
else
    echo -e "${YELLOW}⚠ 未找到 freerdp3/ 目录，Wave RPM 将不包含 FreeRDP3${NC}"
    echo -e "${YELLOW}  请先运行 compile.sh 构建 FreeRDP3${NC}"
fi

if [ "$BIN_COUNT" -eq 0 ]; then
    echo -e "${RED}✗ 未找到任何编译后的二进制文件${NC}"
    echo -e "${RED}✗ 请先运行 compile.sh 进行编译${NC}"
    exit 1
fi
echo -e "  ${GREEN}共复制 ${BIN_COUNT} 个二进制文件到 bin/${NC}"

# 复制 apps 目录
if [ -d "${BUILD_DIR}/apps" ]; then
    cp -r "${BUILD_DIR}/apps"/* "$TEMP_DIR/apps/" 2>/dev/null || true
    echo -e "  ${GREEN}✓ 已复制: apps/ 中的文件${NC}"
elif [ -d "${SOURCE_DIR}/apps" ]; then
    # 如果 build 中没有 apps，尝试从源代码复制
    cp -r "${SOURCE_DIR}/apps"/* "$TEMP_DIR/apps/" 2>/dev/null || true
    echo -e "  ${GREEN}✓ 已复制: apps/ 中的文件（从源代码）${NC}"
fi

# 复制 etc/ 配置文件目录
if [ -d "${BUILD_DIR}/etc" ]; then
    cp -r "${BUILD_DIR}/etc"/* "$TEMP_DIR/etc/" 2>/dev/null || true
    echo -e "  ${GREEN}✓ 已复制: etc/ 配置文件${NC}"
elif [ -d "${SOURCE_DIR}/etc" ]; then
    cp -r "${SOURCE_DIR}/etc"/* "$TEMP_DIR/etc/" 2>/dev/null || true
    echo -e "  ${GREEN}✓ 已复制: etc/ 配置文件（从源代码）${NC}"
fi

# 复制配置文件
if [ -f "${BUILD_DIR}/wave.conf" ]; then
    cp "${BUILD_DIR}/wave.conf" "$TEMP_DIR/"
    echo -e "  ${GREEN}✓ 已复制: wave.conf${NC}"
elif [ -f "${SOURCE_DIR}/wave.conf" ]; then
    cp "${SOURCE_DIR}/wave.conf" "$TEMP_DIR/"
    echo -e "  ${GREEN}✓ 已复制: wave.conf（从源代码）${NC}"
fi

# 复制虚拟机配置文件
if [ -f "${BUILD_DIR}/WaveVM.xml" ]; then
    cp "${BUILD_DIR}/WaveVM.xml" "$TEMP_DIR/"
    echo -e "  ${GREEN}✓ 已复制: WaveVM.xml${NC}"
elif [ -f "${SOURCE_DIR}/WaveVM.xml" ]; then
    cp "${SOURCE_DIR}/WaveVM.xml" "$TEMP_DIR/"
    echo -e "  ${GREEN}✓ 已复制: WaveVM.xml（从源代码）${NC}"
fi

# 创建 tarball
cd "${RPM_BUILD_DIR}/temp"
tar -czf "${RPM_BUILD_DIR}/SOURCES/${PACKAGE_NAME}-${VERSION}.tar.gz" "${PACKAGE_NAME}-${VERSION}"

# 清理临时目录
rm -rf "${RPM_BUILD_DIR}/temp"

echo -e "${GREEN}✓ 源码 tarball 已创建${NC}"
echo ""

# 步骤 5: 复制 spec 文件
echo -e "${BLUE}[5/6] 复制 spec 文件...${NC}"

cp "$SPEC_FILE" "${RPM_BUILD_DIR}/SPECS/"
echo -e "${GREEN}✓ spec 文件已复制${NC}"

echo ""

# 步骤 6: 构建 RPM
echo -e "${BLUE}[6/6] 构建 RPM 包...${NC}"
echo -e "安装路径: ${WAVE_INSTALL_DIR}"
echo ""

cd "${RPM_BUILD_DIR}/SPECS"
rpmbuild -ba \
    --define "_topdir ${RPM_BUILD_DIR}" \
    --define "install_dir ${WAVE_INSTALL_DIR}" \
    --define "wave_version ${VERSION}" \
    --define "wave_release ${RELEASE}" \
    "${PACKAGE_NAME}.spec"

if [ $? -eq 0 ]; then
    echo ""
    echo -e "${GREEN}✓ RPM 构建成功${NC}"
else
    echo ""
    echo -e "${RED}✗ RPM 构建失败${NC}"
    echo "检查日志: ${RPM_BUILD_DIR}/BUILD"
    exit 1
fi

echo ""
echo -e "${BLUE}=========================================${NC}"
echo -e "${GREEN}打包完成！${NC}"
echo -e "${BLUE}=========================================${NC}"

# 输出汇总
RPM_FILE=$(find "${RPM_BUILD_DIR}/RPMS" -name "${PACKAGE_NAME}*.rpm" -type f 2>/dev/null | head -1)

if [ -n "$RPM_FILE" ]; then
    RPM_SIZE=$(du -h "$RPM_FILE" | cut -f1)
    echo ""
    echo "包名: $(basename "$RPM_FILE")"
    echo "路径: ${RPM_FILE}"
    echo "大小: ${RPM_SIZE}"
    echo ""
    echo -e "${BLUE}安装命令:${NC}"
    echo "  sudo dnf install ${RPM_FILE}"
    echo ""
fi
