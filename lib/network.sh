#!/bin/bash
# ============================================================================
# lib/network.sh — 网络自动配置共享库
# ============================================================================
# 功能:
#   VM-005: KVM/libvirt 虚拟机网络自动配置
#     - 网络模式自动检测 (bridge/nat)
#     - NAT 模式配置 (libvirt 默认网络)
#     - 桥接模式配置 (br0 桥接)
#     - RDP 端口放行 (3389/tcp)
#     - 网络自动配置 (根据环境选择最优模式)
#
# 使用方式:
#   source /opt/workspace/lib/network.sh
#   net_detect_mode          # 检测当前网络模式，输出 "bridge" 或 "nat"
#   net_setup_nat            # 配置 NAT 模式
#   net_setup_bridge         # 配置桥接模式
#   net_allow_rdp_port       # 放行 RDP 3389 端口
#   net_auto_configure       # 自动选择最优模式并配置
# ============================================================================

# 防止重复加载
if [[ -n "${_NET_SH_LOADED:-}" ]]; then
    return 0
fi
_NET_SH_LOADED=1

# ============================================================================
# 内部常量
# ============================================================================

# RDP 端口
_NET_RDP_PORT=3389

# libvirt 默认网络名称
_NET_LIBVIRT_DEFAULT_NET="default"

# 桥接接口名称
_NET_BRIDGE_NAME="br0"

# ============================================================================
# 内部辅助函数
# ============================================================================

# _net_print_info — 打印信息消息
# 参数: $1=消息文本
_net_print_info() {
    if [[ -n "${BLUE:-}" && -n "${NC:-}" ]]; then
        echo -e "${BLUE}[NET]${NC} $1"
    else
        echo "[NET] $1"
    fi
}

# _net_print_ok — 打印成功消息
# 参数: $1=消息文本
_net_print_ok() {
    if [[ -n "${GREEN:-}" && -n "${NC:-}" ]]; then
        echo -e "${GREEN}[NET] ✓${NC} $1"
    else
        echo "[NET] OK: $1"
    fi
}

# _net_print_warn — 打印警告消息
# 参数: $1=消息文本
_net_print_warn() {
    if [[ -n "${YELLOW:-}" && -n "${NC:-}" ]]; then
        echo -e "${YELLOW}[NET] ⚠${NC} $1"
    else
        echo "[NET] WARN: $1"
    fi
}

# _net_print_error — 打印错误消息
# 参数: $1=消息文本
_net_print_error() {
    if [[ -n "${RED:-}" && -n "${NC:-}" ]]; then
        echo -e "${RED}[NET] ✗${NC} $1"
    else
        echo "[NET] ERROR: $1"
    fi
}

# _net_is_root — 检查是否为 root 用户
# 返回: 0=root, 1=非root
_net_is_root() {
    [[ "$(id -u)" -eq 0 ]]
}

# _net_cmd_exists — 检查命令是否存在
# 参数: $1=命令名称
# 返回: 0=存在, 1=不存在
_net_cmd_exists() {
    command -v "$1" &>/dev/null
}

# _net_get_primary_nic — 获取主网卡名称
# 输出: 主网卡设备名 (如 eth0, ens33, enp0s3)
_net_get_primary_nic() {
    local nic=""

    # 方法 1: 通过默认路由获取
    if _net_cmd_exists ip; then
        nic="$(ip route show default 2>/dev/null | awk '{print $5}' | head -1)"
    fi

    # 方法 2: 回退到第一个非回环的物理网卡
    if [[ -z "$nic" ]] && _net_cmd_exists ip; then
        nic="$(ip -o link show 2>/dev/null | grep -v 'lo:' | awk -F': ' '{print $2}' | head -1)"
    fi

    echo "${nic}"
}

# _net_is_bridge_active — 检查指定桥接接口是否已激活
# 参数: $1=桥接名称
# 返回: 0=已激活, 1=未激活
_net_is_bridge_active() {
    local bridge_name="${1:-${_NET_BRIDGE_NAME}}"

    if _net_cmd_exists ip; then
        ip link show "$bridge_name" 2>/dev/null | grep -q 'state UP' && return 0
    fi

    if _net_cmd_exists brctl; then
        brctl show "$bridge_name" 2>/dev/null | grep -q "$bridge_name" && return 0
    fi

    return 1
}

# ============================================================================
# VM-005-1: 网络模式自动检测
# ============================================================================
# 检测当前虚拟机网络配置模式
# 判断逻辑:
#   - 如果存在活跃的桥接接口 (br0) 且绑定了物理网卡 -> bridge
#   - 否则 -> nat
# 输出: "bridge" 或 "nat" (通过 echo 输出)
# 返回: 0=成功, 1=检测失败
net_detect_mode() {
    # 检查是否为 root (网络配置通常需要 root)
    if ! _net_is_root; then
        _net_print_warn "网络模式检测建议使用 root 权限"
    fi

    # 检查 ip 命令是否可用
    if ! _net_cmd_exists ip; then
        _net_print_error "ip 命令不可用，无法检测网络模式"
        return 1
    fi

    # 检查是否存在活跃的桥接接口
    if _net_is_bridge_active "$_NET_BRIDGE_NAME"; then
        # 进一步检查桥接是否绑定了物理网卡
        local bridge_nics
        bridge_nics="$(ip link show master "$_NET_BRIDGE_NAME" 2>/dev/null | grep -oE '^[0-9]+: [^:]+' | awk '{print $2}')"

        if [[ -n "$bridge_nics" ]]; then
            _net_print_ok "检测到桥接网络模式 (${_NET_BRIDGE_NAME})"
            echo "bridge"
            return 0
        fi
    fi

    # 也检查 libvirt 创建的网桥 (virbr0 等)
    local libvirt_bridge
    libvirt_bridge="$(ip -o link show 2>/dev/null | grep 'virbr' | awk -F': ' '{print $2}' | head -1)"
    if [[ -n "$libvirt_bridge" ]]; then
        _net_print_ok "检测到 NAT 网络模式 (libvirt 网桥: ${libvirt_bridge})"
        echo "nat"
        return 0
    fi

    # 默认返回 nat
    _net_print_info "未检测到桥接配置，默认使用 NAT 模式"
    echo "nat"
    return 0
}

# ============================================================================
# VM-005-2: NAT 模式配置
# ============================================================================
# 确保 libvirt 默认网络已激活，配置虚拟机使用 NAT 模式
# 步骤:
#   1. 检查 libvirtd 服务状态
#   2. 定义并启动默认网络
#   3. 设置默认网络开机自启
# 返回: 0=成功, 1=失败
net_setup_nat() {
    _net_print_info "开始配置 NAT 网络模式..."

    # 权限检查
    if ! _net_is_root; then
        _net_print_error "NAT 模式配置需要 root 权限"
        return 1
    fi

    # 检查 virsh 命令
    if ! _net_cmd_exists virsh; then
        _net_print_error "virsh 命令不可用，请安装 libvirt-client"
        return 1
    fi

    # 检查 libvirtd 服务
    if _net_cmd_exists systemctl; then
        if ! systemctl is-active --quiet libvirtd 2>/dev/null; then
            _net_print_info "正在启动 libvirtd 服务..."
            if ! systemctl start libvirtd 2>/dev/null; then
                _net_print_error "无法启动 libvirtd 服务"
                return 1
            fi
            _net_print_ok "libvirtd 服务已启动"
        else
            _net_print_ok "libvirtd 服务已在运行"
        fi
    elif _net_cmd_exists service; then
        if ! service libvirtd status &>/dev/null; then
            _net_print_info "正在启动 libvirtd 服务..."
            if ! service libvirtd start 2>/dev/null; then
                _net_print_error "无法启动 libvirtd 服务"
                return 1
            fi
            _net_print_ok "libvirtd 服务已启动"
        else
            _net_print_ok "libvirtd 服务已在运行"
        fi
    else
        _net_print_warn "无法检测 libvirtd 服务状态 (systemctl/service 不可用)"
    fi

    # 检查默认网络是否已定义
    local net_defined="no"
    if virsh net-list --all 2>/dev/null | grep -q "$_NET_LIBVIRT_DEFAULT_NET"; then
        net_defined="yes"
    fi

    # 如果未定义，尝试从默认 XML 定义
    if [[ "$net_defined" == "no" ]]; then
        _net_print_info "默认网络未定义，正在创建..."

        local default_xml
        default_xml="<network>
  <name>default</name>
  <forward mode='nat'/>
  <bridge name='virbr0' stp='on' delay='0'/>
  <ip address='192.168.122.1' netmask='255.255.255.0'>
    <dhcp>
      <range start='192.168.122.2' end='192.168.122.254'/>
    </dhcp>
  </ip>
</network>"

        if ! echo "$default_xml" | virsh net-define /dev/stdin 2>/dev/null; then
            _net_print_error "无法定义默认网络"
            return 1
        fi
        _net_print_ok "默认网络已定义"
    else
        _net_print_ok "默认网络已存在"
    fi

    # 检查默认网络是否已激活
    local net_active="no"
    if virsh net-list 2>/dev/null | grep -q "$_NET_LIBVIRT_DEFAULT_NET"; then
        net_active="yes"
    fi

    # 启动默认网络
    if [[ "$net_active" == "no" ]]; then
        _net_print_info "正在启动默认网络..."
        if ! virsh net-start "$_NET_LIBVIRT_DEFAULT_NET" 2>/dev/null; then
            _net_print_error "无法启动默认网络"
            return 1
        fi
        _net_print_ok "默认网络已启动"
    else
        _net_print_ok "默认网络已在运行"
    fi

    # 设置开机自启
    local net_autostart="no"
    if virsh net-list --all 2>/dev/null | grep "$_NET_LIBVIRT_DEFAULT_NET" | grep -q 'yes'; then
        net_autostart="yes"
    fi

    if [[ "$net_autostart" == "no" ]]; then
        _net_print_info "正在设置默认网络开机自启..."
        if virsh net-autostart "$_NET_LIBVIRT_DEFAULT_NET" 2>/dev/null; then
            _net_print_ok "默认网络已设置开机自启"
        else
            _net_print_warn "无法设置默认网络开机自启"
        fi
    else
        _net_print_ok "默认网络已设置开机自启"
    fi

    _net_print_ok "NAT 网络模式配置完成"
    return 0
}

# ============================================================================
# VM-005-3: 桥接模式配置
# ============================================================================
# 创建 br0 桥接接口并绑定到主网卡
# 支持两种方式: nmcli (NetworkManager) 或 ip 命令 (传统方式)
# 返回: 0=成功, 1=失败
net_setup_bridge() {
    _net_print_info "开始配置桥接网络模式..."

    # 权限检查
    if ! _net_is_root; then
        _net_print_error "桥接模式配置需要 root 权限"
        return 1
    fi

    # 获取主网卡
    local primary_nic
    primary_nic="$(_net_get_primary_nic)"
    if [[ -z "$primary_nic" ]]; then
        _net_print_error "无法检测主网卡"
        return 1
    fi
    _net_print_info "主网卡: ${primary_nic}"

    # 检查桥接是否已存在
    if _net_is_bridge_active "$_NET_BRIDGE_NAME"; then
        _net_print_ok "桥接接口 ${_NET_BRIDGE_NAME} 已存在且处于激活状态"
        return 0
    fi

    # 优先使用 nmcli (NetworkManager)
    if _net_cmd_exists nmcli && systemctl is-active --quiet NetworkManager 2>/dev/null; then
        _net_print_info "使用 NetworkManager (nmcli) 配置桥接..."

        # 创建桥接连接
        if ! nmcli connection show "${_NET_BRIDGE_NAME}" &>/dev/null; then
            _net_print_info "正在创建桥接连接 ${_NET_BRIDGE_NAME}..."
            if ! nmcli connection add type bridge ifname "$_NET_BRIDGE_NAME" con-name "$_NET_BRIDGE_NAME" 2>/dev/null; then
                _net_print_error "创建桥接连接失败"
                return 1
            fi
            _net_print_ok "桥接连接已创建"
        else
            _net_print_ok "桥接连接已存在"
        fi

        # 获取当前主网卡的连接名称
        local nic_connection
        nic_connection="$(nmcli -t -f GENERAL.CONNECTION device show "$primary_nic" 2>/dev/null | cut -d: -f2)"

        if [[ -z "$nic_connection" ]]; then
            _net_print_error "无法获取网卡 ${primary_nic} 的 NetworkManager 连接名称"
            return 1
        fi

        # 检查是否已经桥接
        local existing_bridge
        existing_bridge="$(nmcli -t -f connection.master connection show "$nic_connection" 2>/dev/null | cut -d: -f2)"
        if [[ "$existing_bridge" == "$_NET_BRIDGE_NAME" ]]; then
            _net_print_ok "网卡 ${primary_nic} 已桥接到 ${_NET_BRIDGE_NAME}"
        else
            # 将物理网卡绑定为桥接从属
            _net_print_info "正在将 ${primary_nic} 绑定到桥接 ${_NET_BRIDGE_NAME}..."
            local slave_con_name="bridge-slave-${primary_nic}"

            # 先获取当前连接的 IP 配置信息
            local ipv4_method ipv4_addr ipv4_gw ipv4_dns
            ipv4_method="$(nmcli -t -f ipv4.method connection show "$nic_connection" 2>/dev/null | cut -d: -f2)"
            ipv4_addr="$(nmcli -t -f ipv4.addresses connection show "$nic_connection" 2>/dev/null | cut -d: -f2)"
            ipv4_gw="$(nmcli -t -f ipv4.gateway connection show "$nic_connection" 2>/dev/null | cut -d: -f2)"
            ipv4_dns="$(nmcli -t -f ipv4.dns connection show "$nic_connection" 2>/dev/null | cut -d: -f2)"

            # 删除原有连接的从属
            if nmcli connection show "$slave_con_name" &>/dev/null; then
                nmcli connection delete "$slave_con_name" &>/dev/null || true
            fi

            # 创建桥接从属连接
            if ! nmcli connection add type bridge-slave ifname "$primary_nic" master "$_NET_BRIDGE_NAME" con-name "$slave_con_name" 2>/dev/null; then
                _net_print_error "创建桥接从属连接失败"
                return 1
            fi
            _net_print_ok "网卡 ${primary_nic} 已绑定到桥接"

            # 将原连接的 IP 配置迁移到桥接接口
            if [[ -n "$ipv4_addr" ]]; then
                nmcli connection modify "$_NET_BRIDGE_NAME" ipv4.addresses "$ipv4_addr" 2>/dev/null || true
            fi
            if [[ -n "$ipv4_gw" ]]; then
                nmcli connection modify "$_NET_BRIDGE_NAME" ipv4.gateway "$ipv4_gw" 2>/dev/null || true
            fi
            if [[ -n "$ipv4_dns" ]]; then
                nmcli connection modify "$_NET_BRIDGE_NAME" ipv4.dns "$ipv4_dns" 2>/dev/null || true
            fi
            if [[ "$ipv4_method" == "auto" ]]; then
                nmcli connection modify "$_NET_BRIDGE_NAME" ipv4.method auto 2>/dev/null || true
            else
                nmcli connection modify "$_NET_BRIDGE_NAME" ipv4.method manual 2>/dev/null || true
            fi

            # 激活桥接连接
            _net_print_info "正在激活桥接连接..."
            if ! nmcli connection up "$_NET_BRIDGE_NAME" 2>/dev/null; then
                _net_print_error "激活桥接连接失败"
                return 1
            fi
            _net_print_ok "桥接连接已激活"
        fi

        _net_print_ok "桥接模式配置完成 (NetworkManager)"
        return 0
    fi

    # 回退: 使用 ip 命令配置桥接 (传统方式)
    if _net_cmd_exists ip; then
        _net_print_info "使用 ip 命令配置桥接 (传统方式)..."

        # 创建桥接接口
        if ! ip link show "$_NET_BRIDGE_NAME" &>/dev/null; then
            _net_print_info "正在创建桥接接口 ${_NET_BRIDGE_NAME}..."
            if ! ip link add name "$_NET_BRIDGE_NAME" type bridge 2>/dev/null; then
                _net_print_error "创建桥接接口失败"
                return 1
            fi
            _net_print_ok "桥接接口已创建"
        fi

        # 启用桥接接口
        if ! ip link set "$_NET_BRIDGE_NAME" up 2>/dev/null; then
            _net_print_error "无法激活桥接接口"
            return 1
        fi
        _net_print_ok "桥接接口已激活"

        # 将主网卡加入桥接
        if ! ip link set "$primary_nic" master "$_NET_BRIDGE_NAME" 2>/dev/null; then
            _net_print_error "无法将 ${primary_nic} 加入桥接"
            return 1
        fi
        _net_print_ok "主网卡 ${primary_nic} 已加入桥接"

        _net_print_ok "桥接模式配置完成 (ip 命令)"
        return 0
    fi

    _net_print_error "nmcli 和 ip 命令均不可用，无法配置桥接"
    return 1
}

# ============================================================================
# VM-005-4: RDP 端口放行
# ============================================================================
# 放行 RDP 3389/tcp 端口通过防火墙
# 优先使用 firewall-cmd，回退到 iptables
# 返回: 0=成功, 1=失败
net_allow_rdp_port() {
    local port="${1:-${_NET_RDP_PORT}}"
    local protocol="${2:-tcp}"

    _net_print_info "正在放行 RDP 端口 ${port}/${protocol}..."

    # 权限检查
    if ! _net_is_root; then
        _net_print_error "防火墙配置需要 root 权限"
        return 1
    fi

    # 优先使用 firewall-cmd (firewalld)
    if _net_cmd_exists firewall-cmd; then
        # 检查 firewalld 是否在运行
        if firewall-cmd --state &>/dev/null; then
            _net_print_info "使用 firewall-cmd 配置防火墙规则..."

            # 添加永久规则
            if firewall-cmd --add-port="${port}/${protocol}" --permanent 2>/dev/null; then
                _net_print_ok "永久规则已添加: ${port}/${protocol}"

                # 重载防火墙使规则生效
                if firewall-cmd --reload 2>/dev/null; then
                    _net_print_ok "防火墙规则已重载"
                else
                    _net_print_warn "防火墙重载失败，规则可能未立即生效"
                fi

                # 验证规则是否生效
                if firewall-cmd --list-ports 2>/dev/null | grep -q "${port}/${protocol}"; then
                    _net_print_ok "RDP 端口 ${port}/${protocol} 已成功放行 (firewalld)"
                    return 0
                else
                    _net_print_warn "无法验证规则是否生效，但规则已添加"
                    return 0
                fi
            else
                _net_print_error "firewall-cmd 添加规则失败"
                return 1
            fi
        else
            _net_print_warn "firewalld 服务未运行，尝试 iptables 回退..."
        fi
    fi

    # 回退: 使用 iptables
    if _net_cmd_exists iptables; then
        _net_print_info "使用 iptables 配置防火墙规则..."

        # 检查规则是否已存在
        if iptables -C INPUT -p "$protocol" --dport "$port" -j ACCEPT 2>/dev/null; then
            _net_print_ok "iptables 规则已存在: ${port}/${protocol}"
            return 0
        fi

        # 添加规则
        if iptables -I INPUT -p "$protocol" --dport "$port" -j ACCEPT 2>/dev/null; then
            _net_print_ok "iptables 规则已添加: ${port}/${protocol}"

            # 尝试保存规则
            if _net_cmd_exists iptables-save; then
                if iptables-save &>/dev/null; then
                    _net_print_ok "iptables 规则已保存"
                fi
            fi

            # 如果有 iptables-services，尝试持久化
            if _net_cmd_exists service; then
                service iptables save &>/dev/null || true
            fi

            _net_print_ok "RDP 端口 ${port}/${protocol} 已成功放行 (iptables)"
            return 0
        else
            _net_print_error "iptables 添加规则失败"
            return 1
        fi
    fi

    _net_print_error "firewall-cmd 和 iptables 均不可用，无法配置防火墙"
    return 1
}

# ============================================================================
# VM-005-5: 网络自动配置
# ============================================================================
# 自动检测网络环境，选择最优模式进行配置
# 决策逻辑:
#   1. 如果桥接已配置且活跃 -> 保持 bridge 模式
#   2. 如果存在 libvirt 默认网络 -> 使用 nat 模式
#   3. 否则 -> 配置 NAT 模式 (最简单)
# 配置完成后自动放行 RDP 端口
# 全局变量:
#   NET_MODE — 最终使用的网络模式 ("bridge" 或 "nat")
# 返回: 0=成功, 1=失败
net_auto_configure() {
    NET_MODE=""

    _net_print_info "开始网络自动配置..."
    echo ""

    # 检测当前模式
    local current_mode
    current_mode="$(net_detect_mode 2>/dev/null)"

    if [[ -z "$current_mode" ]]; then
        _net_print_error "无法检测当前网络模式"
        return 1
    fi

    _net_print_info "当前网络模式: ${current_mode}"
    echo ""

    # 决策: 根据当前环境选择配置路径
    if [[ "$current_mode" == "bridge" ]]; then
        # 桥接已配置，验证并放行端口
        _net_print_ok "桥接模式已就绪，无需重新配置"
        NET_MODE="bridge"
    else
        # 尝试配置 NAT 模式
        _net_print_info "正在配置 NAT 网络模式..."
        if net_setup_nat; then
            NET_MODE="nat"
        else
            _net_print_warn "NAT 模式配置失败，尝试桥接模式..."
            if net_setup_bridge; then
                NET_MODE="bridge"
            else
                _net_print_error "NAT 和桥接模式均配置失败"
                return 1
            fi
        fi
    fi

    echo ""

    # 放行 RDP 端口
    if ! net_allow_rdp_port; then
        _net_print_warn "RDP 端口放行失败，可能需要手动配置防火墙"
        # 不返回失败，网络配置本身可能已经成功
    fi

    echo ""
    _net_print_ok "网络自动配置完成，使用模式: ${NET_MODE}"
    return 0
}
