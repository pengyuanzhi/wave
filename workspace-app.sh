#!/bin/bash

# 工作区应用管理工具
# Workspace Application Management Tool

set -e

# 版本信息
VERSION="2.0.0"
PRODUCT_NAME="工作区应用管理工具"

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# 工作区根目录（固定路径，可通过环境变量 WORKSPACE_DIR 覆盖）
SCRIPT_DIR="${WORKSPACE_DIR:-/opt/workspace}"

# 检测实际用户（处理 sudo 情况）
# 优先级：SUDO_USER > pkexec 环境变量 > 登录用户
REAL_USER="${SUDO_USER:-${PKEXEC_UID:-}}"
if [ -z "$REAL_USER" ] || [ "$REAL_USER" = "root" ]; then
    # 尝试获取图形会话的登录用户
    REAL_USER="$(loginctl show-session $(loginctl | grep $(who | head -1 | awk '{print $2}') 2>/dev/null | awk '{print $1}') -p Name 2>/dev/null | cut -d= -f2)"
    [ -z "$REAL_USER" ] && REAL_USER="$(who | head -1 | awk '{print $1}')"
fi
[ -z "$REAL_USER" ] && REAL_USER="$(whoami)"
REAL_HOME="$(getent passwd "$REAL_USER" 2>/dev/null | cut -d: -f6)"
[ -z "$REAL_HOME" ] && REAL_HOME="/home/$REAL_USER"

# 始终使用当前工作目录
APPS_DIR="$SCRIPT_DIR/apps"
LAUNCHER_SCRIPT="$SCRIPT_DIR/bin/workspace-launcher"

# 加载共享库
LIB_DIR="$SCRIPT_DIR/lib"
if [ -f "$LIB_DIR/license.sh" ]; then
    source "$LIB_DIR/license.sh"
fi
if [ -f "$LIB_DIR/logger.sh" ]; then
    source "$LIB_DIR/logger.sh"
fi
if [ -f "$LIB_DIR/hardware.sh" ]; then
    source "$LIB_DIR/hardware.sh"
fi

# 确保 apps 目录存在
mkdir -p "$APPS_DIR"

# 应用信息变量
APP_NAME=""
APP_PATH=""
APP_ICON=""
APP_CATEGORY="Application"
WIN_DRIVES=""
APP_DESCRIPTION=""

# ============================================================================
# 通用辅助函数
# ============================================================================

# 显示帮助信息
show_help() {
    cat << EOF
${PRODUCT_NAME} v${VERSION}

用法:
    sudo $0 add <应用名>            添加新应用 (支持自定义配置)
    sudo $0 remove <应用名>         删除应用 (需要管理员权限)
    $0 list                         列出所有应用 (详细信息)
    $0 batch                        批量创建快捷方式
    $0 pin <应用名>                 将应用固定到任务栏
    $0 help                         显示此帮助信息

示例:
    $0 add
    $0 add --name "测量工具" --path "C:\\App.exe"
    $0 remove lu-measurement
    $0 list
    $0 batch
    $0 pin lu-measurement

EOF
}

# 显示错误信息
show_error() {
    echo -e "${RED}错误: $1${NC}" >&2
    if declare -f log_error &>/dev/null; then
        log_error "app" "$1"
    fi
}

# 显示成功信息
show_success() {
    echo -e "${GREEN}✓ $1${NC}"
    if declare -f log_info &>/dev/null; then
        log_info "app" "$1"
    fi
}

# 显示提示信息
show_info() {
    echo -e "${BLUE}ℹ $1${NC}"
}

# 日志记录辅助
_log() {
    local level="$1"
    local msg="$2"
    if declare -f "log_${level}" &>/dev/null; then
        "log_${level}" "app" "$msg"
    fi
}

# 检测桌面环境
detect_desktop_env() {
    local de="${XDG_CURRENT_DESKTOP:-}"
    if [ -z "$de" ]; then
        de="${DESKTOP_SESSION:-}"
    fi
    echo "$de"
}

# 检查是否为 UKUI 桌面环境
is_ukui() {
    local de
    de="$(detect_desktop_env)"
    [[ "$de" =~ [Uu][Kk][Uu][Ii] ]]
}

# 获取应用的 app_dir 变量 (给定应用名)
_get_app_dir() {
    echo "${APPS_DIR}/${1}"
}

# 从 info 文件读取应用信息到关联变量
# 参数: $1=应用名
# 设置: _APP_PATH, _APP_DESCRIPTION, _APP_ICON, _APP_DRIVES, _APP_CATEGORY
_read_app_info() {
    local app_name="$1"
    local info_file="$(_get_app_dir "$app_name")/info"
    _APP_PATH=""
    _APP_DESCRIPTION=""
    _APP_ICON=""
    _APP_DRIVES=""
    _APP_CATEGORY="Application"

    if [ ! -f "$info_file" ]; then
        return 1
    fi

    _APP_PATH="$(grep '^WIN_EXECUTABLE=' "$info_file" 2>/dev/null | cut -d'"' -f2)"
    _APP_DESCRIPTION="$(grep '^APP_DESCRIPTION=' "$info_file" 2>/dev/null | cut -d'"' -f2)"
    _APP_DRIVES="$(grep '^WIN_DRIVES=' "$info_file" 2>/dev/null | cut -d'"' -f2)"
    _APP_CATEGORY="$(grep '^APP_CATEGORY=' "$info_file" 2>/dev/null | cut -d'"' -f2)"
    [ -z "$_APP_CATEGORY" ] && _APP_CATEGORY="Application"

    # 检查图标
    local app_dir="$(_get_app_dir "$app_name")"
    if [ -f "${app_dir}/icon.svg" ]; then
        _APP_ICON="${app_dir}/icon.svg"
    elif [ -f "${app_dir}/icon.png" ]; then
        _APP_ICON="${app_dir}/icon.png"
    fi

    return 0
}

# 确定图标路径 (给定应用名)
_resolve_icon() {
    local app_name="$1"
    local app_dir="$(_get_app_dir "$app_name")"
    local icon_path="${app_dir}/icon.svg"
    local default_icon="/usr/share/pixmaps/default-app-icon.svg"

    if [ -f "$icon_path" ]; then
        echo "$icon_path"
    elif [ -f "${app_dir}/icon.png" ]; then
        echo "${app_dir}/icon.png"
    else
        # 确保默认图标存在
        _ensure_default_icon
        echo "$default_icon"
    fi
}

# 确保默认应用图标存在
_ensure_default_icon() {
    local default_icon="/usr/share/pixmaps/default-app-icon.svg"
    if [ ! -f "$default_icon" ]; then
        mkdir -p "/usr/share/pixmaps" 2>/dev/null || true
        cat > "$default_icon" << 'DEFAULT_ICON_EOF'
<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" width="48" height="48">
  <defs>
    <linearGradient id="appGradient" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" style="stop-color:#4a90e2;stop-opacity:1" />
      <stop offset="100%" style="stop-color:#0056b3;stop-opacity:1" />
    </linearGradient>
  </defs>
  <rect width="48" height="48" rx="10" fill="url(#appGradient)"/>
  <text x="50%" y="50%" text-anchor="middle" dy=".3em" fill="white" font-size="24" font-family="Arial, sans-serif" font-weight="bold">
    A
  </text>
</svg>
DEFAULT_ICON_EOF
    fi
}

# 构建 Exec 行 (带 License 绑定)
# 参数: $1=应用名
_build_exec_line() {
    local app_name="$1"
    # SC-003: 在 Exec 行中包装 License 检查
    # 如果 license_check 可用，则先验证 License
    if declare -f license_check &>/dev/null; then
        echo "/bin/bash -c '${LAUNCHER_SCRIPT} --check-license && exec ${LAUNCHER_SCRIPT} ${app_name}'"
    else
        echo "${LAUNCHER_SCRIPT} ${app_name}"
    fi
}

# 检查桌面快捷方式是否存在
_has_desktop_shortcut() {
    local app_name="$1"
    local desktop_dir="${REAL_HOME}/Desktop"
    [ ! -d "$desktop_dir" ] && desktop_dir="${REAL_HOME}/桌面"
    [ -f "${desktop_dir}/workspace-${app_name}.desktop" ]
}

# 检查系统菜单项是否存在
_has_menu_entry() {
    local app_name="$1"
    [ -f "/usr/share/applications/workspace-${app_name}.desktop" ]
}

# 检查任务栏固定是否存在
_has_taskbar_pin() {
    local app_name="$1"
    if is_ukui; then
        [ -f "${REAL_HOME}/.config/ukui/panel/workspace-${app_name}.desktop" ]
    else
        return 1
    fi
}

# ============================================================================
# SC-001: 增强应用列表
# ============================================================================

list_apps() {
    local use_zenity=false
    if command -v zenity &>/dev/null; then
        use_zenity=true
    fi

    echo -e "${BLUE}=== 已安装的应用 ===${NC}"
    echo ""

    local count=0
    local zenity_data=()

    for app_dir in "${APPS_DIR}"/*/; do
        if [ -d "$app_dir" ]; then
            local app_name
            app_name="$(basename "$app_dir")"
            local info_file="${app_dir}/info"

            if [ -f "$info_file" ]; then
                count=$((count + 1))

                # 读取应用信息
                _read_app_info "$app_name"

                # 检查图标状态
                local icon_status="无图标"
                if [ -n "$_APP_ICON" ] && [ -f "$_APP_ICON" ]; then
                    icon_status="有图标"
                fi

                # 检查快捷方式状态
                local shortcut_parts=()
                if _has_desktop_shortcut "$app_name"; then
                    shortcut_parts+=("桌面")
                fi
                if _has_menu_entry "$app_name"; then
                    shortcut_parts+=("菜单")
                fi
                if _has_taskbar_pin "$app_name"; then
                    shortcut_parts+=("任务栏")
                fi
                local shortcut_status="无"
                if [ ${#shortcut_parts[@]} -gt 0 ]; then
                    shortcut_status="$(IFS=','; echo "${shortcut_parts[*]}")"
                fi

                # 终端显示
                echo -e "${GREEN}${count}. ${app_name}${NC}"
                echo -e "   路径: ${_APP_PATH}"
                echo -e "   描述: ${_APP_DESCRIPTION:-无}"
                echo -e "   分类: ${_APP_CATEGORY}"
                echo -e "   图标: ${icon_status}"
                echo -e "   快捷方式: ${shortcut_status}"
                echo ""

                # zenity 数据收集
                if $use_zenity; then
                    zenity_data+=("FALSE" "$app_name" "$_APP_PATH" "$icon_status" "$shortcut_status")
                fi
            fi
        fi
    done

    if [ "$count" -eq 0 ]; then
        echo -e "${YELLOW}未找到已安装的应用${NC}"
    fi

    echo -e "${BLUE}总计: ${count} 个应用${NC}"

    # SC-001: zenity 图形列表显示
    if $use_zenity && [ "$count" -gt 0 ]; then
        echo ""
        read -p "是否以图形界面查看应用列表? [Y/n]: " confirm
        if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
            zenity --title="已安装的应用 (${count} 个)" \
                --list --width=800 --height=500 \
                --text="工作区应用列表" \
                --column="选择" --column="应用名称" --column="路径" --column="图标" --column="快捷方式" \
                "${zenity_data[@]}" 2>/dev/null || true
        fi
    fi
}

# ============================================================================
# SC-002: 批量创建快捷方式
# ============================================================================

batch_create_shortcuts() {
    echo -e "${BLUE}=== 批量创建快捷方式 ===${NC}"
    echo ""

    # 收集所有已注册应用
    local apps=()
    for app_dir in "${APPS_DIR}"/*/; do
        if [ -d "$app_dir" ]; then
            local app_name
            app_name="$(basename "$app_dir")"
            if [ -f "${app_dir}/info" ]; then
                apps+=("$app_name")
            fi
        fi
    done

    if [ ${#apps[@]} -eq 0 ]; then
        show_error "没有已注册的应用"
        return 1
    fi

    # 检查 zenity 是否可用
    if ! command -v zenity &>/dev/null; then
        show_error "批量操作需要 zenity，请先安装 zenity"
        return 1
    fi

    # 构建 zenity checklist 数据
    local zenity_data=()
    for app_name in "${apps[@]}"; do
        _read_app_info "$app_name"
        zenity_data+=("FALSE" "$app_name" "${_APP_PATH}" "${_APP_DESCRIPTION:-}")
    done

    # 显示选择对话框
    local selected
    selected="$(zenity --title="批量创建快捷方式" \
        --list --checklist --multiple \
        --width=700 --height=500 \
        --text="选择需要创建快捷方式的应用:" \
        --column="选择" --column="应用名称" --column="路径" --column="描述" \
        "${zenity_data[@]}" 2>/dev/null)" || {
        show_info "操作已取消"
        return 0
    }

    if [ -z "$selected" ]; then
        show_info "未选择任何应用"
        return 0
    fi

    # zenity 多选结果以 "|" 分隔
    IFS='|' read -ra selected_apps <<< "$selected"

    echo ""
    echo -e "${BLUE}已选择 ${#selected_apps[@]} 个应用:${NC}"
    for a in "${selected_apps[@]}"; do
        echo "  - $a"
    done
    echo ""

    # 询问快捷方式类型
    local create_desktop="n"
    local create_menu="n"
    local create_pin="n"

    read -p "创建桌面快捷方式? [Y/n]: " confirm
    [ "$confirm" != "n" ] && [ "$confirm" != "N" ] && create_desktop="y"

    read -p "创建系统菜单项? [Y/n]: " confirm
    [ "$confirm" != "n" ] && [ "$confirm" != "N" ] && create_menu="y"

    read -p "固定到任务栏? [y/N]: " confirm
    [ "$confirm" = "y" ] || [ "$confirm" = "Y" ] && create_pin="y"

    echo ""
    echo -e "${BLUE}开始批量创建...${NC}"

    local success=0
    local fail=0

    for app_name in "${selected_apps[@]}"; do
        echo ""
        echo -e "${YELLOW}处理: ${app_name}${NC}"

        # 设置全局变量供 create_desktop_shortcut / create_menu_entry 使用
        APP_NAME="$app_name"
        _read_app_info "$app_name"
        APP_DESCRIPTION="$_APP_DESCRIPTION"
        APP_CATEGORY="$_APP_CATEGORY"
        local app_dir="$(_get_app_dir "$app_name")"

        if [ "$create_desktop" = "y" ]; then
            if create_desktop_shortcut; then
                success=$((success + 1))
            else
                fail=$((fail + 1))
            fi
        fi

        if [ "$create_menu" = "y" ]; then
            if create_menu_entry; then
                success=$((success + 1))
            else
                fail=$((fail + 1))
            fi
        fi

        if [ "$create_pin" = "y" ]; then
            if pin_to_taskbar "$app_name"; then
                success=$((success + 1))
            else
                fail=$((fail + 1))
            fi
        fi
    done

    echo ""
    echo -e "${BLUE}=== 批量操作完成 ===${NC}"
    echo -e "成功: ${GREEN}${success}${NC}  失败: ${RED}${fail}${NC}"

    _log "info" "批量创建快捷方式完成: 成功 ${success}, 失败 ${fail}"
}

# ============================================================================
# SC-003 & 原有: 删除应用
# ============================================================================

remove_app() {
    local app_name="$1"

    if [ -z "$app_name" ]; then
        show_error "请指定要删除的应用名称"
    fi

    local app_dir="${APPS_DIR}/${app_name}"

    # 检查应用是否存在
    if [ ! -d "$app_dir" ]; then
        show_error "应用 '${app_name}' 不存在"
    fi

    echo -e "${YELLOW}删除应用: ${app_name}${NC}"
    echo ""

    # 删除应用目录
    read -p "确认删除应用目录 '${app_dir}'? [Y/n]: " confirm
    if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
        rm -rf "$app_dir"
        show_success "已删除应用目录"
    fi

    # 删除桌面快捷方式
    local desktop_file="${REAL_HOME}/Desktop/workspace-${app_name}.desktop"
    if [ ! -f "$desktop_file" ]; then
        desktop_file="${REAL_HOME}/桌面/workspace-${app_name}.desktop"
    fi
    if [ -f "$desktop_file" ]; then
        read -p "确认删除桌面快捷方式? [Y/n]: " confirm
        if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
            rm -f "$desktop_file"
            show_success "已删除桌面快捷方式"
        fi
    fi

    # 删除系统菜单项
    local menu_file="/usr/share/applications/workspace-${app_name}.desktop"
    if [ -f "$menu_file" ]; then
        read -p "确认删除系统菜单项? [Y/n]: " confirm
        if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
            rm -f "$menu_file"
            show_success "已删除系统菜单项"
        fi
    fi

    # 删除任务栏固定
    if is_ukui; then
        local pin_file="${REAL_HOME}/.config/ukui/panel/workspace-${app_name}.desktop"
        if [ -f "$pin_file" ]; then
            rm -f "$pin_file" 2>/dev/null
            show_success "已移除任务栏固定"
        fi
    fi

    echo ""
    show_success "应用 '${app_name}' 已删除"
    _log "info" "应用已删除: ${app_name}"
}

# ============================================================================
# SC-004: 增强的添加应用流程
# ============================================================================

add_app() {
    echo -e "${BLUE}=== 添加新应用 ===${NC}"
    echo ""

    # 输入应用路径
    while [ -z "$APP_PATH" ]; do
        echo -n "请输入 Windows 应用完整路径 (例如: C:\\Program Files\\App.exe): "
        read -r APP_PATH

        # 验证路径格式
        if [[ ! "$APP_PATH" =~ ^[A-Za-z]:\\ ]]; then
            echo -e "${RED}错误: 路径格式不正确，应该是 Windows 路径格式 (例如: C:\\Program Files\\App.exe)${NC}"
            APP_PATH=""
        fi
    done

    # 从路径中提取应用名称（支持 Windows 路径）
    local auto_name="${APP_PATH##*[/\\]}"  # 提取最后一个路径组件
    auto_name="${auto_name%.exe}"  # 移除 .exe 后缀
    auto_name="${auto_name%.EXE}"  # 移除 .EXE 后缀

    # SC-004: 自定义应用名称 (默认从路径提取)
    echo ""
    show_info "自动生成的应用名称: ${auto_name}"
    echo -n "请输入应用名称 (回车使用默认): "
    read -r APP_NAME
    [ -z "$APP_NAME" ] && APP_NAME="$auto_name"

    # 检查应用是否已存在
    local app_dir="${APPS_DIR}/${APP_NAME}"
    if [ -d "$app_dir" ]; then
        show_error "应用 '${APP_NAME}' 已存在"
    fi

    # SC-004: 自定义应用描述
    echo ""
    echo -n "请输入应用描述 (可选，按回车跳过): "
    read -r APP_DESCRIPTION

    # SC-004: 自定义分类/组
    echo ""
    show_info "应用分类选项:"
    echo "  1) Application     (通用应用, 默认)"
    echo "  2) Office          (办公软件)"
    echo "  3) Development     (开发工具)"
    echo "  4) Graphics        (图形设计)"
    echo "  5) Network         (网络工具)"
    echo "  6) Education       (教育软件)"
    echo "  7) Utility         (系统工具)"
    echo "  8) 自定义分类"
    echo ""
    echo -n "请选择分类 (1-8, 回车使用默认): "
    read -r category_choice

    case "$category_choice" in
        1|"") APP_CATEGORY="Application" ;;
        2) APP_CATEGORY="Office" ;;
        3) APP_CATEGORY="Development" ;;
        4) APP_CATEGORY="Graphics" ;;
        5) APP_CATEGORY="Network" ;;
        6) APP_CATEGORY="Education" ;;
        7) APP_CATEGORY="Utility" ;;
        8)
            echo -n "请输入自定义分类: "
            read -r APP_CATEGORY
            [ -z "$APP_CATEGORY" ] && APP_CATEGORY="Application"
            ;;
        *) APP_CATEGORY="Application" ;;
    esac

    # 输入驱动映射
    echo ""
    show_info "配置驱动映射 (将 Linux 目录映射到 Windows)"
    echo "格式: 共享名:路径"
    echo "示例: LUData:/tmp/"
    echo ""
    read -p "是否需要配置驱动映射? [Y/n]: " confirm

    if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
        local drives=""
        local more_drives="y"

        while [ "$more_drives" = "y" ] || [ "$more_drives" = "Y" ]; do
            echo -n "请输入驱动映射 (共享名:路径): "
            read -r drive_config

            if [ -n "$drive_config" ]; then
                # 验证格式
                if [[ "$drive_config" =~ ^[^:]+:.+$ ]]; then
                    if [ -z "$drives" ]; then
                        drives="$drive_config"
                    else
                        drives="${drives},${drive_config}"
                    fi

                    # 检查路径是否存在
                    local drive_path
                    drive_path="$(echo "$drive_config" | cut -d':' -f2-)"
                    if [ ! -d "$drive_path" ]; then
                        echo -e "${YELLOW}警告: 路径 '${drive_path}' 不存在${NC}"
                    fi
                else
                    echo -e "${RED}错误: 格式不正确，应为 '共享名:路径'${NC}"
                fi
            fi

            read -p "继续添加驱动映射? [Y/n]: " more_drives
        done

        WIN_DRIVES="$drives"
    fi

    # SC-004: 自定义图标选择 (支持文件选择器)
    echo ""
    read -p "是否需要指定应用图标? [Y/n]: " confirm
    if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
        # 尝试使用 zenity 文件选择器
        if command -v zenity &>/dev/null; then
            echo -n "按回车打开文件选择器，或直接输入图标路径: "
            read -r icon_input
            if [ -z "$icon_input" ]; then
                APP_ICON="$(zenity --title="选择应用图标" \
                    --file-selection \
                    --file-filter='图标文件 | *.png *.svg *.xpm *.ico' \
                    --file-filter='所有文件 | *' \
                    2>/dev/null)" || APP_ICON=""
            else
                APP_ICON="$icon_input"
            fi
        else
            echo -n "请输入图标文件路径 (PNG/SVG): "
            read -r APP_ICON
        fi
    fi

    # 确认信息
    echo ""
    echo -e "${BLUE}=== 应用信息确认 ===${NC}"
    echo "应用名称: ${APP_NAME}"
    echo "应用路径: ${APP_PATH}"
    echo "应用分类: ${APP_CATEGORY}"
    if [ -n "$APP_DESCRIPTION" ]; then
        echo "应用描述: ${APP_DESCRIPTION}"
    fi
    if [ -n "$WIN_DRIVES" ]; then
        echo "驱动映射: ${WIN_DRIVES}"
    fi
    if [ -n "$APP_ICON" ]; then
        echo "图标路径: ${APP_ICON}"
    fi
    echo ""

    read -p "确认创建应用? (Y/n): " confirm
    if [ "$confirm" = "n" ] || [ "$confirm" = "N" ]; then
        echo "操作已取消"
        exit 0
    fi

    # 创建应用目录
    mkdir -p "$app_dir"
    # 设置正确的权限（归属为实际用户）
    if [ "$(whoami)" = "root" ] && [ -n "$REAL_USER" ]; then
        chown -R "$REAL_USER:$REAL_USER" "$app_dir" 2>/dev/null || true
    fi
    show_success "已创建应用目录: ${app_dir}"

    # 生成配置文件
    cat > "${app_dir}/info" << EOF
# 应用配置文件
# 自动生成于 $(date '+%Y-%m-%d %H:%M:%S')

# Windows 应用路径
WIN_EXECUTABLE="${APP_PATH}"

EOF

    if [ -n "$WIN_DRIVES" ]; then
        cat >> "${app_dir}/info" << EOF
# 驱动映射配置
# 格式: WIN_DRIVES="共享名1:路径1,共享名2:路径2"
WIN_DRIVES="${WIN_DRIVES}"

EOF
    fi

    if [ -n "$APP_DESCRIPTION" ]; then
        cat >> "${app_dir}/info" << EOF
# 应用描述
APP_DESCRIPTION="${APP_DESCRIPTION}"

EOF
    fi

    # SC-004: 保存分类信息
    cat >> "${app_dir}/info" << EOF
# 应用分类
APP_CATEGORY="${APP_CATEGORY}"

EOF

    show_success "已生成配置文件: ${app_dir}/info"

    # 复制图标文件（如果指定）
    if [ -n "$APP_ICON" ]; then
        if [ -f "$APP_ICON" ]; then
            # 根据文件扩展名决定目标文件名
            local icon_ext="${APP_ICON##*.}"
            cp "$APP_ICON" "${app_dir}/icon.${icon_ext}"
            show_success "已复制图标文件"
        else
            echo -e "${YELLOW}警告: 图标文件 '${APP_ICON}' 不存在，将使用默认图标${NC}"
        fi
    fi

    # 询问是否创建桌面快捷方式
    echo ""
    read -p "是否创建桌面快捷方式? (Y/n): " confirm
    if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
        create_desktop_shortcut
    fi

    # 询问是否创建系统菜单项
    read -p "是否创建系统菜单项? (Y/n): " confirm
    if [ "$confirm" != "n" ] && [ "$confirm" != "N" ]; then
        create_menu_entry
    fi

    # SC-005: 询问是否固定到任务栏
    read -p "是否固定到任务栏? (y/N): " confirm
    if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
        pin_to_taskbar "$APP_NAME"
    fi

    echo ""
    show_success "应用 '${APP_NAME}' 添加成功！"
    echo ""
    echo "应用目录: ${app_dir}"
    echo "配置文件: ${app_dir}/info"
    echo "启动命令: ${LAUNCHER_SCRIPT} ${APP_NAME}"
    echo ""
    show_info "您现在可以使用以下命令启动应用:"
    echo "  ${LAUNCHER_SCRIPT} ${APP_NAME}"

    _log "info" "应用添加成功: ${APP_NAME}"
}

# ============================================================================
# SC-003: 创建桌面快捷方式 (带 License 绑定)
# ============================================================================

create_desktop_shortcut() {
    # 使用实际用户（处理 sudo 情况）
    local desktop_user="$REAL_USER"
    local desktop_home="$REAL_HOME"

    # 如果获取失败，使用当前的 HOME
    if [ -z "$desktop_home" ]; then
        desktop_home="$HOME"
    fi

    show_info "桌面用户: ${desktop_user}"
    show_info "桌面用户目录: ${desktop_home}"
    show_info "启动器路径: ${LAUNCHER_SCRIPT}"

    local desktop_dir="${desktop_home}/Desktop"

    # 如果 Desktop 目录不存在，使用中文桌面目录
    if [ ! -d "$desktop_dir" ]; then
        desktop_dir="${desktop_home}/桌面"
    fi

    # 确保桌面目录存在
    if [ ! -d "$desktop_dir" ]; then
        mkdir -p "$desktop_dir"
        chown "$REAL_USER:$REAL_USER" "$desktop_dir" 2>/dev/null || true
    fi

    # 确保默认图标存在
    _ensure_default_icon

    local desktop_file="${desktop_dir}/workspace-${APP_NAME}.desktop"

    # 确定图标路径
    local icon_path
    icon_path="$(_resolve_icon "$APP_NAME")"

    # SC-003: 构建 Exec 行 (带 License 检查)
    local exec_line
    exec_line="$(_build_exec_line "$APP_NAME")"

    # 读取分类信息
    _read_app_info "$APP_NAME"
    local category="${_APP_CATEGORY:-Application}"

    cat > "$desktop_file" << EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=${APP_NAME}
Comment=${APP_DESCRIPTION:-Workspace Application}
Exec=${exec_line}
Icon=${icon_path}
Terminal=false
Path=${SCRIPT_DIR}
Categories=${category};
EOF

    chmod 644 "$desktop_file"
    # 修正文件归属为实际用户
    chown "$REAL_USER:$REAL_USER" "$desktop_file" 2>/dev/null || true
    show_success "已创建桌面快捷方式: ${desktop_file}"
    _log "info" "已创建桌面快捷方式: ${APP_NAME}"
}

# ============================================================================
# SC-003: 创建系统菜单项 (带 License 绑定)
# ============================================================================

create_menu_entry() {
    local menu_dir="/usr/share/applications"

    # 检查是否需要管理员权限
    if [ ! -w "$menu_dir" ]; then
        show_info "需要管理员权限来创建系统菜单项，跳过"
        return 0
    fi

    mkdir -p "$menu_dir"

    # 确保默认图标存在
    _ensure_default_icon

    local menu_file="${menu_dir}/workspace-${APP_NAME}.desktop"

    # 确定图标路径
    local icon_path
    icon_path="$(_resolve_icon "$APP_NAME")"

    # SC-003: 构建 Exec 行 (带 License 检查)
    local exec_line
    exec_line="$(_build_exec_line "$APP_NAME")"

    # 读取分类信息
    _read_app_info "$APP_NAME"
    local category="${_APP_CATEGORY:-Application}"

    cat > "$menu_file" << EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=${APP_NAME}
Comment=${APP_DESCRIPTION:-Workspace Application}
Exec=${exec_line}
Icon=${icon_path}
Terminal=false
Categories=${category};
EOF

    # 设置正确的权限
    chmod 644 "$menu_file"
    show_success "已创建系统菜单项: ${menu_file}"
    _log "info" "已创建系统菜单项: ${APP_NAME}"
}

# ============================================================================
# SC-005: 任务栏固定
# ============================================================================

pin_to_taskbar() {
    local app_name="$1"

    if [ -z "$app_name" ]; then
        show_error "请指定要固定到任务栏的应用名称"
        return 1
    fi

    # 检查应用是否存在
    local app_dir="$(_get_app_dir "$app_name")"
    if [ ! -d "$app_dir" ]; then
        show_error "应用 '${app_name}' 不存在"
        return 1
    fi

    local de
    de="$(detect_desktop_env)"
    show_info "当前桌面环境: ${de:-未知}"

    if is_ukui; then
        # UKUI 桌面环境 (openEuler 默认)
        _pin_ukui "$app_name"
    else
        # 尝试通用方式：使用桌面文件固定
        _pin_generic "$app_name"
    fi
}

# UKUI 任务栏固定
_pin_ukui() {
    local app_name="$1"
    local panel_dir="${REAL_HOME}/.config/ukui/panel"
    local pin_file="${panel_dir}/workspace-${app_name}.desktop"

    mkdir -p "$panel_dir" 2>/dev/null || {
        show_error "无法创建面板配置目录: ${panel_dir}"
        return 1
    }

    # 确定图标和 Exec
    local icon_path
    icon_path="$(_resolve_icon "$app_name")"
    local exec_line
    exec_line="$(_build_exec_line "$app_name")"
    _read_app_info "$app_name"
    local category="${_APP_CATEGORY:-Application}"

    cat > "$pin_file" << EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=${app_name}
Comment=${_APP_DESCRIPTION:-Workspace Application}
Exec=${exec_line}
Icon=${icon_path}
Terminal=false
Categories=${category};
EOF

    chmod 644 "$pin_file"
    chown "$REAL_USER:$REAL_USER" "$pin_file" 2>/dev/null || true

    show_success "已固定到任务栏 (UKUI): ${pin_file}"
    _log "info" "已固定应用到任务栏 (UKUI): ${app_name}"
    return 0
}

# 通用任务栏固定 (非 UKUI 桌面环境)
_pin_generic() {
    local app_name="$1"

    # 检查是否有系统菜单项，如果有则复制
    local menu_file="/usr/share/applications/workspace-${app_name}.desktop"
    local desktop_file="${REAL_HOME}/Desktop/workspace-${app_name}.desktop"
    if [ ! -d "$desktop_file" ]; then
        desktop_file="${REAL_HOME}/桌面/workspace-${app_name}.desktop"
    fi

    if [ -f "$menu_file" ]; then
        # 尝试通过 xdg 实现
        if command -v xdg &>/dev/null; then
            show_info "尝试使用 xdg 固定应用到任务栏..."
            xdg desktop-menu install --novendor "$menu_file" 2>/dev/null || true
        fi
    fi

    # 对于非 UKUI 环境，给出手动提示
    show_info "当前桌面环境可能不支持自动任务栏固定"
    show_info "请手动将应用拖拽到任务栏，或使用系统设置进行固定"
    show_info "桌面快捷方式位置: ${desktop_file}"
    _log "info" "任务栏固定: 非 UKUI 环境，提示手动操作: ${app_name}"
    return 0
}

# ============================================================================
# 主函数
# ============================================================================

main() {
    case "$1" in
        add)
            add_app
            ;;
        remove)
            remove_app "$2"
            ;;
        list)
            list_apps
            ;;
        batch)
            batch_create_shortcuts
            ;;
        pin)
            pin_to_taskbar "$2"
            ;;
        help|--help|-h)
            show_help
            ;;
        *)
            if [ -z "$1" ]; then
                show_help
            else
                show_error "未知命令: $1"
                show_help
                exit 1
            fi
            ;;
    esac
}

# 运行主函数
main "$@"
