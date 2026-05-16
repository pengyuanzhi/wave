#!/bin/bash
# ============================================================================
# lib/license.sh — License 授权引擎共享库
# ============================================================================
# 功能:
#   LC-001: 硬件绑定授权 (指纹绑定)
#   LC-002: License 文件保护 (隐藏目录/权限/签名)
#   LC-003: 离线激活 (导出指纹/导入 License)
#   LC-004: 三层验证 (控制台/虚拟机/应用启动时检查)
#   LC-005: 启动时定期验证 (守护进程调用)
#   LC-006: 版本管理 (trial/standard/enterprise/batch)
#   LC-007: 防盗版 (时间回拨检测/黑名单/防篡改)
#
# 使用方式:
#   source /opt/workspace/lib/hardware.sh
#   source /opt/workspace/lib/license.sh
#   license_check              # 返回 0=有效, 1=无效/过期/未激活
#   license_get_version        # 输出版本信息
#   license_export_fingerprint /path/to/output
#   license_import /path/to/license_file
# ============================================================================

# 防止重复加载
if [[ -n "${_LICENSE_SH_LOADED:-}" ]]; then
    return 0
fi
_LICENSE_SH_LOADED=1

# ============================================================================
# 内部常量
# ============================================================================

# License 存储目录
_LICENSE_DIR="/opt/workspace/.license"
_LICENSE_FILE="${_LICENSE_DIR}/license.key"
_BLACKLIST_FILE="${_LICENSE_DIR}/blacklist"

# HMAC 签名密钥 (编译后通过 shc 保护)
_LICENSE_SECRET="workspace-tools-hmac-key-2026"

# 版本类型定义
_LICENSE_VERSIONS=("trial" "standard" "enterprise" "batch")

# 版本默认参数
# trial: 30天, ≤5 应用
# standard: 年度, 无限应用
# enterprise: 终身, 无限应用
# batch: 年度/终身, 可自定义

_LICENSE_TRIAL_DAYS=30
_LICENSE_TRIAL_APP_LIMIT=5

# 时间回拨检测阈值 (秒): 允许 ±5 分钟 NTP 漂移
_LICENSE_TIME_DRIFT_TOLERANCE=300

# ============================================================================
# 内部辅助函数
# ============================================================================

# _lc_print_info — 打印信息消息
# 参数: $1=消息文本
_lc_print_info() {
    if [[ -n "${BLUE:-}" && -n "${NC:-}" ]]; then
        echo -e "${BLUE}[LC]${NC} $1"
    else
        echo "[LC] $1"
    fi
}

# _lc_print_ok — 打印成功消息
# 参数: $1=消息文本
_lc_print_ok() {
    if [[ -n "${GREEN:-}" && -n "${NC:-}" ]]; then
        echo -e "${GREEN}[LC] ✓${NC} $1"
    else
        echo "[LC] OK: $1"
    fi
}

# _lc_print_warn — 打印警告消息
# 参数: $1=消息文本
_lc_print_warn() {
    if [[ -n "${YELLOW:-}" && -n "${NC:-}" ]]; then
        echo -e "${YELLOW}[LC] ⚠${NC} $1"
    else
        echo "[LC] WARN: $1"
    fi
}

# _lc_print_error — 打印错误消息
# 参数: $1=消息文本
_lc_print_error() {
    if [[ -n "${RED:-}" && -n "${NC:-}" ]]; then
        echo -e "${RED}[LC] ✗${NC} $1"
    else
        echo "[LC] ERROR: $1"
    fi
}

# _lc_is_root — 检查是否为 root 用户
# 返回: 0=root, 1=非root
_lc_is_root() {
    [[ "$(id -u)" -eq 0 ]]
}

# _lc_ensure_dir — 确保 License 目录存在且权限正确
# 返回: 0=成功, 1=失败
_lc_ensure_dir() {
    if [[ ! -d "$_LICENSE_DIR" ]]; then
        mkdir -p "$_LICENSE_DIR" 2>/dev/null || {
            _lc_print_error "无法创建 License 目录: ${_LICENSE_DIR}"
            return 1
        }
    fi
    chmod 700 "$_LICENSE_DIR" 2>/dev/null
    return 0
}

# _lc_compute_signature — 计算 License 内容的 HMAC-SHA256 签名
# 参数: $1=待签名的内容 (所有字段除 SIGNATURE 行)
# 输出: HMAC-SHA256 签名 (小写十六进制)
_lc_compute_signature() {
    local content="$1"
    echo -n "$content" | openssl dgst -sha256 -hmac "$_LICENSE_SECRET" 2>/dev/null | awk '{print $NF}'
}

# _lc_parse_field — 从 License 内容中提取指定字段
# 参数: $1=License 内容, $2=字段名
# 输出: 字段值 (空如果未找到)
_lc_parse_field() {
    local content="$1"
    local field="$2"
    echo "$content" | grep -m1 "^${field}=" | sed "s/^${field}=//" | tr -d '[:space:]'
}

# _lc_current_epoch — 获取当前 Unix 时间戳
# 输出: epoch 秒数
_lc_current_epoch() {
    date '+%s'
}

# _lc_uptime_seconds — 获取系统运行时间 (单调时钟, 秒)
# 输出: 运行秒数 (来自 /proc/uptime)
_lc_uptime_seconds() {
    local uptime_str
    uptime_str="$(cat /proc/uptime 2>/dev/null | awk '{print $1}')"
    if [[ -n "$uptime_str" ]]; then
        # /proc/uptime 输出浮点数, 取整数部分
        echo "${uptime_str%%.*}"
    else
        echo "0"
    fi
}

# _lc_wall_to_epoch — 将 YYYY-MM-DD 日期转换为 epoch
# 参数: $1=YYYY-MM-DD
# 输出: epoch 秒数
_lc_wall_to_epoch() {
    local date_str="$1"
    if date --date="$date_str" '+%s' &>/dev/null; then
        date --date="$date_str" '+%s'
    elif date -d "$date_str" '+%s' &>/dev/null; then
        date -d "$date_str" '+%s'
    else
        echo "0"
    fi
}

# ============================================================================
# LC-007: 防盗版 — 时间回拨检测
# ============================================================================
# 比较墙上时钟与单调时钟 (/proc/uptime)
# 检测故意的时间回拨
# 返回: 0=正常, 1=检测到时间回拨
_lc_check_time_rollback() {
    local current_epoch
    current_epoch="$(_lc_current_epoch)"

    local uptime_sec
    uptime_sec="$(_lc_uptime_seconds)"

    # 如果 uptime 为 0 (无法获取), 跳过检测
    if [[ "$uptime_sec" -eq 0 ]]; then
        return 0
    fi

    # 估算系统启动时的 epoch: 当前时间 - 运行时间
    local boot_epoch=$((current_epoch - uptime_sec))

    # 从 License 文件中获取时间戳
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        return 0
    fi

    local license_content
    license_content="$(cat "$_LICENSE_FILE" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        return 0
    fi

    local license_timestamp
    license_timestamp="$(_lc_parse_field "$license_content" "TIMESTAMP")"
    if [[ -z "$license_timestamp" ]]; then
        return 0
    fi

    # License 签发时间不应早于系统启动时间 (加上 NTP 漂移容差)
    # 即: license_timestamp 应 <= boot_epoch + drift_tolerance
    local earliest_valid=$((boot_epoch + _LICENSE_TIME_DRIFT_TOLERANCE))

    # 同时检测: 当前时间不应早于 License 签发时间 (减去 NTP 漂移容差)
    local latest_valid=$((license_timestamp - _LICENSE_TIME_DRIFT_TOLERANCE))

    if [[ "$current_epoch" -lt "$latest_valid" ]]; then
        _lc_print_error "检测到时间回拨: 当前时间早于 License 签发时间"
        return 1
    fi

    return 0
}

# ============================================================================
# LC-007: 防盗版 — 黑名单检查
# ============================================================================
# 检查当前设备指纹是否在黑名单中
# 返回: 0=不在黑名单, 1=在黑名单中
_lc_check_blacklist() {
    if [[ ! -f "$_BLACKLIST_FILE" ]]; then
        return 0
    fi

    # 确保已采集指纹
    if [[ -z "${HW_FINGERPRINT:-}" ]]; then
        hw_collect_fingerprint &>/dev/null
    fi

    if [[ -z "${HW_FINGERPRINT:-}" ]]; then
        return 0
    fi

    # 检查指纹是否在黑名单中 (每行一个指纹)
    if grep -qx "${HW_FINGERPRINT}" "$_BLACKLIST_FILE" 2>/dev/null; then
        _lc_print_error "设备已被列入黑名单"
        return 1
    fi

    return 0
}

# ============================================================================
# LC-007: 防盗版 — 防篡改检测
# ============================================================================
# 比较当前硬件指纹与 License 中存储的指纹
# 返回: 0=一致, 1=不一致
_lc_check_tamper() {
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        return 1
    fi

    local license_content
    license_content="$(cat "$_LICENSE_FILE" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        return 1
    fi

    local stored_fingerprint
    stored_fingerprint="$(_lc_parse_field "$license_content" "FINGERPRINT")"
    if [[ -z "$stored_fingerprint" ]]; then
        return 1
    fi

    # 确保已采集当前指纹
    if [[ -z "${HW_FINGERPRINT:-}" ]]; then
        hw_collect_fingerprint &>/dev/null
    fi

    if [[ -z "${HW_FINGERPRINT:-}" ]]; then
        _lc_print_error "无法采集当前硬件指纹"
        return 1
    fi

    if [[ "$HW_FINGERPRINT" != "$stored_fingerprint" ]]; then
        _lc_print_error "硬件指纹不一致，检测到硬件变更"
        return 1
    fi

    return 0
}

# ============================================================================
# LC-003: 离线激活 — 导出设备指纹
# ============================================================================
# 将设备硬件指纹导出到指定文件
# 参数: $1=输出文件路径
# 返回: 0=成功, 1=失败
license_export_fingerprint() {
    local output_path="${1:-}"

    if [[ -z "$output_path" ]]; then
        _lc_print_error "请指定指纹导出文件路径"
        return 1
    fi

    # 确保已采集指纹
    if [[ -z "${HW_FINGERPRINT:-}" ]]; then
        hw_collect_fingerprint &>/dev/null
    fi

    if [[ -z "${HW_FINGERPRINT:-}" ]]; then
        _lc_print_error "无法采集硬件指纹，请确保以 root 权限运行"
        return 1
    fi

    # 导出指纹信息
    local export_content
    export_content="FINGERPRINT=${HW_FINGERPRINT}"
    export_content="${export_content}"$'\n'"TIMESTAMP=$(_lc_current_epoch)"

    if echo "$export_content" > "$output_path" 2>/dev/null; then
        chmod 644 "$output_path" 2>/dev/null
        _lc_print_ok "设备指纹已导出到: ${output_path}"
        _lc_print_info "请将此文件发送给供应商以获取 License"
        return 0
    else
        _lc_print_error "无法写入指纹文件: ${output_path}"
        return 1
    fi
}

# ============================================================================
# LC-003: 离线激活 — 导入 License 文件
# ============================================================================
# 验证并导入 License 文件
# 参数: $1=License 文件路径
# 返回: 0=成功, 1=失败
license_import() {
    local license_file="${1:-}"

    if [[ -z "$license_file" ]]; then
        _lc_print_error "请指定 License 文件路径"
        return 1
    fi

    if [[ ! -f "$license_file" ]]; then
        _lc_print_error "License 文件不存在: ${license_file}"
        return 1
    fi

    # 读取并解码 License 文件
    local license_content
    license_content="$(cat "$license_file" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        _lc_print_error "License 文件格式无效 (无法解码)"
        return 1
    fi

    # 验证必要字段
    local fp ver expiry vm_limit app_limit signature timestamp
    fp="$(_lc_parse_field "$license_content" "FINGERPRINT")"
    ver="$(_lc_parse_field "$license_content" "VERSION")"
    expiry="$(_lc_parse_field "$license_content" "EXPIRY")"
    vm_limit="$(_lc_parse_field "$license_content" "VM_LIMIT")"
    app_limit="$(_lc_parse_field "$license_content" "APP_LIMIT")"
    signature="$(_lc_parse_field "$license_content" "SIGNATURE")"
    timestamp="$(_lc_parse_field "$license_content" "TIMESTAMP")"

    if [[ -z "$fp" || -z "$ver" || -z "$expiry" || -z "$signature" ]]; then
        _lc_print_error "License 文件缺少必要字段"
        return 1
    fi

    # 验证版本类型
    local version_valid="no"
    local v
    for v in "${_LICENSE_VERSIONS[@]}"; do
        if [[ "$ver" == "$v" ]]; then
            version_valid="yes"
            break
        fi
    done
    if [[ "$version_valid" == "no" ]]; then
        _lc_print_error "无效的 License 版本类型: ${ver}"
        return 1
    fi

    # 验证签名: 重新计算签名并与文件中的签名比对
    # 签名内容 = 所有字段除 SIGNATURE 行
    local sign_content
    sign_content="$(echo "$license_content" | grep -v "^SIGNATURE=" | sort)"
    local computed_sig
    computed_sig="$(_lc_compute_signature "$sign_content")"

    if [[ "$signature" != "$computed_sig" ]]; then
        _lc_print_error "License 签名验证失败，文件可能已被篡改"
        return 1
    fi

    # 确保已采集当前指纹
    if [[ -z "${HW_FINGERPRINT:-}" ]]; then
        hw_collect_fingerprint &>/dev/null
    fi

    # 验证硬件指纹匹配
    if [[ -n "${HW_FINGERPRINT:-}" && "$HW_FINGERPRINT" != "$fp" ]]; then
        _lc_print_error "License 与当前设备不匹配 (指纹不一致)"
        _lc_print_info "此 License 绑定的设备指纹: ${fp}"
        _lc_print_info "当前设备指纹: ${HW_FINGERPRINT}"
        return 1
    fi

    # 检查是否在黑名单中
    if ! _lc_check_blacklist; then
        return 1
    fi

    # 确保 License 目录存在
    _lc_ensure_dir

    # 写入 License 文件 (base64 编码)
    local encoded_content
    encoded_content="$(echo "$license_content" | base64 -w 0)"

    if echo "$encoded_content" > "$_LICENSE_FILE" 2>/dev/null; then
        chmod 600 "$_LICENSE_FILE" 2>/dev/null
        _lc_print_ok "License 导入成功"
        _lc_print_info "版本: ${ver}"
        _lc_print_info "到期: ${expiry}"
        _lc_print_info "虚拟机限制: ${vm_limit:-无限制}"
        _lc_print_info "应用限制: ${app_limit:-无限制}"
        return 0
    else
        _lc_print_error "无法写入 License 文件: ${_LICENSE_FILE}"
        return 1
    fi
}

# ============================================================================
# LC-004: 三层验证 — License 有效性检查
# ============================================================================
# 检查 License 是否有效
# 验证: 文件存在 -> 签名有效 -> 指纹匹配 -> 未过期 -> 时间回拨 -> 黑名单
# 返回: 0=有效, 1=无效/过期/未激活
license_check() {
    # 1. 检查 License 文件是否存在
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        _lc_print_error "License 未激活，请先导入 License 文件"
        return 1
    fi

    # 2. 解码 License 文件
    local license_content
    license_content="$(cat "$_LICENSE_FILE" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        _lc_print_error "License 文件损坏或格式无效"
        return 1
    fi

    # 3. 提取字段
    local fp ver expiry signature
    fp="$(_lc_parse_field "$license_content" "FINGERPRINT")"
    ver="$(_lc_parse_field "$license_content" "VERSION")"
    expiry="$(_lc_parse_field "$license_content" "EXPIRY")"
    signature="$(_lc_parse_field "$license_content" "SIGNATURE")"

    if [[ -z "$fp" || -z "$ver" || -z "$expiry" || -z "$signature" ]]; then
        _lc_print_error "License 文件字段不完整"
        return 1
    fi

    # 4. 验证签名
    local sign_content
    sign_content="$(echo "$license_content" | grep -v "^SIGNATURE=" | sort)"
    local computed_sig
    computed_sig="$(_lc_compute_signature "$sign_content")"

    if [[ "$signature" != "$computed_sig" ]]; then
        _lc_print_error "License 签名无效，文件可能已被篡改"
        return 1
    fi

    # 5. 验证硬件指纹匹配
    if ! _lc_check_tamper; then
        return 1
    fi

    # 6. 检查过期时间 (enterprise 版本不过期)
    if [[ "$ver" != "enterprise" ]]; then
        local expiry_epoch current_epoch
        expiry_epoch="$(_lc_wall_to_epoch "$expiry")"
        current_epoch="$(_lc_current_epoch)"

        if [[ "$expiry_epoch" -eq 0 ]]; then
            _lc_print_error "License 过期日期格式无效: ${expiry}"
            return 1
        fi

        if [[ "$current_epoch" -gt "$expiry_epoch" ]]; then
            _lc_print_error "License 已过期 (到期日: ${expiry})"
            return 1
        fi
    fi

    # 7. 时间回拨检测 (LC-007)
    if ! _lc_check_time_rollback; then
        return 1
    fi

    # 8. 黑名单检查 (LC-007)
    if ! _lc_check_blacklist; then
        return 1
    fi

    return 0
}

# ============================================================================
# LC-005: 静默硬件验证 (守护进程调用)
# ============================================================================
# 静默执行验证，仅通过日志记录结果
# 返回: 0=有效, 1=无效
license_silent_check() {
    local result

    if license_check &>/dev/null; then
        # 记录日志 (如果 logger.sh 已加载)
        if declare -f log_info &>/dev/null; then
            log_info "license" "License 定期验证通过"
        fi
        return 0
    else
        # 记录日志
        if declare -f log_error &>/dev/null; then
            log_error "license" "License 定期验证失败，License 可能已失效"
        fi
        return 1
    fi
}

# ============================================================================
# LC-006: 版本管理 — 获取版本信息
# ============================================================================
# 输出当前 License 的版本信息
# 格式:
#   VERSION=<版本>
#   EXPIRY=<YYYY-MM-DD|lifetime>
#   VM_LIMIT=<N>
#   APP_LIMIT=<N|unlimited>
#   STATUS=<valid|expired|unactivated>
# 返回: 0=已激活, 1=未激活
license_get_version() {
    # 检查 License 文件是否存在
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        echo "STATUS=unactivated"
        echo "VERSION=none"
        echo "EXPIRY=N/A"
        echo "VM_LIMIT=0"
        echo "APP_LIMIT=0"
        return 1
    fi

    # 解码 License 文件
    local license_content
    license_content="$(cat "$_LICENSE_FILE" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        echo "STATUS=unactivated"
        echo "VERSION=none"
        echo "EXPIRY=N/A"
        echo "VM_LIMIT=0"
        echo "APP_LIMIT=0"
        return 1
    fi

    local ver expiry vm_limit app_limit
    ver="$(_lc_parse_field "$license_content" "VERSION")"
    expiry="$(_lc_parse_field "$license_content" "EXPIRY")"
    vm_limit="$(_lc_parse_field "$license_content" "VM_LIMIT")"
    app_limit="$(_lc_parse_field "$license_content" "APP_LIMIT")"

    # 判断状态
    local status="valid"
    if [[ "$ver" != "enterprise" ]]; then
        local expiry_epoch current_epoch
        expiry_epoch="$(_lc_wall_to_epoch "$expiry")"
        current_epoch="$(_lc_current_epoch)"
        if [[ "$current_epoch" -gt "$expiry_epoch" ]]; then
            status="expired"
        fi
    fi

    # enterprise 版本显示 lifetime
    if [[ "$ver" == "enterprise" ]]; then
        expiry="lifetime"
    fi

    echo "STATUS=${status}"
    echo "VERSION=${ver}"
    echo "EXPIRY=${expiry}"
    echo "VM_LIMIT=${vm_limit:-0}"
    echo "APP_LIMIT=${app_limit:-unlimited}"

    if [[ "$status" == "valid" ]]; then
        return 0
    else
        return 1
    fi
}

# ============================================================================
# LC-006: 版本管理 — 获取应用数量限制
# ============================================================================
# 返回最大应用数量
# 输出: 数字 (-1 表示无限制)
# 返回: 0=成功
license_get_app_limit() {
    # 检查 License 文件是否存在
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        echo "0"
        return 1
    fi

    local license_content
    license_content="$(cat "$_LICENSE_FILE" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        echo "0"
        return 1
    fi

    local ver app_limit
    ver="$(_lc_parse_field "$license_content" "VERSION")"
    app_limit="$(_lc_parse_field "$license_content" "APP_LIMIT")"

    # unlimited 或 enterprise 返回 -1
    if [[ "$app_limit" == "unlimited" || "$ver" == "enterprise" ]]; then
        echo "-1"
        return 0
    fi

    # 如果 APP_LIMIT 未设置，根据版本返回默认值
    if [[ -z "$app_limit" ]]; then
        case "$ver" in
            trial)
                echo "$_LICENSE_TRIAL_APP_LIMIT"
                ;;
            standard|batch)
                echo "-1"
                ;;
            enterprise)
                echo "-1"
                ;;
            *)
                echo "0"
                return 1
                ;;
        esac
        return 0
    fi

    echo "$app_limit"
    return 0
}

# ============================================================================
# LC-006: 版本管理 — 获取虚拟机数量限制
# ============================================================================
# 返回最大虚拟机数量
# 输出: 数字 (-1 表示无限制)
# 返回: 0=成功
license_get_vm_limit() {
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        echo "0"
        return 1
    fi

    local license_content
    license_content="$(cat "$_LICENSE_FILE" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        echo "0"
        return 1
    fi

    local vm_limit
    vm_limit="$(_lc_parse_field "$license_content" "VM_LIMIT")"

    if [[ -z "$vm_limit" ]]; then
        echo "-1"
        return 0
    fi

    echo "$vm_limit"
    return 0
}

# ============================================================================
# 辅助函数 — 生成 License 文件 (供应商端使用)
# ============================================================================
# 此函数仅供供应商生成 License 文件时使用，不部署到客户端
# 参数:
#   $1=指纹, $2=版本(trial/standard/enterprise/batch)
#   $3=过期日期(YYYY-MM-DD), $4=VM限制, $5=应用限制(N/unlimited)
# 输出: License 文件内容 (base64 编码)
license_generate() {
    local fp="${1:-}"
    local ver="${2:-}"
    local expiry="${3:-}"
    local vm_limit="${4:-1}"
    local app_limit="${5:-unlimited}"

    if [[ -z "$fp" || -z "$ver" || -z "$expiry" ]]; then
        _lc_print_error "缺少必要参数: license_generate <指纹> <版本> <过期日期> [VM限制] [应用限制]"
        return 1
    fi

    # 验证版本类型
    local version_valid="no"
    local v
    for v in "${_LICENSE_VERSIONS[@]}"; do
        if [[ "$ver" == "$v" ]]; then
            version_valid="yes"
            break
        fi
    done
    if [[ "$version_valid" == "no" ]]; then
        _lc_print_error "无效的版本类型: ${ver}"
        return 1
    fi

    local timestamp
    timestamp="$(_lc_current_epoch)"

    # 构建 License 内容 (不含签名)
    local content=""
    content="${content}APP_LIMIT=${app_limit}"$'\n'
    content="${content}EXPIRY=${expiry}"$'\n'
    content="${content}FINGERPRINT=${fp}"$'\n'
    content="${content}TIMESTAMP=${timestamp}"$'\n'
    content="${content}VERSION=${ver}"$'\n'
    content="${content}VM_LIMIT=${vm_limit}"

    # 计算签名 (对排序后的字段签名)
    local sign_content signature
    sign_content="$(echo "$content" | sort)"
    signature="$(_lc_compute_signature "$sign_content")"

    # 添加签名
    content="${content}"$'\n'"SIGNATURE=${signature}"

    # Base64 编码输出
    echo "$content" | base64 -w 0
    echo ""
}

# ============================================================================
# 辅助函数 — 注销 License
# ============================================================================
# 删除当前设备的 License 文件
# 返回: 0=成功, 1=失败
license_revoke() {
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        _lc_print_warn "License 文件不存在，无需注销"
        return 0
    fi

    if rm -f "$_LICENSE_FILE" 2>/dev/null; then
        _lc_print_ok "License 已注销"
        return 0
    else
        _lc_print_error "无法删除 License 文件，请检查权限"
        return 1
    fi
}

# ============================================================================
# 辅助函数 — 显示 License 状态
# ============================================================================
# 打印当前 License 状态的详细信息
# 返回: 0=有效, 1=无效
license_show_status() {
    echo "========================================"
    echo "  License 授权状态"
    echo "========================================"
    echo ""

    # 检查文件
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        echo "状态:   未激活"
        echo "说明:   请先导入 License 文件"
        echo ""
        echo "  1. 运行 license_export_fingerprint <文件路径> 导出设备指纹"
        echo "  2. 将指纹文件发送给供应商"
        echo "  3. 收到 License 文件后运行 license_import <文件路径>"
        echo ""
        echo "========================================"
        return 1
    fi

    # 解码 License
    local license_content
    license_content="$(cat "$_LICENSE_FILE" 2>/dev/null | base64 -d 2>/dev/null)"
    if [[ -z "$license_content" ]]; then
        echo "状态:   文件损坏"
        echo ""
        echo "========================================"
        return 1
    fi

    local fp ver expiry vm_limit app_limit timestamp signature
    fp="$(_lc_parse_field "$license_content" "FINGERPRINT")"
    ver="$(_lc_parse_field "$license_content" "VERSION")"
    expiry="$(_lc_parse_field "$license_content" "EXPIRY")"
    vm_limit="$(_lc_parse_field "$license_content" "VM_LIMIT")"
    app_limit="$(_lc_parse_field "$license_content" "APP_LIMIT")"
    timestamp="$(_lc_parse_field "$license_content" "TIMESTAMP")"
    signature="$(_lc_parse_field "$license_content" "SIGNATURE")"

    # 版本中文名
    local ver_name
    case "$ver" in
        trial)      ver_name="试用版 (Trial)" ;;
        standard)   ver_name="标准版 (Standard)" ;;
        enterprise) ver_name="企业版 (Enterprise)" ;;
        batch)      ver_name="批量版 (Batch)" ;;
        *)          ver_name="未知 (${ver})" ;;
    esac

    echo "版本:   ${ver_name}"
    echo "到期:   ${expiry}"
    echo "VM限制: ${vm_limit:-无限制}"
    echo "应用限制: ${app_limit:-无限制}"
    echo "指纹:   ${fp}"
    echo ""

    # 验证
    if license_check &>/dev/null; then
        echo -e "状态:   ${GREEN:-}有效${NC:-}"
    else
        echo -e "状态:   ${RED:-}无效或已过期${NC:-}"
    fi

    echo ""
    echo "========================================"
}
