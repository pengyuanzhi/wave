#!/bin/bash
# ============================================================================
# workspace-license.sh — License 授权守护进程
# ============================================================================
# 功能:
#   以 systemd 服务运行，定期验证 License 有效性
#   LC-005: 启动时定期验证 (每 5 分钟)
#
# 使用方式:
#   直接运行: /opt/workspace/workspace-license.sh
#   systemd:  systemctl start workspace-license
#             systemctl enable workspace-license
# ============================================================================

# 防止重复运行 (可重入保护)
_LICENSE_DAEMON_LOCK="/var/run/workspace-license.pid"

# 定位脚本所在目录
_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 加载共享库
source "${_SCRIPT_DIR}/lib/hardware.sh"
source "${_SCRIPT_DIR}/lib/license.sh"
source "${_SCRIPT_DIR}/lib/logger.sh"

# ============================================================================
# 可重入保护
# ============================================================================

_license_daemon_lock() {
    # 检查 PID 文件是否存在
    if [[ -f "$_LICENSE_DAEMON_LOCK" ]]; then
        local old_pid
        old_pid="$(cat "$_LICENSE_DAEMON_LOCK" 2>/dev/null)"
        # 检查进程是否仍在运行
        if [[ -n "$old_pid" ]] && kill -0 "$old_pid" 2>/dev/null; then
            echo "[LC-DAEMON] 另一个 License 守护进程正在运行 (PID: ${old_pid})"
            exit 1
        fi
        # PID 文件存在但进程已退出，清理旧锁
        rm -f "$_LICENSE_DAEMON_LOCK"
    fi

    # 写入当前 PID
    echo "$$" > "$_LICENSE_DAEMON_LOCK"
}

_license_daemon_unlock() {
    rm -f "$_LICENSE_DAEMON_LOCK"
}

# 退出时清理锁
trap _license_daemon_unlock EXIT

# ============================================================================
# 信号处理
# ============================================================================

_license_daemon_terminate() {
    log_info "license" "License 守护进程收到终止信号，正在退出..."
    _license_daemon_unlock
    exit 0
}

trap _license_daemon_terminate SIGTERM SIGINT SIGHUP

# ============================================================================
# 主循环
# ============================================================================

_LICENSE_CHECK_INTERVAL=300  # 5 分钟

_license_daemon_main() {
    # 初始化日志
    log_init

    log_info "license" "License 守护进程启动 (PID: $$)"

    # 获取可重入锁
    _license_daemon_lock

    log_info "license" "License 定期验证间隔: ${_LICENSE_CHECK_INTERVAL} 秒"

    # 启动时执行一次检查
    hw_collect_fingerprint &>/dev/null
    license_silent_check

    # 主循环: 定期检查
    while true; do
        sleep "$_LICENSE_CHECK_INTERVAL"

        # 静默硬件指纹验证
        hw_collect_fingerprint &>/dev/null

        # 执行 License 检查
        if ! license_silent_check; then
            log_warn "license" "License 验证失败，将在下次检查时重新验证"
        fi
    done
}

# 启动守护进程
_license_daemon_main
