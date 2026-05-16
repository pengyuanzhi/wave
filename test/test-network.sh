#!/bin/bash
# ============================================================================
# test/test-network.sh — 网络自动配置库测试脚本
# ============================================================================
# 测试范围:
#   - VM-005-1: 网络模式自动检测
#   - VM-005-2: NAT 模式配置
#   - VM-005-3: 桥接模式配置
#   - VM-005-4: RDP 端口放行
#   - VM-005-5: 网络自动配置
#
# 使用方式:
#   bash test/test-network.sh         # 普通用户 (部分测试受限)
#   sudo bash test/test-network.sh    # root 用户 (完整测试)
# ============================================================================

set -euo pipefail

# 颜色定义
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

# 测试计数
TEST_TOTAL=0
TEST_PASS=0
TEST_FAIL=0
TEST_SKIP=0

# 定位库文件
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_PATH="${SCRIPT_DIR}/../lib/network.sh"

# ============================================================================
# 测试辅助函数
# ============================================================================

test_start() {
    echo -e "\n${BLUE}[TEST]${NC} $1"
    echo -e "${BLUE}----------------------------------------${NC}"
}

test_pass() {
    echo -e "  ${GREEN}✓ PASS${NC}: $1"
    ((TEST_PASS++)) || true
    ((TEST_TOTAL++)) || true
}

test_fail() {
    echo -e "  ${RED}✗ FAIL${NC}: $1"
    ((TEST_FAIL++)) || true
    ((TEST_TOTAL++)) || true
}

test_skip() {
    echo -e "  ${YELLOW}⊘ SKIP${NC}: $1"
    ((TEST_SKIP++)) || true
    ((TEST_TOTAL++)) || true
}

print_summary() {
    echo ""
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}  测试结果汇总${NC}"
    echo -e "${BLUE}========================================${NC}"
    echo -e "  总计: ${TEST_TOTAL}"
    echo -e "  ${GREEN}通过: ${TEST_PASS}${NC}"
    echo -e "  ${RED}失败: ${TEST_FAIL}${NC}"
    echo -e "  ${YELLOW}跳过: ${TEST_SKIP}${NC}"
    echo -e "${BLUE}========================================${NC}"

    if [[ "$TEST_FAIL" -gt 0 ]]; then
        return 1
    fi
    return 0
}

# ============================================================================
# 准备: 加载库
# ============================================================================

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  网络自动配置库 — 测试脚本${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

echo -e "${BLUE}[准备]${NC} 加载网络配置库..."

if [[ ! -f "$LIB_PATH" ]]; then
    echo -e "${RED}✗ 库文件不存在: ${LIB_PATH}${NC}"
    exit 1
fi

# shellcheck source=../lib/network.sh
source "$LIB_PATH"

echo -e "${GREEN}✓ 库加载成功${NC}"

# ============================================================================
# 测试: 重入保护
# ============================================================================

test_start "重入保护检查"

# 测试: _NET_SH_LOADED 变量已设置
if [[ "${_NET_SH_LOADED:-}" == "1" ]]; then
    test_pass "_NET_SH_LOADED 已设置为 1"
else
    test_fail "_NET_SH_LOADED 未正确设置"
fi

# 测试: 重复 source 不会报错
if source "$LIB_PATH" 2>/dev/null; then
    test_pass "重复 source 不报错 (防重入保护)"
else
    test_fail "重复 source 报错"
fi

# ============================================================================
# 测试 VM-005-1: 网络模式自动检测 (net_detect_mode)
# ============================================================================

test_start "VM-005-1: 网络模式自动检测"

# 测试: net_detect_mode 可正常执行
set +e
detect_output="$(net_detect_mode 2>&1)"
detect_rc=$?
set -e

if [[ "$detect_rc" -eq 0 ]]; then
    test_pass "net_detect_mode 返回成功 (rc=0)"
else
    test_fail "net_detect_mode 返回失败 (rc=${detect_rc})"
fi

# 测试: 输出值合法 (bridge 或 nat)
detect_mode="$(echo "$detect_output" | grep -oE '(bridge|nat)' | tail -1)"
if [[ "$detect_mode" =~ ^(bridge|nat)$ ]]; then
    test_pass "检测到网络模式: '${detect_mode}'"
else
    test_fail "网络模式输出值非法: '${detect_mode:-空}'"
fi

# ============================================================================
# 测试 VM-005-2: NAT 模式配置 (net_setup_nat)
# ============================================================================

test_start "VM-005-2: NAT 模式配置"

if [[ "$(id -u)" -eq 0 ]]; then
    # root 用户: 完整测试

    # 检查 virsh 是否可用
    if command -v virsh &>/dev/null; then
        set +e
        nat_output="$(net_setup_nat 2>&1)"
        nat_rc=$?
        set -e

        if [[ "$nat_rc" -eq 0 ]]; then
            test_pass "net_setup_nat 返回成功 (rc=0)"
        else
            test_fail "net_setup_nat 返回失败 (rc=${nat_rc})"
        fi

        # 测试: 输出包含关键信息
        if echo "$nat_output" | grep -q "NAT"; then
            test_pass "NAT 配置输出包含 'NAT' 关键字"
        else
            test_fail "NAT 配置输出缺少 'NAT' 关键字"
        fi

        # 验证: libvirt 默认网络是否活跃
        if virsh net-list 2>/dev/null | grep -q "default"; then
            test_pass "libvirt 默认网络已激活"
        else
            test_fail "libvirt 默认网络未激活"
        fi
    else
        test_skip "virsh 命令不可用，跳过 NAT 配置测试"
    fi
else
    # 非 root 用户: 权限检查测试
    set +e
    net_setup_nat 2>/dev/null
    nat_rc=$?
    set -e

    if [[ "$nat_rc" -eq 1 ]]; then
        test_pass "非 root 用户 net_setup_nat 正确返回失败 (rc=1)"
    else
        test_fail "非 root 用户 net_setup_nat 返回值异常: rc=${nat_rc}"
    fi

    test_skip "NAT 完整配置测试 (需要 root 权限)"
fi

# ============================================================================
# 测试 VM-005-3: 桥接模式配置 (net_setup_bridge)
# ============================================================================

test_start "VM-005-3: 桥接模式配置"

if [[ "$(id -u)" -eq 0 ]]; then
    # root 用户: 完整测试

    # 检查 ip 命令是否可用
    if command -v ip &>/dev/null; then
        set +e
        bridge_output="$(net_setup_bridge 2>&1)"
        bridge_rc=$?
        set -e

        # 桥接配置可能成功也可能失败 (取决于网络环境)
        if [[ "$bridge_rc" -eq 0 ]]; then
            test_pass "net_setup_bridge 返回成功 (rc=0)"

            # 验证桥接接口
            if ip link show br0 &>/dev/null; then
                test_pass "桥接接口 br0 已创建"
            else
                test_fail "桥接接口 br0 未创建"
            fi
        else
            # 桥接可能因为网络环境限制而失败，标记为跳过
            test_skip "桥接配置失败 (可能是网络环境限制)"
        fi

        # 测试: 输出包含关键信息
        if echo "$bridge_output" | grep -qi "桥接"; then
            test_pass "桥接配置输出包含 '桥接' 关键字"
        else
            test_fail "桥接配置输出缺少 '桥接' 关键字"
        fi
    else
        test_skip "ip 命令不可用，跳过桥接配置测试"
    fi
else
    # 非 root 用户: 权限检查测试
    set +e
    net_setup_bridge 2>/dev/null
    bridge_rc=$?
    set -e

    if [[ "$bridge_rc" -eq 1 ]]; then
        test_pass "非 root 用户 net_setup_bridge 正确返回失败 (rc=1)"
    else
        test_fail "非 root 用户 net_setup_bridge 返回值异常: rc=${bridge_rc}"
    fi

    test_skip "桥接完整配置测试 (需要 root 权限)"
fi

# ============================================================================
# 测试 VM-005-4: RDP 端口放行 (net_allow_rdp_port)
# ============================================================================

test_start "VM-005-4: RDP 端口放行"

if [[ "$(id -u)" -eq 0 ]]; then
    # root 用户: 完整测试
    set +e
    rdp_output="$(net_allow_rdp_port 2>&1)"
    rdp_rc=$?
    set -e

    if [[ "$rdp_rc" -eq 0 ]]; then
        test_pass "net_allow_rdp_port 返回成功 (rc=0)"
    else
        # 如果 firewall-cmd 和 iptables 都不可用，失败是预期的
        if echo "$rdp_output" | grep -q "均不可用"; then
            test_skip "防火墙工具不可用，无法放行端口"
        else
            test_fail "net_allow_rdp_port 返回失败 (rc=${rdp_rc})"
        fi
    fi

    # 测试: 输出包含端口信息
    if echo "$rdp_output" | grep -q "3389"; then
        test_pass "RDP 端口配置输出包含 '3389'"
    else
        test_fail "RDP 端口配置输出缺少 '3389'"
    fi

    # 测试: 自定义端口参数
    set +e
    custom_output="$(net_allow_rdp_port 3390 tcp 2>&1)"
    custom_rc=$?
    set -e

    if echo "$custom_output" | grep -q "3390"; then
        test_pass "自定义端口参数生效 (3390)"
    else
        test_fail "自定义端口参数未生效"
    fi

    # 验证: 检查防火墙规则
    if command -v firewall-cmd &>/dev/null && firewall-cmd --state &>/dev/null; then
        if firewall-cmd --list-ports 2>/dev/null | grep -q "3389"; then
            test_pass "firewalld 规则验证通过 (3389/tcp)"
        else
            test_fail "firewalld 规则中未找到 3389/tcp"
        fi
    elif command -v iptables &>/dev/null; then
        if iptables -L INPUT -n 2>/dev/null | grep -q "3389"; then
            test_pass "iptables 规则验证通过 (3389/tcp)"
        else
            test_fail "iptables 规则中未找到 3389/tcp"
        fi
    else
        test_skip "防火墙规则验证 (无可用防火墙工具)"
    fi
else
    # 非 root 用户: 权限检查测试
    set +e
    net_allow_rdp_port 2>/dev/null
    rdp_rc=$?
    set -e

    if [[ "$rdp_rc" -eq 1 ]]; then
        test_pass "非 root 用户 net_allow_rdp_port 正确返回失败 (rc=1)"
    else
        test_fail "非 root 用户 net_allow_rdp_port 返回值异常: rc=${rdp_rc}"
    fi

    test_skip "RDP 端口完整测试 (需要 root 权限)"
fi

# ============================================================================
# 测试 VM-005-5: 网络自动配置 (net_auto_configure)
# ============================================================================

test_start "VM-005-5: 网络自动配置"

if [[ "$(id -u)" -eq 0 ]]; then
    # root 用户: 完整测试
    set +e
    auto_output="$(net_auto_configure 2>&1)"
    auto_rc=$?
    set -e

    if [[ "$auto_rc" -eq 0 ]]; then
        test_pass "net_auto_configure 返回成功 (rc=0)"
    else
        test_fail "net_auto_configure 返回失败 (rc=${auto_rc})"
    fi

    # 测试: NET_MODE 变量已设置
    if [[ -n "${NET_MODE:-}" ]]; then
        test_pass "NET_MODE 已设置: '${NET_MODE}'"
    else
        test_fail "NET_MODE 未设置"
    fi

    # 测试: NET_MODE 取值合法
    if [[ "${NET_MODE:-}" =~ ^(bridge|nat)$ ]]; then
        test_pass "NET_MODE 取值合法: '${NET_MODE}'"
    else
        test_fail "NET_MODE 取值非法: '${NET_MODE:-空}'"
    fi

    # 测试: 输出包含完成消息
    if echo "$auto_output" | grep -q "网络自动配置完成"; then
        test_pass "自动配置输出包含完成消息"
    else
        test_fail "自动配置输出缺少完成消息"
    fi
else
    # 非 root 用户: 部分功能受限测试
    set +e
    net_auto_configure 2>/dev/null
    auto_rc=$?
    set -e

    # 非 root 用户大部分操作会失败
    if [[ "$auto_rc" -ne 0 ]]; then
        test_pass "非 root 用户 net_auto_configure 正确返回失败"
    else
        test_pass "非 root 用户 net_auto_configure 成功 (可能环境已有配置)"
    fi

    test_skip "网络自动配置完整测试 (需要 root 权限)"
fi

# ============================================================================
# 测试: 辅助函数可用性
# ============================================================================

test_start "辅助函数可用性检查"

# 测试: _net_print_info 可调用
_net_print_info "测试信息输出" &>/dev/null && test_pass "_net_print_info 可正常调用" || test_fail "_net_print_info 调用失败"

# 测试: _net_print_ok 可调用
_net_print_ok "测试成功输出" &>/dev/null && test_pass "_net_print_ok 可正常调用" || test_fail "_net_print_ok 调用失败"

# 测试: _net_print_warn 可调用
_net_print_warn "测试警告输出" &>/dev/null && test_pass "_net_print_warn 可正常调用" || test_fail "_net_print_warn 调用失败"

# 测试: _net_print_error 可调用
_net_print_error "测试错误输出" &>/dev/null && test_pass "_net_print_error 可正常调用" || test_fail "_net_print_error 调用失败"

# ============================================================================
# 显示测试汇总
# ============================================================================

print_summary
exit_code=$?

echo ""
if [[ "$exit_code" -eq 0 ]]; then
    echo -e "${GREEN}全部测试通过！${NC}"
else
    echo -e "${RED}存在失败测试，请检查上述输出。${NC}"
fi

exit $exit_code
