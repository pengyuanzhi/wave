#!/bin/bash
# ============================================================================
# workspace-installer.sh — 图形化安装向导
# ============================================================================
# 功能:
#   DP-001: RPM 图形化安装向导 (zenity)
#   DP-002: 一键依赖部署
#   DP-003: 硬件兼容性自动检测
#   DP-004: U盘安装介质支持
#
# 调用方式:
#   RPM %post 自动调用: /opt/workspace/workspace-installer.sh
#   手动运行: sudo /opt/workspace/workspace-installer.sh
#   无图形环境: sudo /opt/workspace/workspace-installer.sh --text
#
# U盘制作:
#   1. 在 openEuler 系统上安装 workspace-tools RPM
#   2. 将 RPM 文件复制到 U盘
#   3. 在目标机器上: sudo dnf install /mnt/usb/workspace-tools-*.rpm
#   4. 安装后自动运行本向导
# ============================================================================

set -euo pipefail

# ============================================================================
# 全局常量
# ============================================================================

INSTALL_DIR="/opt/workspace"
LIB_DIR="${INSTALL_DIR}/lib"
ETC_DIR="${INSTALL_DIR}/etc"
LOG_DIR="${INSTALL_DIR}/logs"

# 商业许可协议文本
EULA_TEXT="$(cat <<'EULA'
                              商业许可协议

海光平台 Workspace Tools 商业软件许可协议

重要提示 — 请仔细阅读本许可协议:
本《商业软件许可协议》(以下简称"本协议") 是您 (个人或单一实体)
与软件版权所有者之间关于上述软件产品的法律协议。

第一条 许可授予
在您同意本协议所有条款的前提下，授予您非独占的、不可转让的
使用许可，允许您在协议有效期内使用本软件。

第二条 使用限制
1. 不得对本软件进行反编译、反汇编或试图以其他方式获取源代码
2. 不得将本软件出租、出借或 sublicense 给第三方
3. 不得在超出许可范围的硬件上安装和使用本软件
4. 不得移除或修改本软件中的任何版权声明

第三条 知识产权
本软件及其副本的所有权和知识产权归软件版权所有者所有。
本软件受著作权法和国际著作权条约以及其他知识产权法律保护。

第四条 有限保证
在适用法律允许的最大范围内，软件按"现状"提供，不做任何明示
或暗示的保证。

第五条 责任限制
在适用法律允许的最大范围内，软件版权所有者不对因使用或无法
使用本软件所造成的任何直接、间接、附带、特殊或后果性损害
承担责任。

第六条 许可期限
本软件的有效使用期限以您购买的授权类型为准:
  - 试用版: 30天
  - 标准版: 1年
  - 企业版: 终身
  - 批量版: 按合同约定

第七条 硬件绑定
本软件与安装硬件绑定，通过硬件指纹验证确保合法使用。
更换硬件需重新激活授权。

第八条 终止
如果您违反本协议的任何条款，您的使用许可将自动终止。

您确认已阅读并理解本协议，同意受其约束。
EULA
)"

# ============================================================================
# 内部变量
# ============================================================================

# 检测运行模式: 图形 (zenity) 或文本
_USE_GUI=true
_QUIET=false
_LOG_FILE="${LOG_DIR}/installer.log"

# ============================================================================
# 内部辅助函数
# ============================================================================

# _installer_log — 写入安装日志
# 参数: $1=级别, $2=消息
_installer_log() {
    local level="$1"
    local msg="$2"
    local timestamp
    timestamp="$(date '+%Y-%m-%d %H:%M:%S')"
    mkdir -p "$(dirname "$_LOG_FILE")"
    echo "[$timestamp] [$level] $msg" >> "$_LOG_FILE" 2>/dev/null || true
}

# _msg_info — 打印信息消息
# 参数: $1=消息文本
_msg_info() {
    echo "[INFO] $1"
    _installer_log "INFO" "$1"
}

# _msg_ok — 打印成功消息
# 参数: $1=消息文本
_msg_ok() {
    echo "[OK] $1"
    _installer_log "INFO" "$1"
}

# _msg_warn — 打印警告消息
# 参数: $1=消息文本
_msg_warn() {
    echo "[WARN] $1"
    _installer_log "WARN" "$1"
}

# _msg_error — 打印错误消息
# 参数: $1=消息文本
_msg_error() {
    echo "[ERROR] $1" >&2
    _installer_log "ERROR" "$1"
}

# _check_root — 检查 root 权限
_check_root() {
    if [[ "$(id -u)" -ne 0 ]]; then
        if [[ "$_USE_GUI" == true ]] && command -v zenity &>/dev/null; then
            zenity --error --title="权限错误" \
                --text="安装向导需要 root 权限。\n请使用 sudo 运行。" \
                --width=400 2>/dev/null
        else
            _msg_error "需要 root 权限，请使用 sudo 运行"
        fi
        exit 1
    fi
}

# _check_zenity — 检测 zenity 可用性
_check_zenity() {
    if ! command -v zenity &>/dev/null; then
        _USE_GUI=false
        _msg_warn "zenity 未安装，使用文本模式安装"
    fi
}

# _gui_progress — 在图形模式下显示进度
# 参数: $1=百分比, $2=消息文本
_gui_progress() {
    if [[ "$_USE_GUI" == true ]] && [[ $# -ge 2 ]]; then
        echo "$1"
        echo "# $2"
    fi
}

# _step_message — 打印步骤标题 (文本模式)
# 参数: $1=步骤编号, $2=步骤名称
_step_message() {
    echo ""
    echo "========================================="
    echo "  步骤 $1: $2"
    echo "========================================="
    echo ""
}

# ============================================================================
# 步骤函数
# ============================================================================

# ---------------------------------------------------------------------------
# step_welcome — 欢迎界面
# 返回: 0=继续, 1=取消
# ---------------------------------------------------------------------------
step_welcome() {
    local welcome_text="欢迎使用 Workspace Tools 安装向导\n\n"
    welcome_text+="本向导将引导您完成以下操作:\n"
    welcome_text+="  1. 接受商业许可协议\n"
    welcome_text+="  2. 检测硬件兼容性\n"
    welcome_text+="  3. 安装系统依赖\n"
    welcome_text+="  4. 初始化授权服务\n"
    welcome_text+="  5. 配置管理员账户\n"
    welcome_text+="  6. 自动配置网络\n"
    welcome_text+="  7. 创建桌面快捷方式\n\n"
    welcome_text+="安装目录: ${INSTALL_DIR}\n\n"
    welcome_text+="点击「前进」开始安装。"

    _msg_info "显示欢迎界面"
    _step_message "1/8" "欢迎"

    if [[ "$_USE_GUI" == true ]]; then
        zenity --info --title="Workspace Tools 安装向导" \
            --text="$welcome_text" \
            --ok-label="前进" \
            --width=500 --height=420 2>/dev/null
        return $?
    else
        echo -e "$welcome_text"
        echo ""
        read -p "是否继续安装? (Y/n): " confirm
        [[ "$confirm" =~ ^[Nn]$ ]] && return 1
        return 0
    fi
}

# ---------------------------------------------------------------------------
# step_license_agreement — 商业许可协议确认 (DP-001)
# 返回: 0=接受, 1=拒绝
# ---------------------------------------------------------------------------
step_license_agreement() {
    _msg_info "显示商业许可协议"
    _step_message "2/8" "商业许可协议"

    # 创建临时文件存放 EULA 文本
    local eula_file
    eula_file="$(mktemp /tmp/workspace-eula.XXXXXX)"
    echo "$EULA_TEXT" > "$eula_file"

    local accepted=false

    if [[ "$_USE_GUI" == true ]]; then
        # zenity 文本信息对话框 + 确认复选框
        zenity --text-info --title="商业许可协议" \
            --filename="$eula_file" \
            --checkbox="我已阅读并接受以上许可协议" \
            --ok-label="接受" --cancel-label="拒绝" \
            --width=600 --height=500 \
            --font="monospace" 2>/dev/null
        if [[ $? -eq 0 ]]; then
            accepted=true
        fi
    else
        echo "$EULA_TEXT"
        echo ""
        echo "-------------------------------------------"
        read -p "是否接受以上许可协议? 必须接受才能继续安装 (yes/no): " answer
        [[ "$answer" == "yes" ]] && accepted=true
    fi

    rm -f "$eula_file"

    if [[ "$accepted" == true ]]; then
        _msg_ok "用户已接受商业许可协议"
        # 记录接受状态
        mkdir -p "${INSTALL_DIR}/.license"
        echo "EULA_ACCEPTED=$(date '+%Y-%m-%d %H:%M:%S')" >> "${INSTALL_DIR}/.license/eula.accepted"
        return 0
    else
        _msg_error "用户拒绝许可协议，安装终止"
        if [[ "$_USE_GUI" == true ]]; then
            zenity --error --title="安装终止" \
                --text="您必须接受许可协议才能继续安装。\n安装程序将退出。" \
                --width=400 2>/dev/null
        fi
        return 1
    fi
}

# ---------------------------------------------------------------------------
# step_hw_check — 硬件兼容性检测 (DP-003)
# 返回: 0=通过, 1=不通过
# ---------------------------------------------------------------------------
step_hw_check() {
    _msg_info "开始硬件兼容性检测"
    _step_message "3/8" "硬件兼容性检测"

    local hw_output=""
    local hw_pass=false

    # 加载硬件检测库
    if [[ -f "${LIB_DIR}/hardware.sh" ]]; then
        source "${LIB_DIR}/hardware.sh"
    else
        _msg_error "硬件检测库不存在: ${LIB_DIR}/hardware.sh"
        if [[ "$_USE_GUI" == true ]]; then
            zenity --error --title="安装错误" \
                --text="找不到硬件检测库文件。\n请确认安装包完整。" \
                --width=400 2>/dev/null
        fi
        return 1
    fi

    # 执行兼容性检查，捕获输出
    if hw_output="$(hw_check_compatibility 2>&1)"; then
        hw_pass=true
    fi

    # 显示结果
    if [[ "$_USE_GUI" == true ]]; then
        if [[ "$hw_pass" == true ]]; then
            zenity --info --title="硬件检测通过" \
                --text="硬件兼容性检测通过!\n\n${hw_output}\n\n点击「前进」继续安装。" \
                --ok-label="前进" \
                --width=500 --height=400 2>/dev/null
        else
            zenity --error --title="硬件检测未通过" \
                --text="硬件兼容性检测未通过!\n\n${hw_output}\n\n当前硬件不在支持列表中，无法继续安装。" \
                --width=500 --height=400 2>/dev/null
            _msg_error "硬件兼容性检测未通过，安装终止"
            return 1
        fi
    else
        echo "$hw_output"
        echo ""
        if [[ "$hw_pass" == true ]]; then
            _msg_ok "硬件兼容性检测通过"
        else
            _msg_error "硬件兼容性检测未通过，安装终止"
            return 1
        fi
    fi

    return 0
}

# ---------------------------------------------------------------------------
# step_install_deps — 安装系统依赖 (DP-002)
# 返回: 0=成功, 1=失败
# ---------------------------------------------------------------------------
step_install_deps() {
    _msg_info "开始安装系统依赖"
    _step_message "4/8" "安装系统依赖"

    local deps=(
        "qemu-kvm"
        "libvirt"
        "libvirt-client"
        "virt-install"
        "dmidecode"
        "lshw"
        "freerdp"
        "python3-qt5"
        "zenity"
    )

    local deps_list=""
    for dep in "${deps[@]}"; do
        deps_list+="  - ${dep}\n"
    done

    # 确认安装
    if [[ "$_USE_GUI" == true ]]; then
        zenity --question --title="安装系统依赖" \
            --text="将安装以下系统软件包:\n${deps_list}\n同时启用 libvirtd 服务。\n\n是否继续?" \
            --ok-label="安装" --cancel-label="跳过" \
            --width=450 --height=380 2>/dev/null
        if [[ $? -ne 0 ]]; then
            _msg_warn "用户跳过依赖安装"
            return 0
        fi
    else
        echo "将安装以下系统软件包:"
        echo -e "$deps_list"
        read -p "是否安装? (Y/n): " confirm
        [[ "$confirm" =~ ^[Nn]$ ]] && { _msg_warn "跳过依赖安装"; return 0; }
    fi

    # 使用管道实现图形进度
    if [[ "$_USE_GUI" == true ]]; then
        (
            _gui_progress 0 "正在检查包管理器..."

            # 确定包管理器
            local pkg_mgr=""
            if command -v dnf &>/dev/null; then
                pkg_mgr="dnf"
            elif command -v yum &>/dev/null; then
                pkg_mgr="yum"
            else
                echo "100"
                echo "# 错误: 未找到包管理器 (dnf/yum)"
                exit 1
            fi

            _gui_progress 10 "使用 ${pkg_mgr} 安装依赖..."

            # 安装依赖
            local total=${#deps[@]}
            local current=0
            for dep in "${deps[@]}"; do
                current=$((current + 1))
                local pct=$((10 + (current * 80 / total)))
                _gui_progress "$pct" "正在安装: ${dep} (${current}/${total})"
                ${pkg_mgr} install -y "$dep" >> "$_LOG_FILE" 2>&1 || true
            done

            _gui_progress 90 "正在启用 libvirtd 服务..."
            systemctl enable libvirtd >> "$_LOG_FILE" 2>&1 || true
            systemctl start libvirtd >> "$_LOG_FILE" 2>&1 || true

            _gui_progress 100 "依赖安装完成"
        ) | zenity --progress --title="安装系统依赖" \
            --text="正在准备..." \
            --percentage=0 \
            --auto-close --auto-kill \
            --width=500 2>/dev/null

        if [[ $? -ne 0 ]]; then
            _msg_warn "依赖安装被中断"
            return 0
        fi
    else
        # 文本模式安装
        local pkg_mgr=""
        if command -v dnf &>/dev/null; then
            pkg_mgr="dnf"
        elif command -v yum &>/dev/null; then
            pkg_mgr="yum"
        else
            _msg_error "未找到包管理器 (dnf/yum)"
            return 1
        fi

        local total=${#deps[@]}
        local current=0
        for dep in "${deps[@]}"; do
            current=$((current + 1))
            echo "[$current/$total] 安装: ${dep}"
            ${pkg_mgr} install -y "$dep" >> "$_LOG_FILE" 2>&1 || {
                _msg_warn "安装 ${dep} 失败，继续..."
            }
        done

        echo "启用 libvirtd 服务..."
        systemctl enable libvirtd >> "$_LOG_FILE" 2>&1 || true
        systemctl start libvirtd >> "$_LOG_FILE" 2>&1 || true
    fi

    _msg_ok "系统依赖安装完成"
    return 0
}

# ---------------------------------------------------------------------------
# step_init_license — 初始化 License 服务
# 返回: 0=成功, 1=失败
# ---------------------------------------------------------------------------
step_init_license() {
    _msg_info "初始化 License 授权服务"
    _step_message "5/8" "初始化授权服务"

    # 创建 .license 目录
    mkdir -p "${INSTALL_DIR}/.license"
    chmod 700 "${INSTALL_DIR}/.license"

    # 安装 systemd 服务文件
    if [[ -f "${ETC_DIR}/workspace-license.service" ]]; then
        cp "${ETC_DIR}/workspace-license.service" \
            "/etc/systemd/system/workspace-license.service"
        systemctl daemon-reload
        _msg_ok "已安装 License 服务单元文件"
    else
        _msg_warn "License 服务文件不存在: ${ETC_DIR}/workspace-license.service"
    fi

    # 启用并启动 License 服务
    systemctl enable workspace-license >> "$_LOG_FILE" 2>&1 || {
        _msg_warn "启用 workspace-license 服务失败"
    }
    systemctl start workspace-license >> "$_LOG_FILE" 2>&1 || {
        _msg_warn "启动 workspace-license 服务失败 (可能缺少 License 文件)"
    }

    # 检查服务状态
    if systemctl is-active --quiet workspace-license 2>/dev/null; then
        _msg_ok "License 服务已启动"
    else
        _msg_warn "License 服务未运行 (安装后需导入授权文件)"
    fi

    if [[ "$_USE_GUI" == true ]]; then
        local status_msg="License 服务已初始化。\n\n"
        if systemctl is-active --quiet workspace-license 2>/dev/null; then
            status_msg+="服务状态: 运行中"
        else
            status_msg+="服务状态: 待激活\n\n"
            status_msg+="提示: 安装完成后需导入授权文件。\n"
            status_msg+="使用以下命令导出硬件指纹:\n"
            status_msg+="  source ${LIB_DIR}/hardware.sh\n"
            status_msg+="  source ${LIB_DIR}/license.sh\n"
            status_msg+="  license_export_fingerprint /tmp/fingerprint.txt"
        fi

        zenity --info --title="License 初始化" \
            --text="$status_msg" \
            --ok-label="前进" \
            --width=500 --height=350 2>/dev/null
    fi

    return 0
}

# ---------------------------------------------------------------------------
# step_init_admin — 初始化管理员账户
# 返回: 0=成功, 1=失败
# ---------------------------------------------------------------------------
step_init_admin() {
    _msg_info "初始化管理员账户"
    _step_message "6/8" "配置管理员账户"

    # 加载权限管理库
    if [[ -f "${LIB_DIR}/logger.sh" ]]; then
        source "${LIB_DIR}/logger.sh"
    fi
    if [[ -f "${LIB_DIR}/permission.sh" ]]; then
        source "${LIB_DIR}/permission.sh"
    else
        _msg_warn "权限管理库不存在: ${LIB_DIR}/permission.sh，跳过管理员初始化"
        return 0
    fi

    # 调用 perm_init 初始化默认管理员
    if perm_init; then
        _msg_ok "管理员账户已初始化"
    else
        _msg_warn "管理员账户初始化失败 (可能已存在)"
    fi

    if [[ "$_USE_GUI" == true ]]; then
        local admin_user
        admin_user="$(grep -vE '^\s*(#|$)' "${ETC_DIR}/users.conf" 2>/dev/null | head -1 | cut -d: -f1)"
        admin_user="${admin_user:-$(whoami)}"

        zenity --info --title="管理员账户" \
            --text="管理员账户已初始化。\n\n默认管理员: ${admin_user}\n默认密码: 与用户名相同\n\n请安装后及时修改默认密码:\n  ${INSTALL_DIR}/workspace-config.py" \
            --ok-label="前进" \
            --width=450 --height=300 2>/dev/null
    fi

    return 0
}

# ---------------------------------------------------------------------------
# step_network — 自动配置网络
# 返回: 0=成功, 1=失败
# ---------------------------------------------------------------------------
step_network() {
    _msg_info "配置虚拟机网络"
    _step_message "7/8" "网络配置"

    # 加载网络配置库
    if [[ -f "${LIB_DIR}/network.sh" ]]; then
        source "${LIB_DIR}/network.sh"
    else
        _msg_warn "网络配置库不存在: ${LIB_DIR}/network.sh，跳过网络配置"
        return 0
    fi

    # 检测 libvirtd 是否运行
    if ! systemctl is-active --quiet libvirtd 2>/dev/null; then
        _msg_warn "libvirtd 服务未运行，跳过网络配置"
        if [[ "$_USE_GUI" == true ]]; then
            zenity --info --title="网络配置" \
                --text="libvirtd 服务未运行，跳过网络自动配置。\n\n安装完成后可手动配置网络。" \
                --ok-label="前进" \
                --width=400 2>/dev/null
        fi
        return 0
    fi

    local net_output=""
    if net_output="$(net_auto_configure 2>&1)"; then
        _msg_ok "网络自动配置完成"
    else
        _msg_warn "网络自动配置未成功"
    fi

    if [[ "$_USE_GUI" == true ]]; then
        zenity --info --title="网络配置" \
            --text="网络配置已完成。\n\n${net_output}\n\n点击「前进」继续。" \
            --ok-label="前进" \
            --width=500 --height=350 2>/dev/null
    else
        echo "$net_output"
    fi

    return 0
}

# ---------------------------------------------------------------------------
# step_create_shortcuts — 创建桌面快捷方式 (DP-001)
# 返回: 0=成功, 1=失败
# ---------------------------------------------------------------------------
step_create_shortcuts() {
    _msg_info "创建桌面快捷方式"
    _step_message "8/8" "创建快捷方式"

    local shortcut_name="Workspace 管理控制台"
    local shortcut_comment="Workspace Tools 管理控制台"
    local desktop_file="/usr/share/applications/workspace-console.desktop"

    # 创建 .desktop 文件
    cat > "$desktop_file" << DESKTOP
[Desktop Entry]
Version=1.0
Type=Application
Name=${shortcut_name}
Comment=${shortcut_comment}
Exec=${INSTALL_DIR}/workspace-config.py
Icon=utilities-terminal
Terminal=false
Categories=System;Settings;
StartupNotify=true
DESKTOP

    chmod 644 "$desktop_file"

    # 更新桌面数据库
    update-desktop-database /usr/share/applications/ 2>/dev/null || true

    # 为所有现有用户的桌面创建快捷方式
    local home_dirs
    home_dirs="$(awk -F: '/^[^:]+/{print $6}' /etc/passwd 2>/dev/null | sort -u)"
    for home_dir in $home_dirs; do
        local user_desktop="${home_dir}/Desktop"
        local user_dir_conf="${home_dir}/.config/user-dirs.dirs"
        # 检查是否有自定义桌面路径
        if [[ -f "$user_dir_conf" ]]; then
            local custom_desktop
            custom_desktop="$(grep '^XDG_DESKTOP_DIR=' "$user_dir_conf" 2>/dev/null \
                | sed 's/XDG_DESKTOP_DIR=//; s/"//g; s/\$HOME/'"${home_dir}"'/')"
            if [[ -n "$custom_desktop" && -d "$custom_desktop" ]]; then
                user_desktop="$custom_desktop"
            fi
        fi

        if [[ -d "$user_desktop" ]]; then
            cp "$desktop_file" "${user_desktop}/workspace-console.desktop" 2>/dev/null || true
            # 获取目录所有者并设置权限
            local owner
            owner="$(stat -c '%U' "$home_dir" 2>/dev/null)"
            if [[ -n "$owner" && "$owner" != "root" ]]; then
                chown "$owner" "${user_desktop}/workspace-console.desktop" 2>/dev/null || true
                chmod 755 "${user_desktop}/workspace-console.desktop" 2>/dev/null || true
            fi
        fi
    done

    _msg_ok "桌面快捷方式已创建: ${desktop_file}"

    if [[ "$_USE_GUI" == true ]]; then
        zenity --info --title="快捷方式" \
            --text="桌面快捷方式已创建。\n\n您可以在桌面或应用程序菜单中找到:\n「${shortcut_name}」" \
            --ok-label="前进" \
            --width=400 2>/dev/null
    fi

    return 0
}

# ---------------------------------------------------------------------------
# step_finish — 安装完成
# ---------------------------------------------------------------------------
step_finish() {
    _msg_ok "安装完成!"

    local finish_text="Workspace Tools 安装完成!\n\n"
    finish_text+="安装目录: ${INSTALL_DIR}\n"
    finish_text+="管理控制台: 应用程序菜单 → Workspace 管理控制台\n"
    finish_text+="命令行工具: ${INSTALL_DIR}/workspace-launcher.sh\n\n"
    finish_text+="后续步骤:\n"
    finish_text+="  1. 导入授权文件 (如尚未导入)\n"
    finish_text+="  2. 修改管理员默认密码\n"
    finish_text+="  3. 运行管理控制台进行系统配置\n\n"
    finish_text+="感谢使用 Workspace Tools!"

    if [[ "$_USE_GUI" == true ]]; then
        zenity --info --title="安装完成" \
            --text="$finish_text" \
            --width=500 --height=420 2>/dev/null
    else
        echo ""
        echo "========================================="
        echo "  安装完成!"
        echo "========================================="
        echo -e "$finish_text"
    fi

    # 写入安装完成标记
    echo "INSTALL_COMPLETED=$(date '+%Y-%m-%d %H:%M:%S')" \
        >> "${INSTALL_DIR}/.license/install.completed"

    _installer_log "INFO" "安装向导完成"
}

# ============================================================================
# 参数解析
# ============================================================================

_parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --text)
                _USE_GUI=false
                shift
                ;;
            --quiet)
                _QUIET=true
                shift
                ;;
            --help|-h)
                echo "用法: $0 [选项]"
                echo ""
                echo "选项:"
                echo "  --text    使用文本模式 (不使用 zenity)"
                echo "  --quiet   静默模式"
                echo "  --help    显示帮助信息"
                echo ""
                echo "U盘安装介质制作:"
                echo "  1. 将 RPM 包复制到 U盘根目录"
                echo "  2. 在目标机器挂载 U盘"
                echo "  3. sudo dnf install /mnt/usb/workspace-tools-*.rpm"
                echo "  4. 安装后自动运行本向导"
                exit 0
                ;;
            *)
                _msg_error "未知参数: $1"
                exit 1
                ;;
        esac
    done
}

# ============================================================================
# 主函数
# ============================================================================

main() {
    _parse_args "$@"
    _check_zenity
    _check_root

    _installer_log "INFO" "===== 安装向导启动 ====="
    _installer_log "INFO" "运行模式: $([[ "$_USE_GUI" == true ]] && echo '图形' || echo '文本')"

    # 初始化日志目录
    mkdir -p "$LOG_DIR"

    step_welcome           || exit 1
    step_license_agreement || exit 1
    step_hw_check          || exit 1
    step_install_deps      || exit 1
    step_init_license
    step_init_admin
    step_network
    step_create_shortcuts
    step_finish
}

# 运行主函数
main "$@"
