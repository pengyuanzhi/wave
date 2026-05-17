#!/bin/bash

### GLOBAL CONSTANTS ###

# ERROR CODES
readonly EC_MISSING_CONFIG=1
readonly EC_MISSING_CLIENT=2
readonly EC_NOT_IN_GROUP=3
readonly EC_FAIL_START=4
readonly EC_FAIL_RESUME=5
readonly EC_FAIL_DESTROY=6
readonly EC_SD_TIMEOUT=7
readonly EC_DIE_TIMEOUT=8
readonly EC_RESTART_TIMEOUT=9
readonly EC_NOT_EXIST=10
readonly EC_UNKNOWN=11
readonly EC_NO_IP=12
readonly EC_BAD_PORT=13
readonly EC_UNSUPPORTED_APP=14
readonly EC_INVALID_FLAVOR=15
readonly EC_NO_DISPLAY=16

# PATHS
# 工作区根目录（固定路径，可通过环境变量 WAVE_DIR 覆盖）
# shellcheck disable=SC2155
readonly SCRIPT_DIR_PATH="${WAVE_DIR:-/opt/wave}"

# 应用数据目录
readonly APPDATA_PATH="${SCRIPT_DIR_PATH}/apps"
# 配置文件路径
readonly CONFIG_PATH="${SCRIPT_DIR_PATH}/wave.conf"

# 加载共享库 (硬件检测、License 校验、结构化日志)
# shellcheck source=lib/hardware.sh
if [[ -f "${SCRIPT_DIR_PATH}/lib/hardware.sh" ]]; then
    source "${SCRIPT_DIR_PATH}/lib/hardware.sh"
fi
# shellcheck source=lib/license.sh
if [[ -f "${SCRIPT_DIR_PATH}/lib/license.sh" ]]; then
    source "${SCRIPT_DIR_PATH}/lib/license.sh"
fi
# shellcheck source=lib/logger.sh
if [[ -f "${SCRIPT_DIR_PATH}/lib/logger.sh" ]]; then
    source "${SCRIPT_DIR_PATH}/lib/logger.sh"
fi
# 最后运行时间
readonly LASTRUN_PATH="${APPDATA_PATH}/lastrun"
# 日志文件
readonly LOG_PATH="${APPDATA_PATH}/wave-launcher.log"
# 活动检测与休眠标记
readonly SLEEP_DETECT_PATH="${APPDATA_PATH}/last_activity"
readonly SLEEP_MARKER="${APPDATA_PATH}/sleep_marker"

# OTHER
readonly CONTAINER_NAME="WaveContainer"
# 默认端口，可被配置文件覆盖
WAVE_PORT=3389
readonly DOCKER_IP="127.0.0.1"
# shellcheck disable=SC2155
readonly RUNID="${RANDOM}"

### GLOBAL VARIABLES ###

# 配置变量
WAVE_USER=""
WAVE_PASS=""
WAVE_ASKPASS=""
WAVE_DOMAIN=""
WAVE_IP=""
VM_NAME="WaveVM"
WAFLAVOR="libvirt" # 默认为 libvirt

# 客户端配置
CLIENT_COMMAND=""
CLIENT_FLAGS=""
DEBUG="false"
BOOT_TIMEOUT=120
HIDEF="on"
AUTOPAUSE="off"
AUTOPAUSE_TIME="300"

# 进程管理
CLIENT_PID=-1
NEEDED_BOOT=false

### TRAPS ###
trap killClientCleanExit SIGINT SIGTERM

### FUNCTIONS ###

# 函数名：cleanProcesses
# 角色：清理残留的进程标记文件 (不再包含 Client/FreeRDP)
function cleanProcesses() {
    for proc_file in "${APPDATA_PATH}"/Process_*.cproc; do
        [[ -f "$proc_file" ]] || break
        cproc=$(basename "$proc_file")
        cproc="${cproc#Process_}"
        cproc="${cproc%.cproc}"
        if [[ "$cproc" =~ ^[0-9]+$ ]]; then
            if [[ ! -d "/proc/$cproc" ]] || [[ ! -r "/proc/$cproc/comm" ]] || [[ $(<"/proc/$cproc/comm") != *wave-rdp* ]]; then
                rm -- "$proc_file" &>/dev/null
                dprint "清理残留: $proc_file"
            fi
        fi
    done
}

# 函数名：killClient
# 角色：终止客户端进程
function killClient() {
    local TERMINATED_PROCESS_IDS=()
    for CLIENT_PROCESS_FILE in "${APPDATA_PATH}/Process_"*.cproc; do
        [[ -f "$CLIENT_PROCESS_FILE" ]] || break
        CLIENT_PROCESS_FILE=$(basename "$CLIENT_PROCESS_FILE")
        CLIENT_PROCESS_FILE="${CLIENT_PROCESS_FILE#Process_}"
        CLIENT_PROCESS_FILE="${CLIENT_PROCESS_FILE%.cproc}"
        
        if [[ "$CLIENT_PROCESS_FILE" =~ ^[0-9]+$ ]] && [[ -d "/proc/$CLIENT_PROCESS_FILE" ]]; then
            kill -15 "$CLIENT_PROCESS_FILE" &>/dev/null
            # 等待终止
            for _ in {1..5}; do
                sleep 1
                [[ ! -d "/proc/$CLIENT_PROCESS_FILE" ]] && break
            done
            # 强制终止
            if [[ -d "/proc/$CLIENT_PROCESS_FILE" ]]; then
                kill -9 "$CLIENT_PROCESS_FILE" &>/dev/null
            fi
            TERMINATED_PROCESS_IDS+=("$CLIENT_PROCESS_FILE")
            rm -- "${APPDATA_PATH}/Process_${CLIENT_PROCESS_FILE}.cproc" &>/dev/null
        fi
    done
    [ ${#TERMINATED_PROCESS_IDS[@]} -ne 0 ] && dprint "终止进程: ${TERMINATED_PROCESS_IDS[*]}"
}

# 函数名：killClientCleanExit
# 角色：清理退出
function killClientCleanExit() {
    killClient
    cleanProcesses
    exit 1
}

# 函数名：earlyDispatch
# 角色：早期分发命令
function earlyDispatch() {
    if [[ -z "${1:-}" ]] || [[ "$1" == "help" ]]; then
        printHelp
        exit 0
    elif [[ "$1" == "kill" ]]; then
        killClient
        cleanProcesses
        exit 0
    elif [[ "$1" == "clean" ]]; then
        cleanProcesses
        exit 0
    fi
}

# 函数名：silentThrowExit
# 角色：静默抛出错误 (无弹窗)
function silentThrowExit() {
    local ERR_CODE="$1"
    local ERROR_MSG=""
    
    case "$ERR_CODE" in
        "$EC_MISSING_CONFIG")
            dprint "ERROR: 配置文件缺失: $CONFIG_PATH"
            log_error "error" "配置文件缺失: $CONFIG_PATH"
            ERROR_MSG="错误: 配置文件缺失\n\n请检查配置文件是否存在:\n$CONFIG_PATH"
            ;;
        "$EC_MISSING_CLIENT")
            dprint "ERROR: 客户端工具未安装"
            log_error "error" "客户端工具未安装"
            ERROR_MSG="错误: 客户端工具未安装\n\n请重新安装 Wave 工具包"
            ;;
        "$EC_NOT_IN_GROUP")
            dprint "ERROR: 用户组权限不足"
            log_error "error" "用户组权限不足"
            ERROR_MSG="错误: 用户组权限不足\n\n请确保用户在 libvirt 和 kvm 组中"
            ;;
        "$EC_FAIL_START")
            dprint "ERROR: 服务启动失败"
            log_error "error" "服务启动失败"
            ERROR_MSG="错误: 服务启动失败\n\n请检查虚拟机状态和配置"
            ;;
        "$EC_BAD_PORT")
            dprint "ERROR: 连接端口不可达: $WAVE_PORT"
            log_error "error" "连接端口不可达: $WAVE_PORT (IP: $WAVE_IP)"
            ERROR_MSG="错误: 无法连接到虚拟机\n\n端口: $WAVE_PORT\nIP: $WAVE_IP\n\n请检查虚拟机是否正在运行"
            ;;
        "$EC_UNSUPPORTED_APP")
            dprint "ERROR: 不支持的应用程序"
            log_error "error" "不支持的应用程序"
            ERROR_MSG="错误: 不支持的应用程序\n\n请使用 ./wave-app.sh list 查看可用应用"
            ;;
        "$EC_INVALID_FLAVOR")
            dprint "ERROR: 无效的后端类型: $WAFLAVOR"
            log_error "error" "无效的后端类型: $WAFLAVOR"
            ERROR_MSG="错误: 无效的后端类型: $WAFLAVOR"
            ;;
        "$EC_NO_DISPLAY")
            dprint "ERROR: 未在 X11 图形环境中运行"
            log_error "error" "未在 X11 图形环境中运行"
            ERROR_MSG="错误: 未在 X11 图形环境中运行\n\n解决方案:\n1. 在本地桌面环境中运行\n2. 确保已登录到图形会话\n3. 如果通过 SSH 连接，使用 -X 参数: ssh -X user@host"
            ;;
        *)
            dprint "ERROR: 未知错误代码 $ERR_CODE"
            log_error "error" "未知错误代码 $ERR_CODE"
            ERROR_MSG="错误: 未知错误 ($ERR_CODE)"
            ;;
    esac
    
    # 尝试显示 GUI 错误对话框
    if [ -n "$ERROR_MSG" ] && [ "$ERR_CODE" != "$EC_NO_DISPLAY" ]; then
        if command -v zenity &>/dev/null; then
            zenity --error \
                --title="工作区启动器" \
                --text="$ERROR_MSG" \
                --no-wrap 2>/dev/null
        elif command -v kdialog &>/dev/null; then
            kdialog --error "$ERROR_MSG" 2>/dev/null
        elif command -v xmessage &>/dev/null; then
            xmessage -center "$ERROR_MSG" 2>/dev/null
        fi
    fi
    
    exit "$ERR_CODE"
}

# 函数名：dprint
# 角色：日志打印 (无 WinApps/RDP 信息)
function dprint() {
    # 仅记录日志，不输出到终端，保持静默
    echo "[$(date '+%Y-%m-%d %H:%M:%S')-$RUNID] $1" >>"$LOG_PATH" 2>&1
}

# 函数名：printHelp
# 角色：打印帮助
function printHelp() {
    local script_name
    script_name="$(basename "$0")"
    echo "Wave Launcher 脚本"
    echo "用法: $script_name [选项] [应用]"
    echo "选项:"
    echo "  help     显示此帮助信息"
    echo "  kill     终止所有会话"
    echo "  clean    清理残留文件"
    echo ""
    echo "应用:"
    echo "  启动预配置的应用程序"
}

# 函数名：loadConfig
# 角色：加载配置
function loadConfig() {
    if [ -f "$CONFIG_PATH" ]; then
        # shellcheck source=/dev/null
        source "$CONFIG_PATH"
        dprint "配置加载完成"
        log_info "app" "配置加载完成 (VM: $VM_NAME, IP: ${WAVE_IP:-动态})"
        if [ -z "$WAVE_IP" ] || [ -z "$WAVE_USER" ] || [ -z "$WAVE_PASS" ]; then
            silentThrowExit $EC_MISSING_CONFIG
        fi
        # 验证虚拟机名称
        if [ -z "$VM_NAME" ]; then
            dprint "警告: VM_NAME 未配置，使用默认值 WaveVM"
            log_warn "app" "VM_NAME 未配置，使用默认值 WaveVM"
            VM_NAME="WaveVM"
        fi
        # 验证端口（静默设置默认值）
        if [ -z "$WAVE_PORT" ]; then
            WAVE_PORT=3389
        fi
    else
        silentThrowExit $EC_MISSING_CONFIG
    fi
}

# 函数名：getClientCommand
# 角色：获取客户端命令（使用 wave-rdp）
function getClientCommand() {
    # 优先使用 wave 内置的 wave-rdp
    if [ -x "${SCRIPT_DIR_PATH}/bin/wave-rdp" ]; then
        CLIENT_COMMAND="${SCRIPT_DIR_PATH}/bin/wave-rdp"
        dprint "使用 ${SCRIPT_DIR_PATH}/bin/wave-rdp"
        return
    fi

    if [ -x "/usr/bin/wave-rdp" ]; then
        CLIENT_COMMAND="/usr/bin/wave-rdp"
        dprint "使用 /usr/bin/wave-rdp"
        return
    fi

    if command -v wave-rdp &>/dev/null; then
        CLIENT_COMMAND="wave-rdp"
        return
    fi

    # 检查 flatpak
    if command -v flatpak &>/dev/null && flatpak list --columns=application | grep -q "^com.freerdp.FreeRDP$"; then
        CLIENT_COMMAND="flatpak run --command=wave-rdp com.freerdp.FreeRDP"
        return
    fi
    
    silentThrowExit "$EC_MISSING_CLIENT"
}

# 函数名：findVMIP
# 角色：动态发现虚拟机 IP 地址（通过 ARP 表 + MAC 地址）
function findVMIP() {
    local VM_MAC
    VM_MAC=$(virsh domiflist "$VM_NAME" 2>/dev/null | grep -oE "([0-9A-Fa-f]{2}[:-]){5}([0-9A-Fa-f]{2})" | head -1)
    [ -z "$VM_MAC" ] && return
    ip neigh show 2>/dev/null | grep -F -- "$VM_MAC" | grep -oE "([0-9]{1,3}\.){3}[0-9]{1,3}" | head -1
}

# 函数名：checkVMRunning
# 角色：检查虚拟机状态 (Libvirt)，参照 WinApps 健壮性逻辑
function checkVMRunning() {
    local EXIT_STATUS=0
    local TIME_ELAPSED=0
    local TIME_LIMIT=60
    local TIME_INTERVAL=5

    if virsh list --all --name | grep -Fxq "$VM_NAME"; then
        if virsh list --state-shutoff --name | grep -Fxq "$VM_NAME"; then
            dprint "VM 已关机. 启动中..."
            log_info "vm" "VM 已关机，启动中: $VM_NAME"
            virsh start "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_START
            NEEDED_BOOT=true
        elif virsh list --state-paused --name | grep -Fxq "$VM_NAME"; then
            dprint "VM 已暂停. 恢复中..."
            log_info "vm" "VM 已暂停，恢复中: $VM_NAME"
            virsh resume "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_RESUME
        elif virsh list --state-other --name | grep -Fxq "$VM_NAME"; then
            local DOM_STATE
            DOM_STATE=$(virsh domstate "$VM_NAME" 2>/dev/null)
            if [[ "$DOM_STATE" == "in shutdown" ]]; then
                dprint "VM 正在关闭. 等待关闭完成后重启..."
                log_info "vm" "VM 正在关闭，等待完成后重启: $VM_NAME"
                EXIT_STATUS=$EC_SD_TIMEOUT
                while (( TIME_ELAPSED < TIME_LIMIT )); do
                    if virsh list --state-shutoff --name | grep -Fxq "$VM_NAME"; then
                        EXIT_STATUS=0
                        dprint "VM 已关机. 启动中..."
                        virsh start "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_START
                        NEEDED_BOOT=true
                        break
                    fi
                    sleep $TIME_INTERVAL
                    TIME_ELAPSED=$((TIME_ELAPSED + TIME_INTERVAL))
                done
            elif [[ "$DOM_STATE" == "crashed" ]]; then
                dprint "VM 崩溃. 销毁并重启..."
                log_error "vm" "VM 崩溃，销毁并重启: $VM_NAME"
                virsh destroy "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_DESTROY
                if [ "$EXIT_STATUS" -eq 0 ]; then
                    dprint "VM 已销毁. 启动中..."
                    log_info "vm" "VM 已销毁，重新启动: $VM_NAME"
                    virsh start "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_START
                    NEEDED_BOOT=true
                fi
            elif [[ "$DOM_STATE" == "dying" ]]; then
                dprint "VM 异常关闭. 等待..."
                log_warn "vm" "VM 异常关闭 (dying)，等待: $VM_NAME"
                EXIT_STATUS=$EC_DIE_TIMEOUT
                while (( TIME_ELAPSED < TIME_LIMIT )); do
                    DOM_STATE=$(virsh domstate "$VM_NAME" 2>/dev/null)
                    if [[ "$DOM_STATE" == "crashed" ]]; then
                        EXIT_STATUS=0
                        dprint "VM 崩溃. 销毁并重启..."
                        log_error "vm" "VM 崩溃 (dying->crashed)，销毁并重启: $VM_NAME"
                        virsh destroy "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_DESTROY
                        if [ "$EXIT_STATUS" -eq 0 ]; then
                            virsh start "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_START
                            NEEDED_BOOT=true
                        fi
                        break
                    elif virsh list --state-shutoff --name | grep -Fxq "$VM_NAME"; then
                        EXIT_STATUS=0
                        dprint "VM 已关机. 启动中..."
                        virsh start "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_START
                        NEEDED_BOOT=true
                        break
                    fi
                    sleep $TIME_INTERVAL
                    TIME_ELAPSED=$((TIME_ELAPSED + TIME_INTERVAL))
                done
            elif [[ "$DOM_STATE" == "pmsuspended" ]]; then
                dprint "VM 已挂起. 恢复中..."
                log_info "vm" "VM 已挂起 (pmsuspended)，恢复中: $VM_NAME"
                virsh resume "$VM_NAME" &>/dev/null || EXIT_STATUS=$EC_FAIL_RESUME
            fi
        fi
    else
        EXIT_STATUS=$EC_NOT_EXIST
        log_error "vm" "VM 不存在: $VM_NAME"
    fi

    [ "$EXIT_STATUS" -ne 0 ] && silentThrowExit "$EXIT_STATUS"

    # 等待 VM 就绪（包括 RDP 端口可达）
    if [[ "$NEEDED_BOOT" == "true" ]]; then
        dprint "等待 VM 就绪..."
        TIME_ELAPSED=0
        while (( TIME_ELAPSED < BOOT_TIMEOUT )); do
            # 动态发现 IP（如果配置中没有固定 IP）
            if [[ -z "$WAVE_IP" ]]; then
                WAVE_IP=$(findVMIP)
            fi
            if virsh list --state-running --name | grep -Fxq "$VM_NAME"; then
                if [ -n "$WAVE_IP" ] && timeout 1 bash -c ">/dev/tcp/$WAVE_IP/$WAVE_PORT" 2>/dev/null; then
                    dprint "VM 已就绪 (IP: $WAVE_IP)"
                    log_info "vm" "VM 已就绪 (IP: $WAVE_IP, 端口: $WAVE_PORT)"
                    sleep 10 # 额外缓冲，等待 Windows 完成初始化
                    break
                fi
            fi
            sleep 5
            TIME_ELAPSED=$((TIME_ELAPSED + 5))
            # 每 30 秒输出一次进度
            if (( TIME_ELAPSED % 30 == 0 )); then
                dprint "等待 VM 就绪... ($TIME_ELAPSED/$BOOT_TIMEOUT 秒)"
            fi
        done
        (( TIME_ELAPSED >= BOOT_TIMEOUT )) && silentThrowExit $EC_FAIL_START
    fi
}

# 函数名：checkDisplay
# 角色：检查X11图形环境
function checkDisplay() {
    if [ -z "$DISPLAY" ]; then
        dprint "ERROR: 未在 X11 图形环境中运行"
        
        # 尝试显示 GUI 错误对话框
        if command -v zenity &>/dev/null; then
            zenity --error \
                --title="工作区启动器" \
                --text="错误: 此脚本需要在 X11 图形环境中运行\n\n解决方案:\n1. 在本地桌面环境中运行\n2. 确保已登录到图形会话\n3. 如果通过 SSH 连接，使用 -X 参数: ssh -X user@host" \
                --no-wrap 2>/dev/null
        elif command -v kdialog &>/dev/null; then
            kdialog --error "错误: 此脚本需要在 X11 图形环境中运行\n\n解决方案:\n1. 在本地桌面环境中运行\n2. 确保已登录到图形会话\n3. 如果通过 SSH 连接，使用 -X 参数: ssh -X user@host" 2>/dev/null
        elif command -v xmessage &>/dev/null; then
            xmessage -center "错误: 此脚本需要在 X11 图形环境中运行\n\n解决方案:\n1. 在本地桌面环境中运行\n2. 确保已登录到图形会话\n3. 如果通过 SSH 连接，使用 -X 参数: ssh -X user@host" 2>/dev/null
        fi
        
        # 输出到日志和终端
        echo "错误: 此脚本需要在 X11 图形环境中运行"
        echo ""  
        echo "解决方案:"
        echo "1. 在本地终端中运行（不通过SSH）"
        echo "2. 使用 SSH X11 转发: ssh -X user@host"
        echo "3. 设置 DISPLAY 环境变量: export DISPLAY=:0"
        
        silentThrowExit $EC_NO_DISPLAY
    fi
}

# 函数名：checkPortOpen
# 角色：检查端口，支持等待（处理 Windows 内部重启场景）
function checkPortOpen() {
    local TIME_ELAPSED=0
    local TIME_LIMIT=30
    local TIME_INTERVAL=5

    # 动态发现 IP（如果配置中没有固定 IP）
    if [ -z "$WAVE_IP" ]; then
        while (( TIME_ELAPSED < TIME_LIMIT )); do
            WAVE_IP=$(findVMIP)
            [ -n "$WAVE_IP" ] && break
            sleep $TIME_INTERVAL
            TIME_ELAPSED=$((TIME_ELAPSED + TIME_INTERVAL))
        done
        [ -z "$WAVE_IP" ] && silentThrowExit $EC_NO_IP
        dprint "动态发现 VM IP: $WAVE_IP"
    fi

    # 快速检查：端口立即可达则直接返回
    if timeout 3 nc -z "$WAVE_IP" "$WAVE_PORT" &>/dev/null; then
        return
    fi

    # 端口不可达：VM 仍在运行但 Windows 可能正在内部重启
    # 等待 RDP 端口恢复（最多 BOOT_TIMEOUT 秒）
    dprint "RDP 端口不可达，等待 Windows 恢复..."
    rm -f "${APPDATA_PATH}/rdp_session_active"
    TIME_ELAPSED=0
    while [ $TIME_ELAPSED -lt $BOOT_TIMEOUT ]; do
        sleep 5
        TIME_ELAPSED=$((TIME_ELAPSED + 5))
        if timeout 3 nc -z "$WAVE_IP" "$WAVE_PORT" &>/dev/null; then
            dprint "RDP 端口已恢复（等待了 ${TIME_ELAPSED} 秒），等待 Windows 初始化..."
            sleep 10
            return
        fi
        if (( TIME_ELAPSED % 30 == 0 )); then
            dprint "等待 RDP 端口... ($TIME_ELAPSED/$BOOT_TIMEOUT 秒)"
        fi
    done

    silentThrowExit "$EC_BAD_PORT"
}

# 函数名：_detect_screen_resolution
# 角色：自动检测当前屏幕分辨率，支持多显示器
# 输出：格式为 "WxH"（如 "1920x1080"）
function _detect_screen_resolution() {
    local resolution=""

    # 方法1：使用 xrandr 获取主显示器分辨率
    if command -v xrandr &>/dev/null; then
        # 获取当前连接且激活的主显示器分辨率
        resolution=$(xrandr --query 2>/dev/null | grep " connected" | grep -oE '[0-9]+x[0-9]+' | head -1)
        if [[ -n "$resolution" ]]; then
            dprint "屏幕分辨率（xrandr）: $resolution"
            echo "$resolution"
            return
        fi
    fi

    # 方法2：使用 xdpyinfo 获取屏幕尺寸
    if command -v xdpyinfo &>/dev/null; then
        local dims
        dims=$(xdpyinfo 2>/dev/null | grep "dimensions:" | head -1 | grep -oE '[0-9]+x[0-9]+')
        if [[ -n "$dims" ]]; then
            resolution="$dims"
            dprint "屏幕分辨率（xdpyinfo）: $resolution"
            echo "$resolution"
            return
        fi
    fi

    # 方法3：回退默认值 1920x1080
    resolution="1920x1080"
    dprint "无法检测屏幕分辨率，使用默认值: $resolution"
    echo "$resolution"
}

# 函数名：_detect_audio_system
# 角色：自动检测音频系统（PulseAudio 或 PipeWire），返回 FreeRDP 音频参数
# 输出：FreeRDP /sound 参数值（如 "sys:pulse" 或 "sys:pw"）
function _detect_audio_system() {
    # 检测 PipeWire（优先，更现代）
    if command -v pw-cli &>/dev/null || command -v pipewire &>/dev/null; then
        # PipeWire 通常通过 PulseAudio 兼容层工作，仍使用 sys:pulse
        if command -v pipewire &>/dev/null && pgrep -x pipewire &>/dev/null; then
            dprint "检测到 PipeWire 音频系统"
            echo "sys:pulse"
            return
        fi
    fi

    # 检测 PulseAudio
    if command -v pulseaudio &>/dev/null || command -v pactl &>/dev/null; then
        dprint "检测到 PulseAudio 音频系统"
        echo "sys:pulse"
        return
    fi

    # 检测 ALSA（最低限度回退）
    if command -v amixer &>/dev/null || [[ -d /proc/asound ]]; then
        dprint "检测到 ALSA 音频系统（使用 alsa 后端）"
        echo "sys:alsa"
        return
    fi

    # 无音频系统，不启用音频
    dprint "未检测到音频系统，跳过音频重定向"
    echo ""
}

# 函数名：_detect_desktop_path
# 角色：检测用户桌面路径（支持中文桌面路径如 ~/桌面/）
# 输出：桌面目录的绝对路径
function _detect_desktop_path() {
    local desktop_path=""

    # 方法1：使用 xdg-user-dir（支持本地化路径，如 ~/桌面/）
    if command -v xdg-user-dir &>/dev/null; then
        desktop_path=$(xdg-user-dir DESKTOP 2>/dev/null)
    fi

    # 方法2：回退到 ~/Desktop
    if [[ -z "$desktop_path" ]] || [[ ! -d "$desktop_path" ]]; then
        desktop_path="$HOME/Desktop"
    fi

    # 方法3：检查中文路径 ~/桌面
    if [[ ! -d "$desktop_path" ]]; then
        desktop_path="$HOME/桌面"
    fi

    # 验证路径存在
    if [[ -d "$desktop_path" ]]; then
        dprint "桌面路径: $desktop_path"
        echo "$desktop_path"
    else
        dprint "未找到桌面目录，跳过桌面驱动映射"
        echo ""
    fi
}

# 函数名：runCommand
# 角色：运行命令（带自动重试：RemoteApp 失败时自动预登录后重试）
function runCommand() {
    local ICON=""
    local FILE_PATH=""
    local DRIVE_ARGS=""

    # 处理预配置应用
    if [ -e "${APPDATA_PATH}/${1}/info" ]; then
        # shellcheck source=/dev/null
        source "${APPDATA_PATH}/${1}/info"
    else
        silentThrowExit "$EC_UNSUPPORTED_APP"
    fi

    # 构建驱动映射参数（从info文件读取或使用默认值）
    if [[ -n "${WIN_DRIVES+x}" ]] && [[ -n "$WIN_DRIVES" ]]; then
        # 使用应用配置中的驱动映射
        local drive_array
        IFS=',' read -ra drive_array <<< "$WIN_DRIVES"
        for drive_config in "${drive_array[@]}"; do
            local drive_name=$(echo "$drive_config" | cut -d':' -f1)
            local drive_path=$(echo "$drive_config" | cut -d':' -f2-)
            if [[ -d "$drive_path" ]]; then
                DRIVE_ARGS+=" /drive:${drive_name},${drive_path}"
                dprint "驱动映射: ${drive_name} -> ${drive_path}"
            else
                dprint "警告: 驱动路径不存在: ${drive_path}"
            fi
        done
    else
        # 使用默认驱动映射（含桌面路径，支持中文路径如 ~/桌面/）
        DRIVE_ARGS=" /drive:LinuxHome,$HOME /drive:Wave,${SCRIPT_DIR_PATH}"

        # DT-004：映射用户桌面目录，便于文件拖拽传输
        local desktop_dir
        desktop_dir=$(_detect_desktop_path)
        if [[ -n "$desktop_dir" && -d "$desktop_dir" ]]; then
            DRIVE_ARGS+=" /drive:Desktop,${desktop_dir}"
            dprint "桌面驱动映射: Desktop -> ${desktop_dir}"
        fi

        dprint "使用默认驱动映射（含桌面）"
    fi

    # RD-009：自动检测屏幕分辨率
    local SCREEN_RES
    SCREEN_RES=$(_detect_screen_resolution)

    # RD-010：自动检测音频系统
    local AUDIO_SYSTEM
    AUDIO_SYSTEM=$(_detect_audio_system)
    local AUDIO_ARGS=""
    if [[ -n "$AUDIO_SYSTEM" ]]; then
        AUDIO_ARGS="/audio-mode:0 /sound:${AUDIO_SYSTEM}"
    fi

    # 检测多显示器
    local MONITOR_ARGS=""
    if command -v xrandr &>/dev/null; then
        local monitor_count
        monitor_count=$(xrandr --query 2>/dev/null | grep -c " connected" || echo 0)
        if [[ "$monitor_count" -gt 1 ]]; then
            # 多显示器：使用 /multimon 而非固定 /size
            MONITOR_ARGS="/multimon"
            dprint "检测到 ${monitor_count} 个显示器，启用多显示器模式"
        fi
    fi

    # 最大重试次数（第一次尝试 + 重试）
    local max_attempts=2
    local attempt=1

    while [ $attempt -le $max_attempts ]; do
        dprint "启动应用 (尝试 $attempt/$max_attempts): $WIN_EXECUTABLE"
        log_info "app" "启动应用 (尝试 $attempt/$max_attempts): $WIN_EXECUTABLE"
        local start_time
        start_time=$(date +%s)

        $CLIENT_COMMAND \
        /cert:ignore \
        /v:"$WAVE_IP:$WAVE_PORT" \
        /u:"$WAVE_USER" \
        ${RDP_PASSWORD_ARG} \
        /app:program:"$WIN_EXECUTABLE" \
        ${DRIVE_ARGS} \
        +clipboard \
        /gfx:AVC444 \
        /gfx-h264:AVC444 \
        /network:auto \
        +auto-reconnect \
        /size:"$SCREEN_RES" \
        ${MONITOR_ARGS} \
        ${AUDIO_ARGS} \
        /printer >>"$LOG_PATH" 2>&1 &

        CLIENT_PID=$!

        if [ "$CLIENT_PID" -ne -1 ]; then
            touch "${APPDATA_PATH}/Process_${CLIENT_PID}.cproc"
            wait "$CLIENT_PID"
            local exit_code=$?
            local end_time
            end_time=$(date +%s)
            local duration=$((end_time - start_time))
            rm -f "${APPDATA_PATH}/Process_${CLIENT_PID}.cproc"
            dprint "会话结束 (退出码: $exit_code, 运行: ${duration}秒)"
            log_info "app" "会话结束 (退出码: $exit_code, 运行: ${duration}秒)"

            # 运行超过 5 秒说明连接成功，用户正常关闭应用，不重试
            if [ "$duration" -gt 5 ]; then
                dprint "应用正常会话结束，不重试"
                return
            fi

            # 已达到最大重试次数
            if [ "$attempt" -ge $max_attempts ]; then
                return
            fi

            # 快速失败（< 5秒）：连接失败，可能是无已存在的 Windows 会话
            dprint "RemoteApp 快速失败 (${duration}秒)，执行预登录后重试..."
            log_warn "app" "RemoteApp 快速失败 (${duration}秒)，执行预登录后重试"
            doPreLogin
        fi

        attempt=$((attempt + 1))
    done
}

# 函数名：doPreLogin
# 角色：在虚拟显示上执行预登录，建立 Windows RDP 会话
function doPreLogin() {
    dprint "执行预登录，建立 Windows 会话..."

    # 尝试使用 Xvfb 虚拟显示（完全不可见）
    local USE_XVFB=false
    local XVFB_DISPLAY=:98
    local XVFB_PID=""

    if command -v Xvfb &>/dev/null; then
        # 清理可能残留的 Xvfb 进程
        if [ -f "${APPDATA_PATH}/.xvfb_pid" ]; then
            local old_pid
            old_pid=$(cat "${APPDATA_PATH}/.xvfb_pid" 2>/dev/null)
            [ -n "$old_pid" ] && kill "$old_pid" &>/dev/null 2>&1
            rm -f "${APPDATA_PATH}/.xvfb_pid"
        fi

        Xvfb "$XVFB_DISPLAY" -screen 0 1024x768x24 &>/dev/null &
        XVFB_PID=$!
        sleep 1
        if kill -0 "$XVFB_PID" 2>/dev/null; then
            USE_XVFB=true
            echo "$XVFB_PID" > "${APPDATA_PATH}/.xvfb_pid"
            dprint "使用 Xvfb 虚拟显示 ($XVFB_DISPLAY, 1024x768)"
        fi
    fi

    # 在虚拟显示或当前显示上执行预登录（全桌面模式，不用 /app:program）
    local login_display="$DISPLAY"
    [ "$USE_XVFB" = true ] && login_display="$XVFB_DISPLAY"

    DISPLAY="$login_display" $CLIENT_COMMAND \
        /cert:ignore \
        /v:"$WAVE_IP:$WAVE_PORT" \
        /u:"$WAVE_USER" \
        ${RDP_PASSWORD_ARG} \
        +clipboard \
        /size:1024x768 \
        /timeout:30000 >>"$LOG_PATH" 2>&1 &
    local login_pid=$!

    # 记录日志起始位置，用于检测连接成功
    local log_lines
    log_lines=$(wc -l < "$LOG_PATH" 2>/dev/null || echo 0)

    # 等待连接建立：检测到 GDI 初始化即表示会话已成功
    local waited=0
    while [ $waited -lt 15 ]; do
        sleep 1
        waited=$((waited + 1))
        # 进程已退出（可能连接失败）
        [ ! -d "/proc/$login_pid" ] 2>/dev/null && break
        # 检测连接成功：GDI 初始化 = 桌面会话已建立
        if tail -n +"$((log_lines + 1))" "$LOG_PATH" 2>/dev/null | grep -q "gdi_init_ex"; then
            dprint "预登录会话已建立（${waited}秒），额外缓冲 3 秒..."
            sleep 3
            break
        fi
    done

    # 终止预登录连接：先 SIGTERM 优雅断开，再 SIGKILL
    if [ -d "/proc/$login_pid" ] 2>/dev/null; then
        kill -15 "$login_pid" &>/dev/null 2>&1
        for _ in {1..3}; do
            [ ! -d "/proc/$login_pid" ] 2>/dev/null && break
            sleep 1
        done
        [ -d "/proc/$login_pid" ] 2>/dev/null && kill -9 "$login_pid" &>/dev/null 2>&1
    fi
    wait "$login_pid" &>/dev/null 2>&1

    # 等待 Windows 处理断开，将会话转入 disconnected 状态
    dprint "预登录连接已断开，等待 Windows 释放会话..."
    sleep 3

    # 清理 Xvfb
    if [ "$USE_XVFB" = true ] && [ -n "$XVFB_PID" ]; then
        kill "$XVFB_PID" &>/dev/null 2>&1
        wait "$XVFB_PID" &>/dev/null 2>&1
        rm -f "${APPDATA_PATH}/.xvfb_pid"
    fi

    dprint "预登录完成"
}

# 函数名：checkIdle
# 角色：检查空闲并挂起
function checkIdle() {
    if [ "$AUTOPAUSE" = "on" ] && [ "$WAFLAVOR" = "libvirt" ]; then
        local TIME_INTERVAL=10
        local TIME_ELAPSED=0
        local SUSPEND_VM=0

        if ! ls "$APPDATA_PATH"/Process_*.cproc &>/dev/null; then
            SUSPEND_VM=1
            while (( TIME_ELAPSED < AUTOPAUSE_TIME )); do
                if ls "$APPDATA_PATH"/Process_*.cproc &>/dev/null; then
                    SUSPEND_VM=0
                    break
                fi
                sleep $TIME_INTERVAL
                TIME_ELAPSED=$((TIME_ELAPSED + TIME_INTERVAL))
            done
        fi

        if [ "$SUSPEND_VM" -eq 1 ]; then
            dprint "空闲超时. 挂起虚拟机."
            log_info "vm" "空闲超时，挂起虚拟机: $VM_NAME"
            virsh suspend "$VM_NAME" &>/dev/null
        fi
    fi
}

# 函数名：timeSync
# 角色：时间同步检测
function timeSync() {
    local CURRENT_TIME CURRENT_UPTIME STORED_TIME=0 STORED_UPTIME=0 EXPECTED_UPTIME UPTIME_DIFF
    CURRENT_TIME=$(date +%s)
    CURRENT_UPTIME=$(awk '{print int($1)}' /proc/uptime)

    if [ -f "$SLEEP_DETECT_PATH" ]; then
        STORED_TIME=$(head -n1 "$SLEEP_DETECT_PATH" 2>/dev/null || echo 0)
        STORED_UPTIME=$(tail -n1 "$SLEEP_DETECT_PATH" 2>/dev/null || echo 0)
    fi

    if [ "$STORED_TIME" -gt 0 ] && [ "$STORED_UPTIME" -gt 0 ]; then
        EXPECTED_UPTIME=$((STORED_UPTIME + CURRENT_TIME - STORED_TIME))
        UPTIME_DIFF=$((EXPECTED_UPTIME - CURRENT_UPTIME))
        if [[ "$UPTIME_DIFF" -gt 30 && ! -f "$SLEEP_MARKER" ]]; then
            dprint "检测到系统休眠. 创建同步标记."
            touch "$SLEEP_MARKER"
        fi
    fi
    {
        echo "$CURRENT_TIME"
        echo "$CURRENT_UPTIME"
    } > "$SLEEP_DETECT_PATH"
}

### MAIN LOGIC ###
mkdir -p "$APPDATA_PATH"
dprint "=== 启动器开始 ==="
log_info "app" "启动器开始"

earlyDispatch "$@"
dprint "参数: $*"
log_info "app" "启动参数: $*"

# 只有在文件不存在时才创建默认配置
if [ ! -f "$CONFIG_PATH" ]; then
    cat > "$CONFIG_PATH" << EOF
# Wave 配置文件
# 虚拟机名称
VM_NAME="WaveVM"

# RDP 连接信息
WAVE_IP="192.168.122.28"
WAVE_USER="sclead"
WAVE_PASS="sclead"
EOF
    dprint "已创建默认配置文件: $CONFIG_PATH"
    echo "默认配置已生成，请编辑 $CONFIG_PATH 后重新运行。"
    exit 1
fi

loadConfig

# MO-001: 初始化结构化日志系统
if declare -f log_init &>/dev/null; then
    log_init
fi

# HW-001: 硬件检测 — 检测 CPU 信息并记录日志
if declare -f hw_detect_cpu &>/dev/null; then
    hw_detect_cpu &>/dev/null
    if [[ -n "${HW_CPU_MODEL:-}" ]]; then
        log_info "hardware" "CPU: ${HW_CPU_MODEL}, 核心: ${HW_CPU_CORES:-?}, 频率: ${HW_CPU_FREQ:-?}MHz, 海光代数: ${HW_CPU_GEN:-?}, 虚拟化: ${HW_VIRT_ENABLED:-?}"
    fi
fi

getClientCommand
cleanProcesses

# 检查X11图形环境（在help/kill/clean之后）
if [[ "$1" != "help" ]] && [[ "$1" != "kill" ]] && [[ "$1" != "clean" ]]; then
    # 检查应用是否存在
    if [ ! -e "${APPDATA_PATH}/${1}/info" ]; then
        silentThrowExit "$EC_UNSUPPORTED_APP"
    fi
    checkDisplay
fi

# 处理密码
RDP_PASSWORD_ARG="/p:$WAVE_PASS"
if [[ ! -z "$WAVE_ASKPASS" ]]; then
    export FREERDP_ASKPASS="$WAVE_ASKPASS"
    unset RDP_PASSWORD_ARG
fi

# LC-004: 第一层 License 校验 — 虚拟机启动前检查
if declare -f license_check &>/dev/null; then
    if ! license_check; then
        log_error "license" "License 校验失败，拒绝启动虚拟机"
        echo "错误: License 校验失败，请检查授权状态" >&2
        exit 1
    fi
    log_info "license" "License 校验通过 (虚拟机启动前)"
fi

# 后端处理
if [ "$WAFLAVOR" = "libvirt" ]; then
    checkVMRunning
else
    silentThrowExit "$EC_INVALID_FLAVOR"
fi

checkPortOpen
timeSync

# LC-004: 第二层 License 校验 — 应用启动前检查
if declare -f license_check &>/dev/null; then
    if ! license_check; then
        log_error "license" "License 校验失败，拒绝启动应用"
        echo "错误: License 校验失败，请检查授权状态" >&2
        exit 1
    fi
    log_info "license" "License 校验通过 (应用启动前)"

    # 检查应用数量限制
    if declare -f license_get_app_limit &>/dev/null; then
        _app_limit=$(license_get_app_limit)
        if [[ "$_app_limit" != "-1" && "$_app_limit" -le 0 ]]; then
            log_error "license" "应用数量限制为 0，无法启动应用"
            echo "错误: License 应用数量限制已用尽，请联系供应商升级" >&2
            exit 1
        fi
        log_info "license" "应用数量限制: ${_app_limit} (-1=无限制)"
    fi
fi

runCommand "$@"

if [[ "$AUTOPAUSE" == "on" ]]; then
    checkIdle
fi

dprint "=== 启动器结束 ==="
log_info "app" "启动器结束"