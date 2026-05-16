#!/bin/bash
# ============================================================================
# test/test-hardware.sh — 海光硬件检测库测试脚本
# ============================================================================
# 测试范围:
#   - HW-001: CPU 自动检测
#   - HW-002: 虚拟化状态检查
#   - HW-003: 硬件指纹采集与一致性
#   - HW-004: 硬件兼容性检查
#
# 使用方式:
#   bash test/test-hardware.sh         # 普通用户 (部分测试受限)
#   sudo bash test/test-hardware.sh    # root 用户 (完整测试)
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
LIB_PATH="${SCRIPT_DIR}/../lib/hardware.sh"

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
echo -e "${BLUE}  海光硬件检测库 — 测试脚本${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

echo -e "${BLUE}[准备]${NC} 加载硬件检测库..."

if [[ ! -f "$LIB_PATH" ]]; then
    echo -e "${RED}✗ 库文件不存在: ${LIB_PATH}${NC}"
    exit 1
fi

# shellcheck source=../lib/hardware.sh
source "$LIB_PATH"

echo -e "${GREEN}✓ 库加载成功${NC}"

# ============================================================================
# 测试 HW-001: CPU 自动检测
# ============================================================================

test_start "HW-001: CPU 自动检测"

# 测试: hw_detect_cpu 返回值 (在当前 shell 中执行以设置变量)
set +e
hw_detect_cpu
hw_rc=$?
set -e

if [[ "$hw_rc" -eq 0 ]]; then
    test_pass "hw_detect_cpu 返回成功 (rc=0)"
else
    test_fail "hw_detect_cpu 返回失败 (rc=${hw_rc})"
fi

# 测试: HW_CPU_MODEL 非空
if [[ -n "${HW_CPU_MODEL:-}" ]]; then
    test_pass "HW_CPU_MODEL 非空: '${HW_CPU_MODEL}'"
else
    test_fail "HW_CPU_MODEL 为空"
fi

# 测试: HW_CPU_CORES 非空且为数字
if [[ -n "${HW_CPU_CORES:-}" ]] && [[ "${HW_CPU_CORES}" =~ ^[0-9]+$ ]]; then
    test_pass "HW_CPU_CORES 有效: ${HW_CPU_CORES} 核"
else
    test_fail "HW_CPU_CORES 无效: '${HW_CPU_CORES:-空}'"
fi

# 测试: HW_CPU_FREQ 非空且为数字
if [[ -n "${HW_CPU_FREQ:-}" ]] && [[ "${HW_CPU_FREQ}" =~ ^[0-9]+\.?[0-9]*$ ]]; then
    test_pass "HW_CPU_FREQ 有效: ${HW_CPU_FREQ} MHz"
else
    test_fail "HW_CPU_FREQ 无效: '${HW_CPU_FREQ:-空}'"
fi

# 测试: HW_CPU_GEN 取值合法
if [[ "${HW_CPU_GEN:-}" =~ ^(3|4|5|unknown)$ ]]; then
    test_pass "HW_CPU_GEN 取值合法: '${HW_CPU_GEN}'"
else
    test_fail "HW_CPU_GEN 取值非法: '${HW_CPU_GEN:-空}'"
fi

# 测试: HW_VIRT_ENABLED 取值合法
if [[ "${HW_VIRT_ENABLED:-}" =~ ^(yes|no)$ ]]; then
    test_pass "HW_VIRT_ENABLED 取值合法: '${HW_VIRT_ENABLED}'"
else
    test_fail "HW_VIRT_ENABLED 取值非法: '${HW_VIRT_ENABLED:-空}'"
fi

# ============================================================================
# 测试 HW-002: 虚拟化状态检查
# ============================================================================

test_start "HW-002: 虚拟化状态检查"

# 测试: hw_check_virt 可正常执行
set +e
hw_check_virt &>/dev/null
virt_rc=$?
set -e

if [[ "$virt_rc" -eq 0 ]]; then
    test_pass "虚拟化已启用 (返回 0)"
elif [[ "$virt_rc" -eq 1 ]]; then
    test_pass "虚拟化未启用 (返回 1，符合预期)"
else
    test_fail "hw_check_virt 返回异常值: ${virt_rc}"
fi

# 测试: 显示虚拟化详情 (带输出)
virt_output="$(hw_check_virt 2>&1 || true)"
if [[ -n "$virt_output" ]]; then
    test_pass "虚拟化检查有文本输出"
else
    test_fail "虚拟化检查无文本输出"
fi

# ============================================================================
# 测试 HW-003: 硬件指纹采集
# ============================================================================

test_start "HW-003: 硬件指纹采集"

if [[ "$(id -u)" -eq 0 ]]; then
    # root 用户: 完整测试
    set +e
    hw_collect_fingerprint
    fp_rc=$?
    set -e

    if [[ "$fp_rc" -eq 0 ]]; then
        test_pass "hw_collect_fingerprint 返回成功 (root)"
    else
        test_fail "hw_collect_fingerprint 返回失败: rc=${fp_rc}"
    fi

    # 检查各变量
    if [[ -n "${HW_FINGERPRINT:-}" ]]; then
        test_pass "HW_FINGERPRINT 非空: ${HW_FINGERPRINT}"
    else
        test_fail "HW_FINGERPRINT 为空"
    fi

    if [[ -n "${HW_CPU_SERIAL:-}" ]]; then
        test_pass "HW_CPU_SERIAL 非空"
    else
        test_skip "HW_CPU_SERIAL 为空 (部分硬件可能无序列号)"
    fi

    if [[ -n "${HW_BOARD_SERIAL:-}" ]]; then
        test_pass "HW_BOARD_SERIAL 非空"
    else
        test_skip "HW_BOARD_SERIAL 为空 (部分硬件可能无序列号)"
    fi

    if [[ -n "${HW_DISK_ID:-}" ]]; then
        test_pass "HW_DISK_ID 非空"
    else
        test_skip "HW_DISK_ID 为空 (部分硬件可能无序列号)"
    fi

    if [[ -n "${HW_MAC_ADDR:-}" ]]; then
        test_pass "HW_MAC_ADDR 非空: ${HW_MAC_ADDR}"
    else
        test_skip "HW_MAC_ADDR 为空 (可能无物理网卡)"
    fi

    # 指纹一致性测试: 两次采集结果应相同
    test_pass_msg="指纹一致性测试"
    first_fp="${HW_FINGERPRINT}"
    hw_collect_fingerprint &>/dev/null
    second_fp="${HW_FINGERPRINT}"

    if [[ "$first_fp" == "$second_fp" ]]; then
        test_pass "${test_pass_msg}: 两次指纹一致"
    else
        test_fail "${test_pass_msg}: 两次指纹不一致 (${first_fp} vs ${second_fp})"
    fi

    # 指纹验证函数测试
    set +e
    hw_verify_fingerprint "$first_fp" &>/dev/null
    verify_rc=$?
    set -e

    if [[ "$verify_rc" -eq 0 ]]; then
        test_pass "hw_verify_fingerprint 验证通过"
    else
        test_fail "hw_verify_fingerprint 验证失败"
    fi

else
    # 非 root 用户: 权限检查测试
    set +e
    hw_collect_fingerprint
    fp_rc=$?
    set -e

    if [[ "$fp_rc" -eq 1 ]]; then
        test_pass "非 root 用户 hw_collect_fingerprint 正确返回失败 (rc=1)"
    else
        test_fail "非 root 用户 hw_collect_fingerprint 返回值异常: rc=${fp_rc}"
    fi

    test_skip "指纹完整性测试 (需要 root 权限)"
    test_skip "指纹一致性测试 (需要 root 权限)"
    test_skip "指纹验证函数测试 (需要 root 权限)"
fi

# ============================================================================
# 测试 HW-004: 硬件兼容性检查
# ============================================================================

test_start "HW-004: 硬件兼容性检查"

# 测试: hw_check_compatibility 可正常执行
set +e
compat_output="$(hw_check_compatibility 2>&1)"
compat_rc=$?
set -e

if [[ "$compat_rc" -eq 0 ]]; then
    test_pass "兼容性检查通过 (rc=0)"
elif [[ "$compat_rc" -eq 1 ]]; then
    test_pass "兼容性检查未通过 (rc=1，结果取决于实际环境)"
else
    test_fail "hw_check_compatibility 返回异常值: ${compat_rc}"
fi

# 测试: 输出包含检查项
if echo "$compat_output" | grep -q '\[1/4\]'; then
    test_pass "输出包含 CPU 型号检查项"
else
    test_fail "输出缺少 CPU 型号检查项"
fi

if echo "$compat_output" | grep -q '\[2/4\]'; then
    test_pass "输出包含操作系统版本检查项"
else
    test_fail "输出缺少操作系统版本检查项"
fi

if echo "$compat_output" | grep -q '\[3/4\]'; then
    test_pass "输出包含内存检查项"
else
    test_fail "输出缺少内存检查项"
fi

if echo "$compat_output" | grep -q '\[4/4\]'; then
    test_pass "输出包含磁盘空间检查项"
else
    test_fail "输出缺少磁盘空间检查项"
fi

# ============================================================================
# 测试: 函数自包含性 (source 后无副作用)
# ============================================================================

test_start "函数自包含性检查"

# 测试: 重复 source 不会报错
if source "$LIB_PATH" 2>/dev/null; then
    test_pass "重复 source 不报错 (防重入保护)"
else
    test_fail "重复 source 报错"
fi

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
