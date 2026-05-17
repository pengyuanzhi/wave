#!/bin/bash
# ============================================================================
# lib/hardware.sh — 海光(Hygon)硬件检测共享库
# ============================================================================
# 功能:
#   HW-001: CPU 自动检测 (型号/核心/频率/代数/虚拟化)
#   HW-002: 虚拟化状态检查 (AMD-V/svm)
#   HW-003: 硬件指纹采集 (CPU序列号/主板序列号/磁盘ID/MAC/SHA256指纹)
#   HW-004: 硬件兼容性检查 (CPU型号/系统版本/内存/磁盘)
#
# 使用方式:
#   source /opt/wave/lib/hardware.sh
#   hw_detect_cpu          # 执行后 HW_CPU_MODEL 等变量可用
#   hw_check_virt          # 返回 0=已启用 1=未启用
#   hw_collect_fingerprint # 执行后 HW_FINGERPRINT 等变量可用
#   hw_check_compatibility # 返回 0=通过 1=不通过
# ============================================================================

# 防止重复加载
if [[ -n "${_HW_SH_LOADED:-}" ]]; then
    return 0
fi
_HW_SH_LOADED=1

# ============================================================================
# 内部常量
# ============================================================================

# 脚本所在目录（用于定位配置文件）
_HW_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_HW_ROOT_DIR="$(dirname "${_HW_LIB_DIR}")"
_HW_CPU_LIST_CONF="${_HW_ROOT_DIR}/etc/hygon-cpu-list.conf"

# 兼容性检查阈值
_HW_MIN_OPENEULER_VERSION="22.03"
_HW_MIN_RAM_GB=8
_HW_MIN_DISK_GB=100

# ============================================================================
# 内部辅助函数
# ============================================================================

# _hw_print_info — 打印信息消息
# 参数: $1=消息文本
_hw_print_info() {
    if [[ -n "${BLUE:-}" && -n "${NC:-}" ]]; then
        echo -e "${BLUE}[HW]${NC} $1"
    else
        echo "[HW] $1"
    fi
}

# _hw_print_ok — 打印成功消息
# 参数: $1=消息文本
_hw_print_ok() {
    if [[ -n "${GREEN:-}" && -n "${NC:-}" ]]; then
        echo -e "${GREEN}[HW] ✓${NC} $1"
    else
        echo "[HW] OK: $1"
    fi
}

# _hw_print_warn — 打印警告消息
# 参数: $1=消息文本
_hw_print_warn() {
    if [[ -n "${YELLOW:-}" && -n "${NC:-}" ]]; then
        echo -e "${YELLOW}[HW] ⚠${NC} $1"
    else
        echo "[HW] WARN: $1"
    fi
}

# _hw_print_error — 打印错误消息
# 参数: $1=消息文本
_hw_print_error() {
    if [[ -n "${RED:-}" && -n "${NC:-}" ]]; then
        echo -e "${RED}[HW] ✗${NC} $1"
    else
        echo "[HW] ERROR: $1"
    fi
}

# _hw_is_root — 检查是否为 root 用户
# 返回: 0=root, 1=非root
_hw_is_root() {
    [[ "$(id -u)" -eq 0 ]]
}

# _hw_detect_generation — 根据 CPU 型号推断海光代数
# 参数: $1=CPU 型号字符串
# 输出: 代数标识 (3/4/5/unknown)
_hw_detect_generation() {
    local model="$1"

    # 新命名格式: C86-3G / C86-4G / C86-5G（数字即代数）
    if echo "$model" | grep -qE 'C86-[0-9]G'; then
        echo "$model" | sed -n 's/.*C86-\([0-9]\)G.*/\1/p'
        return
    fi

    # 第五代: C86 5000/7000 系列
    if echo "$model" | grep -qE 'C86 [57][0-9]{3}'; then
        echo "5"
        return
    fi

    # 第四代: C86 3000 系列
    if echo "$model" | grep -qE 'C86 3[0-9]{3}'; then
        echo "4"
        return
    fi

    # 第三代: C86 2000 系列
    if echo "$model" | grep -qE 'C86 2[0-9]{3}'; then
        echo "3"
        return
    fi

    # 通用海光 CPU（无法确定代数）
    if echo "$model" | grep -qi 'hygon'; then
        echo "unknown"
        return
    fi

    echo "unknown"
}

# ============================================================================
# HW-001: CPU 自动检测
# ============================================================================
# 检测海光 CPU 型号、核心数、频率、代数、虚拟化状态、线程数、缓存
# 结果写入全局变量:
#   HW_CPU_MODEL      — CPU 型号名称
#   HW_CPU_CORES      — CPU 物理核心数
#   HW_CPU_THREADS    — CPU 逻辑线程数
#   HW_THREADS_PER_CORE — 每核心线程数
#   HW_SOCKETS        — CPU 插槽数
#   HW_CPU_FREQ       — CPU 当前频率 (MHz)
#   HW_CPU_FREQ_MAX   — CPU 最大频率 (MHz)
#   HW_CPU_FREQ_MIN   — CPU 最小频率 (MHz)
#   HW_L1D_CACHE      — L1 数据缓存
#   HW_L1I_CACHE      — L1 指令缓存
#   HW_L2_CACHE       — L2 缓存
#   HW_L3_CACHE       — L3 缓存
#   HW_CPU_GEN        — 海光代数 (3/4/5/unknown)
#   HW_VIRT_ENABLED   — 虚拟化是否启用 (yes/no)
#   HW_TOTAL_MEM_GB   — 总内存 (GB)
# 返回: 0=成功, 1=检测失败
hw_detect_cpu() {
    # 重置输出变量
    HW_CPU_MODEL=""
    HW_CPU_CORES=""
    HW_CPU_THREADS=""
    HW_THREADS_PER_CORE=""
    HW_SOCKETS=""
    HW_CPU_FREQ=""
    HW_CPU_FREQ_MAX=""
    HW_CPU_FREQ_MIN=""
    HW_L1D_CACHE=""
    HW_L1I_CACHE=""
    HW_L2_CACHE=""
    HW_L3_CACHE=""
    HW_CPU_GEN=""
    HW_VIRT_ENABLED=""
    HW_TOTAL_MEM_GB=""

    # 检查 lscpu 是否可用
    if ! command -v lscpu &>/dev/null; then
        _hw_print_error "lscpu 命令不可用，无法检测 CPU 信息"
        return 1
    fi

    # 强制使用英文 locale，确保字段名称可预测
    local lscpu_output
    lscpu_output="$(LANG=C LC_ALL=C lscpu 2>/dev/null)"
    if [[ -z "$lscpu_output" ]]; then
        _hw_print_error "lscpu 执行失败，无法获取 CPU 信息"
        return 1
    fi

    # CPU 型号
    HW_CPU_MODEL="$(echo "$lscpu_output" | grep -m1 'Model name:' | sed 's/Model name:\s*//')"
    if [[ -z "$HW_CPU_MODEL" ]]; then
        _hw_print_error "无法获取 CPU 型号"
        return 1
    fi

    # CPU 插槽数
    HW_SOCKETS="$(echo "$lscpu_output" | grep -m1 'Socket(s):' | sed 's/Socket(s):\s*//')"
    [[ -z "$HW_SOCKETS" ]] && HW_SOCKETS="1"

    # 每核心线程数
    HW_THREADS_PER_CORE="$(echo "$lscpu_output" | grep -m1 'Thread(s) per core:' | sed 's/Thread(s) per core:\s*//')"
    [[ -z "$HW_THREADS_PER_CORE" ]] && HW_THREADS_PER_CORE="1"

    # CPU 物理核心数 (Core(s) per socket * Socket(s))
    local cores_per_socket
    cores_per_socket="$(echo "$lscpu_output" | grep -m1 'Core(s) per socket:' | sed 's/Core(s) per socket:\s*//')"
    if [[ -n "$cores_per_socket" && -n "$HW_SOCKETS" ]]; then
        HW_CPU_CORES=$((cores_per_socket * HW_SOCKETS))
    else
        # 回退: 总线程数 / 每核线程数
        local total_cpus
        total_cpus="$(echo "$lscpu_output" | grep -m1 '^CPU(s):' | sed 's/CPU(s):\s*//')"
        HW_CPU_CORES=$((total_cpus / HW_THREADS_PER_CORE))
    fi

    # CPU 逻辑线程数
    HW_CPU_THREADS="$(echo "$lscpu_output" | grep -m1 '^CPU(s):' | sed 's/CPU(s):\s*//')"
    [[ -z "$HW_CPU_THREADS" ]] && HW_CPU_THREADS="$HW_CPU_CORES"

    # CPU 标称频率 (BIOS 报告的最大频率)
    HW_CPU_FREQ="$(echo "$lscpu_output" | grep -m1 'CPU max MHz:' | sed 's/CPU max MHz:\s*//')"
    # 回退: 从型号名称中提取频率（如含 3.5GHz 等字样）
    if [[ -z "$HW_CPU_FREQ" ]]; then
        local freq_from_model
        freq_from_model="$(echo "$HW_CPU_MODEL" | grep -oE '[0-9]+\.[0-9]+GHz' | head -1 | sed 's/GHz//')"
        if [[ -n "$freq_from_model" ]]; then
            HW_CPU_FREQ="$(awk "BEGIN {printf \"%.0f\", $freq_from_model * 1000}")"
        fi
    fi
    # 最终回退: 从 /proc/cpuinfo 获取当前频率
    if [[ -z "$HW_CPU_FREQ" ]] && [[ -f /proc/cpuinfo ]]; then
        HW_CPU_FREQ="$(grep -m1 'cpu MHz' /proc/cpuinfo | sed 's/cpu MHz\s*:\s*//')"
    fi

    # 缓存信息
    HW_L1D_CACHE="$(echo "$lscpu_output" | grep -m1 'L1d cache:' | sed 's/L1d cache:\s*//')"
    HW_L1I_CACHE="$(echo "$lscpu_output" | grep -m1 'L1i cache:' | sed 's/L1i cache:\s*//')"
    HW_L2_CACHE="$(echo "$lscpu_output" | grep -m1 'L2 cache:' | sed 's/L2 cache:\s*//')"
    HW_L3_CACHE="$(echo "$lscpu_output" | grep -m1 'L3 cache:' | sed 's/L3 cache:\s*//')"

    # 内存总量
    if command -v free &>/dev/null; then
        local mem_kb
        mem_kb="$(free -k 2>/dev/null | grep '^Mem:' | awk '{print $2}')"
        HW_TOTAL_MEM_GB="$(awk "BEGIN {printf \"%.0f\", $mem_kb / 1024 / 1024}")"
    fi

    # 海光 CPU 代数
    HW_CPU_GEN="$(_hw_detect_generation "$HW_CPU_MODEL")"

    # 虚拟化状态
    local virt_line
    virt_line="$(echo "$lscpu_output" | grep -m1 'Virtualization:')"
    if echo "$virt_line" | grep -qi 'amd-v\|yes'; then
        HW_VIRT_ENABLED="yes"
    else
        # 回退: 检查 CPU flags 中是否有 svm
        if echo "$lscpu_output" | grep -qw 'svm'; then
            HW_VIRT_ENABLED="yes"
        else
            HW_VIRT_ENABLED="no"
        fi
    fi

    return 0
}

# ============================================================================
# HW-002: 虚拟化状态检查
# ============================================================================
# 检查硬件虚拟化 (AMD-V/svm) 是否已启用
# 如果未启用，输出 BIOS 设置指引
# 返回: 0=已启用, 1=未启用
hw_check_virt() {
    # 先确保已检测 CPU 信息
    if [[ -z "${HW_VIRT_ENABLED:-}" ]]; then
        hw_detect_cpu &>/dev/null
    fi

    if [[ "$HW_VIRT_ENABLED" == "yes" ]]; then
        _hw_print_ok "硬件虚拟化 (AMD-V/svm) 已启用"
        return 0
    fi

    _hw_print_error "硬件虚拟化 (AMD-V/svm) 未启用"
    echo ""
    _hw_print_info "请在 BIOS 中启用虚拟化支持，步骤如下:"
    echo "  1. 重启计算机，开机时按 Del/F2/F12 进入 BIOS 设置"
    echo "  2. 找到以下选项之一（不同 BIOS 位置可能不同）:"
    echo "     - Advanced -> CPU Configuration -> SVM Mode"
    echo "     - Advanced -> CPU Configuration -> AMD-V"
    echo "     - Security -> Virtualization -> AMD-V"
    echo "     - Chipset -> South Bridge -> SATA/SVM Mode"
    echo "  3. 将该选项设置为 Enabled（启用）"
    echo "  4. 保存并退出 BIOS (通常按 F10)"
    echo "  5. 重新启动系统后再次检查"
    echo ""
    return 1
}

# ============================================================================
# HW-003: 硬件指纹采集
# ============================================================================
# 采集硬件指纹信息:
#   HW_CPU_SERIAL    — CPU 序列号
#   HW_BOARD_SERIAL  — 主板序列号
#   HW_DISK_ID       — 磁盘 ID
#   HW_MAC_ADDR      — MAC 地址
#   HW_FINGERPRINT   — SHA256 综合指纹
#
# 防篡改:
#   - 非 root 用户: 返回空值和错误
#   - root 用户: 可正常采集，运行时可通过 hw_verify_fingerprint() 比对
# 返回: 0=成功, 1=失败(权限不足或采集异常)
hw_collect_fingerprint() {
    # 重置输出变量
    HW_CPU_SERIAL=""
    HW_BOARD_SERIAL=""
    HW_DISK_ID=""
    HW_MAC_ADDR=""
    HW_FINGERPRINT=""

    # 权限检查: dmidecode 需要 root
    if ! _hw_is_root; then
        _hw_print_error "硬件指纹采集需要 root 权限 (dmidecode 需要 root)"
        return 1
    fi

    # 检查必要工具
    if ! command -v dmidecode &>/dev/null; then
        _hw_print_error "dmidecode 命令不可用，无法采集硬件指纹"
        return 1
    fi

    # CPU 序列号
    HW_CPU_SERIAL="$(dmidecode -t processor 2>/dev/null | grep -m1 'ID:' | sed 's/.*ID:\s*//; s/\s//g')"
    if [[ -z "$HW_CPU_SERIAL" ]]; then
        _hw_print_warn "无法获取 CPU 序列号"
    fi

    # 主板序列号
    HW_BOARD_SERIAL="$(dmidecode -t baseboard 2>/dev/null | grep -m1 'Serial Number:' | sed 's/.*Serial Number:\s*//')"
    if [[ -z "$HW_BOARD_SERIAL" ]]; then
        _hw_print_warn "无法获取主板序列号"
    fi

    # 磁盘 ID (取第一个非回环设备的磁盘序列号)
    if command -v lsblk &>/dev/null; then
        local first_disk
        first_disk="$(lsblk -ndo NAME,TYPE 2>/dev/null | grep ' disk' | head -1 | awk '{print $1}')"
        if [[ -n "$first_disk" ]]; then
            HW_DISK_ID="$(lsblk -ndo SERIAL "/dev/${first_disk}" 2>/dev/null || echo "")"
        fi
    fi
    if [[ -z "$HW_DISK_ID" ]]; then
        _hw_print_warn "无法获取磁盘序列号"
    fi

    # MAC 地址 (取第一个非回环、已启用的物理网卡)
    if command -v ip &>/dev/null; then
        HW_MAC_ADDR="$(ip link show 2>/dev/null | grep -A1 -E '^[0-9]+: (eth|en|ens|wlan|wl)' | grep 'link/ether' | head -1 | awk '{print $2}')"
    fi
    if [[ -z "$HW_MAC_ADDR" ]]; then
        _hw_print_warn "无法获取 MAC 地址"
    fi

    # 生成 SHA256 综合指纹
    local combined
    combined="${HW_CPU_SERIAL:-NONE}|${HW_BOARD_SERIAL:-NONE}|${HW_DISK_ID:-NONE}|${HW_MAC_ADDR:-NONE}"

    if command -v sha256sum &>/dev/null; then
        HW_FINGERPRINT="$(echo -n "$combined" | sha256sum | awk '{print $1}')"
    elif command -v openssl &>/dev/null; then
        HW_FINGERPRINT="$(echo -n "$combined" | openssl dgst -sha256 | awk '{print $NF}')"
    else
        _hw_print_error "sha256sum 和 openssl 均不可用，无法生成指纹"
        return 1
    fi

    return 0
}

# hw_verify_fingerprint — 运行时比对指纹，检测篡改
# 参数: $1=之前保存的指纹字符串 (可选，如不提供则使用 HW_FINGERPRINT)
# 返回: 0=一致, 1=不一致或无法验证
hw_verify_fingerprint() {
    local expected_fingerprint="${1:-${HW_FINGERPRINT:-}}"

    if [[ -z "$expected_fingerprint" ]]; then
        _hw_print_error "没有可比对的历史指纹"
        return 1
    fi

    # 临时保存当前指纹
    local old_fingerprint="${HW_FINGERPRINT:-}"

    # 重新采集
    hw_collect_fingerprint &>/dev/null
    if [[ -z "$HW_FINGERPRINT" ]]; then
        _hw_print_error "无法重新采集指纹进行比对"
        return 1
    fi

    if [[ "$HW_FINGERPRINT" == "$expected_fingerprint" ]]; then
        _hw_print_ok "硬件指纹验证通过"
        return 0
    else
        _hw_print_error "硬件指纹不一致，检测到硬件变更"
        return 1
    fi
}

# ============================================================================
# HW-004: 硬件兼容性检查
# ============================================================================
# 检查:
#   1. CPU 型号在海光支持列表中
#   2. openEuler 版本 >= 22.03
#   3. 内存 >= 8GB
#   4. 磁盘可用空间 >= 100GB
# 返回: 0=全部通过, 1=存在不通过项
hw_check_compatibility() {
    local pass_count=0
    local fail_count=0

    _hw_print_info "开始硬件兼容性检查..."
    echo ""

    # --- 检查 1: CPU 型号 ---
    _hw_print_info "[1/4] 检查 CPU 型号兼容性..."
    if [[ -z "${HW_CPU_MODEL:-}" ]]; then
        hw_detect_cpu &>/dev/null
    fi

    local cpu_in_list="no"
    if [[ -f "$_HW_CPU_LIST_CONF" ]]; then
        # 逐行读取配置，跳过注释和空行
        while IFS= read -r pattern || [[ -n "$pattern" ]]; do
            # 跳过注释和空行
            pattern="$(echo "$pattern" | sed 's/#.*//' | xargs)"
            [[ -z "$pattern" ]] && continue

            if echo "$HW_CPU_MODEL" | grep -qE "$pattern"; then
                cpu_in_list="yes"
                break
            fi
        done < "$_HW_CPU_LIST_CONF"
    else
        _hw_print_warn "CPU 支持列表配置文件不存在: $_HW_CPU_LIST_CONF"
    fi

    if [[ "$cpu_in_list" == "yes" ]]; then
        _hw_print_ok "CPU: $HW_CPU_MODEL (海光第${HW_CPU_GEN}代) — 支持"
        ((pass_count++))
    else
        _hw_print_error "CPU: ${HW_CPU_MODEL:-未知} — 不在支持列表中"
        ((fail_count++))
    fi

    # --- 检查 2: 操作系统版本 ---
    _hw_print_info "[2/4] 检查操作系统版本..."
    local os_id os_version
    if [[ -f /etc/os-release ]]; then
        os_id="$(grep '^ID=' /etc/os-release | head -1 | sed 's/ID=//; s/"//g')"
        os_version="$(grep '^VERSION_ID=' /etc/os-release | head -1 | sed 's/VERSION_ID=//; s/"//g')"
    fi

    local os_check_pass="no"
    if [[ "$os_id" == "openEuler" ]]; then
        # 版本比较 (简单的数字比较，支持 22.03, 22.09, 23.03 等格式)
        local ver_major ver_minor req_major req_minor
        ver_major="$(echo "$os_version" | cut -d. -f1)"
        ver_minor="$(echo "$os_version" | cut -d. -f2)"
        req_major="$(echo "$_HW_MIN_OPENEULER_VERSION" | cut -d. -f1)"
        req_minor="$(echo "$_HW_MIN_OPENEULER_VERSION" | cut -d. -f2)"

        ver_minor="${ver_minor:-0}"
        req_minor="${req_minor:-0}"

        if [[ "$ver_major" -gt "$req_major" ]] || \
           { [[ "$ver_major" -eq "$req_major" ]] && [[ "$ver_minor" -ge "$req_minor" ]]; }; then
            os_check_pass="yes"
        fi
    fi

    if [[ "$os_check_pass" == "yes" ]]; then
        _hw_print_ok "操作系统: openEuler $os_version — 满足要求 (>= $_HW_MIN_OPENEULER_VERSION)"
        ((pass_count++))
    else
        if [[ "$os_id" != "openEuler" ]]; then
            _hw_print_error "操作系统: ${os_id:-未知} — 需要 openEuler (>= $_HW_MIN_OPENEULER_VERSION)"
        else
            _hw_print_error "操作系统: openEuler $os_version — 版本过低 (需要 >= $_HW_MIN_OPENEULER_VERSION)"
        fi
        ((fail_count++))
    fi

    # --- 检查 3: 内存大小 ---
    _hw_print_info "[3/4] 检查内存大小..."
    local ram_gb="0"
    if command -v free &>/dev/null; then
        local ram_kb
        ram_kb="$(free -k 2>/dev/null | grep '^Mem:' | awk '{print $2}')"
        ram_gb=$((ram_kb / 1024 / 1024))
    fi

    if [[ "$ram_gb" -ge "$_HW_MIN_RAM_GB" ]]; then
        _hw_print_ok "内存: ${ram_gb}GB — 满足要求 (>= ${_HW_MIN_RAM_GB}GB)"
        ((pass_count++))
    else
        _hw_print_error "内存: ${ram_gb}GB — 不足 (需要 >= ${_HW_MIN_RAM_GB}GB)"
        ((fail_count++))
    fi

    # --- 检查 4: 磁盘可用空间 ---
    _hw_print_info "[4/4] 检查磁盘可用空间..."
    local disk_free_gb="0"
    if command -v df &>/dev/null; then
        local disk_free_kb
        # 获取根分区可用空间
        disk_free_kb="$(df -k --output=avail / 2>/dev/null | tail -1 | xargs)"
        disk_free_gb=$((disk_free_kb / 1024 / 1024))
    fi

    if [[ "$disk_free_gb" -ge "$_HW_MIN_DISK_GB" ]]; then
        _hw_print_ok "磁盘可用空间: ${disk_free_gb}GB — 满足要求 (>= ${_HW_MIN_DISK_GB}GB)"
        ((pass_count++))
    else
        _hw_print_error "磁盘可用空间: ${disk_free_gb}GB — 不足 (需要 >= ${_HW_MIN_DISK_GB}GB)"
        ((fail_count++))
    fi

    # --- 汇总 ---
    echo ""
    if [[ "$fail_count" -eq 0 ]]; then
        _hw_print_ok "兼容性检查全部通过 (${pass_count}/${pass_count})"
        return 0
    else
        _hw_print_error "兼容性检查未通过 (${fail_count} 项不满足)"
        return 1
    fi
}

# ============================================================================
# 便捷函数: 一次性打印所有硬件信息
# ============================================================================
hw_print_info() {
    echo "========================================"
    echo "  海光(Hygon)硬件信息"
    echo "========================================"
    echo ""

    # CPU 信息
    hw_detect_cpu
    echo "CPU 型号:       ${HW_CPU_MODEL:-未知}"
    echo "CPU 插槽:       ${HW_SOCKETS:-未知}"
    echo "每核线程数:     ${HW_THREADS_PER_CORE:-未知}"
    echo "物理核心数:     ${HW_CPU_CORES:-未知}"
    echo "逻辑线程数:     ${HW_CPU_THREADS:-未知}"
    echo "CPU 频率:       ${HW_CPU_FREQ:-未知} MHz (最大 ${HW_CPU_FREQ_MAX:-未知} / 最小 ${HW_CPU_FREQ_MIN:-未知})"
    echo "L1d 缓存:       ${HW_L1D_CACHE:-未知}"
    echo "L1i 缓存:       ${HW_L1I_CACHE:-未知}"
    echo "L2 缓存:        ${HW_L2_CACHE:-未知}"
    echo "L3 缓存:        ${HW_L3_CACHE:-未知}"
    echo "海光代数:       ${HW_CPU_GEN:-未知}"
    echo "虚拟化(AMD-V):  ${HW_VIRT_ENABLED:-未知}"
    echo ""
    echo "内存总量:       ${HW_TOTAL_MEM_GB:-未知} GB"
    echo ""

    # 虚拟化检查
    hw_check_virt
    echo ""

    # 硬件指纹 (需要 root)
    if _hw_is_root; then
        hw_collect_fingerprint
        echo "CPU 序列号:     ${HW_CPU_SERIAL:-未知}"
        echo "主板序列号:     ${HW_BOARD_SERIAL:-未知}"
        echo "磁盘 ID:        ${HW_DISK_ID:-未知}"
        echo "MAC 地址:       ${HW_MAC_ADDR:-未知}"
        echo "硬件指纹:       ${HW_FINGERPRINT:-未知}"
    else
        _hw_print_warn "硬件指纹采集需要 root 权限"
    fi

    echo ""
    echo "========================================"
}
