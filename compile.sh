#!/bin/bash

# 工作区编译脚本 - 将 .sh 和 .py 文件编译成二进制文件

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
DATE=$(date +%Y%m%d_%H%M%S)

# 支持通过环境变量自定义安装目录
INSTALL_DIR="${WAVE_INSTALL_DIR:-/opt/wave}"
APP_NAME="wave"

echo -e "${BLUE}=========================================${NC}"
echo -e "${BLUE}工作区编译脚本${NC}"
echo -e "${BLUE}=========================================${NC}"
echo ""
echo "源目录: ${SOURCE_DIR}"
echo "构建目录: ${BUILD_DIR}"
echo "时间: ${DATE}"
echo ""

# 检查源目录
if [ ! -d "$SOURCE_DIR" ]; then
    echo -e "${RED}错误: 源目录不存在: ${SOURCE_DIR}${NC}"
    exit 1
fi

# 步骤 1: 创建构建目录
echo -e "${BLUE}[1/7] 创建构建目录...${NC}"
mkdir -p "$BUILD_DIR"
echo -e "${GREEN}✓ 构建目录已创建${NC}"
echo ""

# 步骤 2: 检查编译工具
echo -e "${BLUE}[2/7] 检查编译工具...${NC}"

# 检查 Python
if command -v python3 >/dev/null 2>&1; then
    PYTHON_VERSION=$(python3 --version)
    echo -e "${GREEN}✓ Python: ${PYTHON_VERSION}${NC}"
else
    echo -e "${RED}✗ Python 未安装${NC}"
    exit 1
fi

# 检查 PyInstaller
PYINSTALLER_AVAILABLE=false
if python3 -c "import PyInstaller" 2>/dev/null; then
    PYINSTALLER_AVAILABLE=true
    PYINSTALLER_VERSION=$(python3 -c "import PyInstaller; print(PyInstaller.__version__)")
    echo -e "${GREEN}✓ PyInstaller: ${PYINSTALLER_VERSION}${NC}"
else
    echo -e "${YELLOW}⚠ PyInstaller 未安装${NC}"
fi

# 检查 shc
SHC_AVAILABLE=false
if command -v shc >/dev/null 2>&1; then
    SHC_AVAILABLE=true
    echo -e "${GREEN}✓ shc 已安装${NC}"
else
    echo -e "${YELLOW}⚠ shc 未安装${NC}"
fi

echo ""

# ============================================================================
# 内联共享库函数
# 将 lib/*.sh 的内容直接嵌入到主脚本中，替换 source 语句，
# 从而在编译后不再需要 lib/ 目录，保护源码不被泄露。
# ============================================================================

# 全局数组：记录已内联的库名，防止重复内联
declare -A _INLINED_LIBS=()

# 内联单个库文件内容
# 参数: $1 = 库名 (如 hardware.sh)
# 输出: 库文件内容（带标记），或空（如果已内联）
_inline_single_lib() {
    local lib_name="$1"
    local lib_path="${SOURCE_DIR}/lib/${lib_name}"

    # 检查是否已内联（防止重复）
    if [[ -n "${_INLINED_LIBS[$lib_name]:-}" ]]; then
        return 0
    fi
    _INLINED_LIBS[$lib_name]=1

    if [[ ! -f "$lib_path" ]]; then
        echo "# >>> INLINE: lib/${lib_name} — 文件未找到，跳过 >>>" >&2
        return 1
    fi

    echo "# >>> INLINE: lib/${lib_name} >>>"
    # 去掉 shebang 行，保留其余内容
    sed '1{/^#!/d}' "$lib_path"
    echo "# <<< INLINE: lib/${lib_name} <<<"
}

# 处理单个脚本：解析 source 语句并内联 lib 内容
# 参数: $1 = 源脚本路径, $2 = 目标暂存路径
_inline_script_libs() {
    local src="$1"
    local dst="$2"
    local script_name
    script_name="$(basename "$src")"

    # 重置已内联记录（每个脚本独立跟踪）
    _INLINED_LIBS=()

    # 已知的库名列表（用于匹配 source "$LIB_DIR/xxx.sh" 等模式）
    local known_libs=(hardware.sh license.sh logger.sh network.sh permission.sh)

    # 第一步：用 awk 删除包裹 source lib/xxx.sh 的 if/fi 结构
    # 匹配模式:
    #   if [[ -f "...lib/xxx.sh" ]]; then   →  删除此行
    #   if [ -f "$LIB_DIR/xxx.sh" ]; then    →  删除此行
    #       source "...lib/xxx.sh"           →  保留（后面处理）
    #   fi                                    →  删除此行（与 if 配对）

    local tmp1 tmp2
    tmp1="$(mktemp)"
    tmp2="$(mktemp)"

    cp "$src" "$tmp1"

    # 构建 if 行匹配模式：
    #   lib/xxx.sh, $LIB_DIR/xxx.sh, $xxx_DIR/xxx.sh
    local lib_pattern=""
    for lib in "${known_libs[@]}"; do
        if [[ -n "$lib_pattern" ]]; then
            lib_pattern="$lib_pattern|"
        fi
        # 匹配: lib/xxx.sh 或 $变量/xxx.sh 或 $变量结尾xxx.sh
        lib_pattern="${lib_pattern}lib/${lib}|\\\$[A-Za-z_]*DIR/${lib}|\\\$[A-Za-z_]*DIR}${lib}|\\\$[A-Za-z_]*DIR"
    done

    # 删除 if [... -f/-e ... ]; then 行（匹配 lib/xxx.sh 或 $DIR/xxx.sh）和对应 fi
    awk -v pat="$lib_pattern" -v libnames="$(echo "${known_libs[*]}")" '
    BEGIN {
        skip_fi = 0
        split(libnames, libs, " ")
    }
    /^[[:space:]]*if[[:space:]]+/ {
        if ($0 ~ /-f/ || $0 ~ /-e/) {
            # 匹配 lib/xxx.sh 模式
            if ($0 ~ pat) {
                skip_fi = 1
                next
            }
            # 匹配 $DIR/xxx.sh 模式（检查 if 行是否包含已知库名）
            for (i in libs) {
                if ($0 ~ libs[i]) {
                    # 确认包含 DIR 变量引用
                    if ($0 ~ /\$[A-Za-z_]*DIR/) {
                        skip_fi = 1
                        next
                    }
                }
            }
        }
    }
    /^[[:space:]]*fi[[:space:]]*$/ {
        if (skip_fi > 0) {
            skip_fi = 0
            next
        }
    }
    { print }
    ' "$tmp1" > "$tmp2"

    # 第二步：逐行处理，将 source 语句替换为内联内容
    local inlined_content
    inlined_content=""

    while IFS= read -r line || [[ -n "$line" ]]; do
        local replaced=false
        local lib_name=""

        # 模式 1: 行中包含 lib/xxx.sh (如 source "${SCRIPT_DIR_PATH}/lib/hardware.sh")
        if [[ "$line" =~ lib/([a-zA-Z0-9_-]+\.sh) ]]; then
            lib_name="${BASH_REMATCH[1]}"
        # 模式 2: source "$LIB_DIR/xxx.sh" 或 source "$xxx_DIR/xxx.sh"
        # 匹配已知库名在 source 命令参数中
        else
            local trimmed_line
            trimmed_line="$(echo "$line" | sed 's/^[[:space:]]*//')"
            if echo "$trimmed_line" | grep -qE '^(source|\.)\s'; then
                for lib in "${known_libs[@]}"; do
                    if echo "$line" | grep -qE "\$$[A-Z_]*DIR[/\"]+${lib}"; then
                        lib_name="$lib"
                        break
                    fi
                    # 也匹配 $LIB_DIR/xxx.sh 模式
                    if echo "$line" | grep -qE "\"\\\$[A-Z_]*DIR/${lib}\""; then
                        lib_name="$lib"
                        break
                    fi
                done
            fi
        fi

        if [[ -n "$lib_name" ]]; then
            # 确认这是 source 或 . 命令（非注释）
            local trimmed
            trimmed="$(echo "$line" | sed 's/^[[:space:]]*//')"

            # 跳过纯注释行（以 # 开头但不是 #!）
            if [[ "$trimmed" =~ ^#[^!] ]]; then
                : # 注释，不处理
            elif echo "$trimmed" | grep -qE '^(source|\.)\s'; then
                local lib_content
                lib_content="$(_inline_single_lib "$lib_name")"
                if [[ -n "$lib_content" ]]; then
                    inlined_content+="${lib_content}"$'\n'
                fi
                replaced=true
            elif echo "$line" | grep -qE '(source|\.)\s'; then
                local lib_content
                lib_content="$(_inline_single_lib "$lib_name")"
                if [[ -n "$lib_content" ]]; then
                    inlined_content+="${lib_content}"$'\n'
                fi
                replaced=true
            fi
        fi

        if [[ "$replaced" == "false" ]]; then
            inlined_content+="${line}"$'\n'
        fi
    done < "$tmp2"

    # 写入目标文件
    printf '%s' "$inlined_content" > "$dst"
    chmod +x "$dst"

    # 清理临时文件
    rm -f "$tmp1" "$tmp2"
}

# 主内联函数：为所有 Bash 脚本创建内联了 lib 的暂存副本
# 返回: 暂存目录路径写入 $STAGE_DIR
create_staged_scripts() {
    STAGE_DIR="$(mktemp -d "${BUILD_DIR}/.inline_stage.XXXXXX")"

    echo -e "${BLUE}  创建内联暂存目录: ${STAGE_DIR}${NC}"

    local main_scripts=(
        "wave-launcher.sh"
        "wave-app.sh"
        "wave-connect.sh"
        "wave-license.sh"
        "wave-installer.sh"
    )

    local count=0
    for script_name in "${main_scripts[@]}"; do
        local src="${SOURCE_DIR}/${script_name}"
        if [[ -f "$src" ]]; then
            local dst="${STAGE_DIR}/${script_name}"
            echo -e "  ${YELLOW}内联库: ${script_name}${NC}"

            # 查找该脚本引用了哪些 lib
            local libs_found
            libs_found=$(grep -oE 'lib/[a-zA-Z0-9_-]+\.sh' "$src" 2>/dev/null | sort -u | sed 's|lib/||')
            if [[ -n "$libs_found" ]]; then
                echo "    引用: $(echo "$libs_found" | tr '\n' ' ')"
            else
                echo "    无 lib 引用（纯脚本）"
            fi

            _inline_script_libs "$src" "$dst"
            count=$((count + 1))
        fi
    done

    echo -e "  ${GREEN}✓ 已处理 ${count} 个脚本${NC}"

    # 复制其余需要编译的 .sh 脚本（如果有）
    for script in "${SOURCE_DIR}"/*.sh; do
        local sname
        sname="$(basename "$script")"
        # 跳过编译/打包/测试脚本，以及已内联的主脚本
        case "$sname" in
            compile.sh|package-rpm.sh|test-rpm-build.sh|verify-fix.sh) continue ;;
        esac
        if [[ ! -f "${STAGE_DIR}/${sname}" ]]; then
            cp "$script" "${STAGE_DIR}/${sname}"
            chmod +x "${STAGE_DIR}/${sname}"
        fi
    done
}

# 步骤 3: 编译 Python 脚本
echo -e "${BLUE}[3/7] 编译 Python 脚本...${NC}"
PYTHON_SCRIPTS=($(find "$SOURCE_DIR" -maxdepth 1 -type f -name "*.py" | sort))

if [ ${#PYTHON_SCRIPTS[@]} -eq 0 ]; then
    echo -e "${YELLOW}未找到 Python 脚本${NC}"
else
    echo "找到 ${#PYTHON_SCRIPTS[@]} 个 Python 脚本:"
    for script in "${PYTHON_SCRIPTS[@]}"; do
        echo "  - $(basename "$script")"
    done
    echo ""

    for script in "${PYTHON_SCRIPTS[@]}"; do
        script_name=$(basename "$script")
        script_basename="${script_name%.py}"
        
        echo "编译: $script_name"
        
        if [ "$PYINSTALLER_AVAILABLE" = true ]; then
            echo "  使用 PyInstaller 编译..."
            
            # 清理
            cd "$SOURCE_DIR"
            rm -rf ".pyinstaller_build/${script_basename}" 2>/dev/null || true
            rm -f "${script_basename}" 2>/dev/null || true
            rm -f "${script_basename}.spec" 2>/dev/null || true
            
            # 编译
            if python3 -m PyInstaller --onefile --name="$script_basename" --distpath="$BUILD_DIR" --workpath="$BUILD_DIR/.pyinstaller" --noconfirm --clean "$script" 2>/dev/null; then
                echo -e "  ${GREEN}✓ PyInstaller 编译成功${NC}"
            else
                echo -e "  ${RED}✗ PyInstaller 编译失败${NC}"
                # 使用字节码
                python3 -m py_compile "$script"
                pyc_file=$(find "__pycache__" -name "${script_basename}*.cpython*.pyc" 2>/dev/null | head -1)
                if [ -n "$pyc_file" ] && [ -f "$pyc_file" ]; then
                    cp "$pyc_file" "${BUILD_DIR}/${script_basename}.pyc"
                    echo -e "  ${YELLOW}⚠ 已生成字节码${NC}"
                fi
            fi
            
            # 清理
            rm -rf ".pyinstaller_build/${script_basename}" 2>/dev/null || true
            rm -f "${script_basename}" 2>/dev/null || true
            rm -f "${script_basename}.spec" 2>/dev/null || true
        else
            echo "  使用字节码编译..."
            python3 -m py_compile "$script"
            pyc_file=$(find "__pycache__" -name "${script_basename}*.cpython*.pyc" 2>/dev/null | head -1)
            if [ -n "$pyc_file" ] && [ -f "$pyc_file" ]; then
                cp "$pyc_file" "${BUILD_DIR}/${script_name}.pyc"
                echo -e "  ${GREEN}✓ 字节码编译成功${NC}"
            fi
        fi
        
        echo ""
    done
fi

# 步骤 4: 内联共享库到主脚本
# 将 lib/*.sh 的内容直接嵌入各主脚本，替换 source 语句，
# 编译后的二进制将不再依赖 lib/ 目录，防止源码泄露。
echo -e "${BLUE}[4/7] 内联共享库到主脚本...${NC}"

# 检查 lib/ 目录是否存在
if [ -d "${SOURCE_DIR}/lib" ]; then
    echo "找到共享库目录: lib/"
    ls "${SOURCE_DIR}/lib"/*.sh 2>/dev/null | while read lib; do
        echo "  - $(basename "$lib")"
    done
    echo ""

    # 创建内联暂存脚本
    create_staged_scripts

    echo -e "${GREEN}✓ 共享库内联完成${NC}"
    echo ""
else
    echo -e "${YELLOW}未找到 lib/ 目录，跳过内联步骤${NC}"
    # 无 lib 目录时，暂存目录直接指向源目录
    STAGE_DIR="$SOURCE_DIR"
    echo ""
fi

# 步骤 5: 编译 Bash 脚本（从暂存目录）
echo -e "${BLUE}[5/7] 编译 Bash 脚本...${NC}"

# 从暂存目录查找脚本（已内联 lib 的版本）
BASH_SCRIPTS=($(find "$STAGE_DIR" -maxdepth 1 -type f -name "*.sh" | sort))

# 过滤
FILTERED_SCRIPTS=()
for script in "${BASH_SCRIPTS[@]}"; do
    script_name=$(basename "$script")
    if [ "$script_name" != "compile.sh" ] && [ "$script_name" != "package-rpm.sh" ] && [ "$script_name" != "test-rpm-build.sh" ] && [ "$script_name" != "verify-fix.sh" ] && [ -s "$script" ]; then
        FILTERED_SCRIPTS+=("$script")
    fi
done

if [ ${#FILTERED_SCRIPTS[@]} -eq 0 ]; then
    echo -e "${YELLOW}未找到 Bash 脚本${NC}"
else
    echo "找到 ${#FILTERED_SCRIPTS[@]} 个 Bash 脚本:"
    for script in "${FILTERED_SCRIPTS[@]}"; do
        echo "  - $(basename "$script")"
    done
    echo ""

    for script in "${FILTERED_SCRIPTS[@]}"; do
        script_name=$(basename "$script")
        script_basename="${script_name%.sh}"

        echo "编译: $script_name"

        if [ "$SHC_AVAILABLE" = true ]; then
            echo "  使用 shc 编译（内联版本）..."
            cd "$STAGE_DIR"

            # 清理
            rm -f "${script_basename}" 2>/dev/null || true
            rm -f "${script_name}.x" 2>/dev/null || true
            rm -f "${script_name}.x.c" 2>/dev/null || true

            # 编译（从暂存目录的内联脚本）
            if shc -r -f "$script" 2>/dev/null; then
                if [ -f "${script_name}.x" ]; then
                    cp "${script_name}.x" "${BUILD_DIR}/${script_basename}"
                    chmod +x "${BUILD_DIR}/${script_basename}"
                    rm -f "${script_name}.x.c" 2>/dev/null || true
                    rm -f "${script_name}.x" 2>/dev/null || true
                    echo -e "  ${GREEN}✓ shc 编译成功${NC}"
                else
                    echo -e "  ${RED}✗ shc 编译失败${NC}"
                    cp "$script" "${BUILD_DIR}/"
                    chmod 500 "${BUILD_DIR}/${script_name}"
                fi
            else
                echo -e "  ${YELLOW}⚠ shc 编译失败，使用内联源码${NC}"
                cp "$script" "${BUILD_DIR}/"
                chmod 500 "${BUILD_DIR}/${script_name}"
            fi
        else
            echo -e "  ${YELLOW}⚠ shc 未安装，使用内联源码${NC}"
            cp "$script" "${BUILD_DIR}/"
            chmod 500 "${BUILD_DIR}/${script_name}"
        fi

        echo ""
    done
fi

# 清理暂存目录
if [ -n "${STAGE_DIR:-}" ] && [ "$STAGE_DIR" != "$SOURCE_DIR" ] && [ -d "$STAGE_DIR" ]; then
    rm -rf "$STAGE_DIR"
    echo -e "${GREEN}✓ 已清理内联暂存目录${NC}"
    echo ""
fi

# 步骤 6: 复制其他文件
echo -e "${BLUE}[6/7] 复制其他必要文件...${NC}"

if [ -f "${SOURCE_DIR}/wave.conf" ]; then
    cp "${SOURCE_DIR}/wave.conf" "${BUILD_DIR}/"
    echo -e "${GREEN}✓ 已复制: wave.conf${NC}"
fi

if [ -f "${SOURCE_DIR}/WaveVM.xml" ]; then
    cp "${SOURCE_DIR}/WaveVM.xml" "${BUILD_DIR}/"
    echo -e "${GREEN}✓ 已复制: WaveVM.xml${NC}"
fi

if [ -d "${SOURCE_DIR}/apps" ]; then
    cp -r "${SOURCE_DIR}/apps" "${BUILD_DIR}/"
    echo -e "${GREEN}✓ 已复制: apps/ 目录${NC}"
fi

if [ -d "${SOURCE_DIR}/bin" ]; then
    cp -r "${SOURCE_DIR}/bin" "${BUILD_DIR}/"
    echo -e "${GREEN}✓ 已复制: bin/ 目录${NC}"
fi

# 注意: lib/ 目录不再复制到构建输出
# 共享库已在步骤 4 中内联到各主脚本，编译后的二进制是自包含的
# 这防止了 License HMAC 密钥和反盗版逻辑等敏感源码被暴露
echo -e "${GREEN}✓ lib/ 已内联，不输出到构建目录（源码保护）${NC}"

# 复制 etc/ 配置文件目录 (hygon-cpu-list.conf, wave-license.service)
if [ -d "${SOURCE_DIR}/etc" ]; then
    cp -r "${SOURCE_DIR}/etc" "${BUILD_DIR}/"
    echo -e "${GREEN}✓ 已复制: etc/ 目录 ($(ls "${SOURCE_DIR}/etc" 2>/dev/null | wc -l) 个配置文件)${NC}"
fi

# 注意: wave-license.sh 和 wave-installer.sh 不再单独复制
# 它们已通过步骤 5 的 shc 编译为二进制文件，无需再复制源码

echo ""

# 创建安装脚本
cat > "${BUILD_DIR}/install.sh" << 'EOF'
#!/bin/bash
if [ "$(whoami)" != "root" ]; then
    echo "需要 root 权限"
    exit 1
fi
TARGET="${WAVE_DIR:-/opt/wave}"
mkdir -p "$TARGET"
cp -r "$(dirname "$0")"/* "$TARGET/"
chmod +x "$TARGET"/* "$TARGET/bin/"* 2>/dev/null
echo "安装完成: $TARGET"
EOF
chmod +x "${BUILD_DIR}/install.sh"
echo -e "${GREEN}✓ 已创建安装脚本${NC}"

# 创建 README
cat > "${BUILD_DIR}/README.md" << 'EOF'
# 工作区编译版本

编译日期: 2026-04-25

安装方法:
  sudo ./install.sh

安全性: 源代码不可读
EOF

# 清理
rm -rf "$SOURCE_DIR/__pycache__" 2>/dev/null || true

# ============================================================================
# 步骤 7: 构建 FreeRDP3 并提取到构建目录
# FreeRDP3 将被打包进 wave RPM，不作为独立包
# ============================================================================
echo ""
echo -e "${BLUE}[7/7] 构建 FreeRDP3...${NC}"

FREERDP3_DIR="${BUILD_DIR}/freerdp3"

if [ -d "$FREERDP3_DIR" ] && [ -f "${FREERDP3_DIR}/bin/wave-rdp" ]; then
    echo -e "${GREEN}✓ FreeRDP3 已存在于构建目录${NC}"
else
    FREERDP3_RPM=""
    # 查找已有的 freerdp3 RPM
    if [ -d "${SOURCE_DIR}/rpmbuild/RPMS" ]; then
        FREERDP3_RPM=$(find "${SOURCE_DIR}/rpmbuild/RPMS" -name "freerdp3-*.rpm" -type f 2>/dev/null | head -1)
    fi

    if [ -z "$FREERDP3_RPM" ] && [ -f "${SOURCE_DIR}/build_freerdp3_rpm.sh" ]; then
        echo -e "${YELLOW}构建 FreeRDP3 RPM（需要 root 权限，耗时约 10-30 分钟）...${NC}"
        if [ "$(id -u)" -ne 0 ]; then
            sudo bash "${SOURCE_DIR}/build_freerdp3_rpm.sh"
        else
            bash "${SOURCE_DIR}/build_freerdp3_rpm.sh"
        fi
        FREERDP3_RPM=$(find "${SOURCE_DIR}/rpmbuild/RPMS" -name "freerdp3-*.rpm" -type f 2>/dev/null | head -1)
    fi

    if [ -n "$FREERDP3_RPM" ]; then
        echo -e "${GREEN}✓ FreeRDP3 RPM: $(basename "$FREERDP3_RPM")${NC}"
        echo "提取 FreeRDP3 文件到构建目录..."

        # 清理旧的
        rm -rf "$FREERDP3_DIR"
        mkdir -p "${FREERDP3_DIR}/bin" "${FREERDP3_DIR}/lib"

        # 用 rpm2cpio 解压 RPM，提取到临时目录
        FREERDP3_TMP="$(mktemp -d)"
        cd "$FREERDP3_TMP"
        rpm2cpio "$FREERDP3_RPM" | cpio -idm 2>/dev/null

        # 复制二进制文件（重命名为 wave-rdp）
        if [ -f "${FREERDP3_TMP}/usr/bin/xfreerdp3" ]; then
            cp "${FREERDP3_TMP}/usr/bin/xfreerdp3" "${FREERDP3_DIR}/bin/wave-rdp"
            chmod 755 "${FREERDP3_DIR}/bin/wave-rdp"
            echo -e "  ${GREEN}✓ wave-rdp${NC}"
        fi

        # 复制共享库 (.so.*)
        if [ -d "${FREERDP3_TMP}/usr/lib64" ]; then
            cp -a "${FREERDP3_TMP}/usr/lib64"/lib*.so.* "${FREERDP3_DIR}/lib/" 2>/dev/null || true
            # 复制 FreeRDP3 插件目录
            if [ -d "${FREERDP3_TMP}/usr/lib64/freerdp3" ]; then
                cp -a "${FREERDP3_TMP}/usr/lib64/freerdp3" "${FREERDP3_DIR}/lib/"
            fi
        fi

        # 修补 RPATH，使其找到内嵌的库
        if command -v patchelf &>/dev/null && [ -f "${FREERDP3_DIR}/bin/wave-rdp" ]; then
            patchelf --set-rpath "\$ORIGIN/../lib" "${FREERDP3_DIR}/bin/wave-rdp" 2>/dev/null || true
        fi

        # 清理临时目录
        rm -rf "$FREERDP3_TMP"
        cd "$SOURCE_DIR"

        # 统计
        FREERDP3_BIN_SIZE=$(du -h "${FREERDP3_DIR}/bin/wave-rdp" 2>/dev/null | cut -f1)
        FREERDP3_LIB_COUNT=$(find "${FREERDP3_DIR}/lib" -name "*.so*" 2>/dev/null | wc -l)
        echo -e "  ${GREEN}✓ wave-rdp (${FREERDP3_BIN_SIZE}), ${FREERDP3_LIB_COUNT} 个共享库${NC}"
    else
        echo -e "${RED}✗ FreeRDP3 构建失败${NC}"
        echo -e "${YELLOW}可手动构建: sudo bash build_freerdp3_rpm.sh${NC}"
    fi
fi

echo ""
echo -e "${BLUE}=========================================${NC}"
echo -e "${BLUE}编译完成${NC}"
echo -e "${BLUE}=========================================${NC}"
echo ""
echo "构建目录: ${BUILD_DIR}"
echo ""

# 统计
echo -e "${YELLOW}编译统计:${NC}"
echo ""

if [ ${#PYTHON_SCRIPTS[@]} -gt 0 ]; then
    echo -e "${GREEN}Python 脚本: ${#PYTHON_SCRIPTS[@]} 个${NC}"
    if [ "$PYINSTALLER_AVAILABLE" = true ]; then
        echo "  方法: PyInstaller"
    else
        echo "  方法: 字节码"
    fi
fi

if [ ${#FILTERED_SCRIPTS[@]} -gt 0 ]; then
    echo -e "${GREEN}Bash 脚本: ${#FILTERED_SCRIPTS[@]} 个${NC}"
    if [ "$SHC_AVAILABLE" = true ]; then
        echo "  方法: shc (二进制)"
    else
        echo "  方法: 源码"
    fi
fi

echo ""
echo -e "${YELLOW}文件大小:${NC}"
echo ""

find "$BUILD_DIR" -name "wave-*" -type f | while read file; do
    if [ -x "$file" ]; then
        size=$(du -h "$file" | cut -f1)
        name=$(basename "$file")
        echo "  $name: $size"
    fi
done

echo ""
echo -e "${BLUE}下一步:${NC}"
echo ""
echo "1. 测试: cd ${BUILD_DIR} && ./wave-launcher help"
echo "2. 安装: cd ${BUILD_DIR} && sudo ./install.sh"
echo "3. 打包: ./package-rpm.sh (创建可通过 dnf 安装的 RPM 包)"
echo ""

echo -e "${BLUE}=========================================${NC}"
echo -e "${GREEN}编译完成！${NC}"
echo -e "${BLUE}=========================================${NC}"

# 询问是否立即打包成 RPM
if [ -f "${SOURCE_DIR}/package-rpm.sh" ]; then
    read -p "是否立即打包成 RPM 包? (y/N): " pack_now
    if [[ "$pack_now" =~ ^[Yy]$ ]]; then
        echo ""
        chmod +x "${SOURCE_DIR}/package-rpm.sh"
        "${SOURCE_DIR}/package-rpm.sh"
    fi
fi
