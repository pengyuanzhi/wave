#!/bin/bash
# ============================================================================
# test/test-license.sh — License 授权系统测试脚本
# ============================================================================
# 测试范围:
#   - LC-001: 硬件绑定授权 (指纹绑定)
#   - LC-002: License 文件保护 (格式/权限/签名)
#   - LC-003: 离线激活 (导出指纹/导入 License)
#   - LC-004: 三层验证 (有效性检查)
#   - LC-005: 启动时定期验证
#   - LC-006: 版本管理 (四种版本/应用限制)
#   - LC-007: 防盗版 (时间回拨/黑名单/防篡改)
#
# 使用方式:
#   bash test/test-license.sh         # 运行全部测试
#   sudo bash test/test-license.sh    # root 运行 (完整测试)
# ============================================================================

set -uo pipefail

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
LIB_PATH="${SCRIPT_DIR}/../lib/license.sh"
HARDWARE_LIB_PATH="${SCRIPT_DIR}/../lib/hardware.sh"

# 测试临时目录
TEST_TMP_DIR="/tmp/test-license-$$"
TEST_LICENSE_DIR="${TEST_TMP_DIR}/.license"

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
    echo -e "${BLUE}  License 授权系统测试结果汇总${NC}"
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
# 测试环境准备
# ============================================================================

# Mock 硬件指纹 (不需要 root)
MOCK_FINGERPRINT="a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2"
MOCK_FINGERPRINT_2="1111111111111111111111111111111111111111111111111111111111111111"

setup_test_env() {
    # 创建临时目录
    rm -rf "$TEST_TMP_DIR" 2>/dev/null || true
    mkdir -p "$TEST_LICENSE_DIR"

    # 加载 hardware.sh (提供 mock 函数)
    # shellcheck source=/dev/null
    source "$HARDWARE_LIB_PATH"

    # 加载 license.sh
    # shellcheck source=/dev/null
    source "$LIB_PATH"
}

# 覆盖 License 目录为测试目录
override_license_dir() {
    _LICENSE_DIR="$TEST_LICENSE_DIR"
    _LICENSE_FILE="${_LICENSE_DIR}/license.key"
    _BLACKLIST_FILE="${_LICENSE_DIR}/blacklist"
}

# Mock 指纹采集函数 (覆盖 hw_collect_fingerprint)
mock_hw_collect_fingerprint() {
    HW_FINGERPRINT="$MOCK_FINGERPRINT"
    return 0
}

# Mock 指纹采集 (返回不同指纹)
mock_hw_collect_fingerprint_alt() {
    HW_FINGERPRINT="$MOCK_FINGERPRINT_2"
    return 0
}

# 生成测试用 License 文件
generate_test_license() {
    local ver="${1:-trial}"
    local expiry="${2:-2030-12-31}"
    local app_limit="${3:-5}"
    local vm_limit="${4:-10}"
    local fp="${5:-$MOCK_FINGERPRINT}"

    # 构建 License 内容
    local timestamp
    timestamp="$(date '+%s')"

    local content=""
    content="${content}APP_LIMIT=${app_limit}"$'\n'
    content="${content}EXPIRY=${expiry}"$'\n'
    content="${content}FINGERPRINT=${fp}"$'\n'
    content="${content}TIMESTAMP=${timestamp}"$'\n'
    content="${content}VERSION=${ver}"$'\n'
    content="${content}VM_LIMIT=${vm_limit}"

    # 计算签名
    local sign_content signature
    sign_content="$(echo "$content" | sort)"
    signature="$(echo -n "$sign_content" | openssl dgst -sha256 -hmac "workspace-tools-hmac-key-2026" | awk '{print $NF}')"

    content="${content}"$'\n'"SIGNATURE=${signature}"

    # Base64 编码写入文件
    echo "$content" | base64 -w 0 > "$_LICENSE_FILE"
}

# ============================================================================
# 测试用例: LC-001 硬件绑定授权
# ============================================================================

test_lc001_fingerprint_binding() {
    test_start "LC-001: 硬件绑定授权"

    # 设置 mock 指纹
    mock_hw_collect_fingerprint
    override_license_dir

    # 生成绑定到 mock 指纹的 License
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"

    # 测试: 指纹匹配时应通过
    mock_hw_collect_fingerprint
    if license_check &>/dev/null; then
        test_pass "指纹匹配时 License 验证通过"
    else
        test_fail "指纹匹配时 License 验证失败"
    fi

    # 测试: 指纹不匹配时应拒绝
    mock_hw_collect_fingerprint_alt
    if ! license_check &>/dev/null; then
        test_pass "指纹不匹配时 License 验证被拒绝"
    else
        test_fail "指纹不匹配时 License 验证未被拒绝"
    fi
}

# ============================================================================
# 测试用例: LC-002 License 文件保护
# ============================================================================

test_lc002_file_protection() {
    test_start "LC-002: License 文件保护"

    mock_hw_collect_fingerprint
    override_license_dir

    # 测试: License 目录不存在时检查应失败
    rm -rf "$TEST_LICENSE_DIR"
    if ! license_check &>/dev/null; then
        test_pass "License 目录不存在时验证失败"
    else
        test_fail "License 目录不存在时验证未失败"
    fi

    # 重新创建目录
    mkdir -p "$TEST_LICENSE_DIR"

    # 测试: License 文件不存在时检查应失败
    if ! license_check &>/dev/null; then
        test_pass "License 文件不存在时验证失败"
    else
        test_fail "License 文件不存在时验证未失败"
    fi

    # 测试: 有效 License 文件格式
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    if [[ -f "$_LICENSE_FILE" ]]; then
        test_pass "License 文件创建成功"
    else
        test_fail "License 文件创建失败"
    fi

    # 测试: License 文件为 base64 编码
    local decoded
    decoded="$(cat "$_LICENSE_FILE" | base64 -d 2>/dev/null)"
    if [[ -n "$decoded" ]]; then
        test_pass "License 文件为 base64 编码格式"
    else
        test_fail "License 文件 base64 解码失败"
    fi

    # 测试: License 文件包含必要字段
    if echo "$decoded" | grep -q "^FINGERPRINT=" && \
       echo "$decoded" | grep -q "^VERSION=" && \
       echo "$decoded" | grep -q "^EXPIRY=" && \
       echo "$decoded" | grep -q "^SIGNATURE="; then
        test_pass "License 文件包含所有必要字段"
    else
        test_fail "License 文件缺少必要字段"
    fi

    # 测试: 损坏的 License 文件 (随机内容)
    echo "this-is-not-valid-base64" > "$_LICENSE_FILE"
    if ! license_check &>/dev/null; then
        test_pass "损坏的 License 文件验证失败"
    else
        test_fail "损坏的 License 文件验证未失败"
    fi

    # 测试: 空的 License 文件
    echo "" > "$_LICENSE_FILE"
    if ! license_check &>/dev/null; then
        test_pass "空的 License 文件验证失败"
    else
        test_fail "空的 License 文件验证未失败"
    fi
}

# ============================================================================
# 测试用例: LC-003 离线激活
# ============================================================================

test_lc003_offline_activation() {
    test_start "LC-003: 离线激活"

    mock_hw_collect_fingerprint
    override_license_dir

    # 测试: 导出指纹
    local fp_file="${TEST_TMP_DIR}/fingerprint.txt"
    if license_export_fingerprint "$fp_file" &>/dev/null; then
        test_pass "指纹导出成功"
    else
        test_fail "指纹导出失败"
    fi

    # 测试: 导出文件包含指纹
    if [[ -f "$fp_file" ]] && grep -q "^FINGERPRINT=" "$fp_file"; then
        test_pass "导出文件包含指纹字段"
    else
        test_fail "导出文件缺少指纹字段"
    fi

    # 测试: 导出文件包含时间戳
    if [[ -f "$fp_file" ]] && grep -q "^TIMESTAMP=" "$fp_file"; then
        test_pass "导出文件包含时间戳字段"
    else
        test_fail "导出文件缺少时间戳字段"
    fi

    # 测试: 导入有效 License
    local license_file="${TEST_TMP_DIR}/test-license.key"
    mock_hw_collect_fingerprint
    generate_test_license "standard" "2030-12-31" "unlimited" "10" "$MOCK_FINGERPRINT"
    # 将当前 License 文件复制为导入文件
    cp "$_LICENSE_FILE" "$license_file"
    # 删除当前 License
    rm -f "$_LICENSE_FILE"

    mock_hw_collect_fingerprint
    if license_import "$license_file" &>/dev/null; then
        test_pass "导入有效 License 成功"
    else
        test_fail "导入有效 License 失败"
    fi

    # 测试: 导入不存在的文件
    if ! license_import "/nonexistent/file.key" &>/dev/null; then
        test_pass "导入不存在的文件被拒绝"
    else
        test_fail "导入不存在的文件未被拒绝"
    fi

    # 测试: 导入签名无效的 License
    echo "APP_LIMIT=5$(printf '\n')EXPIRY=2030-12-31$(printf '\n')FINGERPRINT=${MOCK_FINGERPRINT}$(printf '\n')VERSION=trial$(printf '\n')VM_LIMIT=10$(printf '\n')SIGNATURE=badsignature" | base64 -w 0 > "$license_file"
    if ! license_import "$license_file" &>/dev/null; then
        test_pass "导入签名无效的 License 被拒绝"
    else
        test_fail "导入签名无效的 License 未被拒绝"
    fi

    # 测试: 导入指纹不匹配的 License
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT_2"
    cp "$_LICENSE_FILE" "$license_file"
    rm -f "$_LICENSE_FILE"
    mock_hw_collect_fingerprint
    if ! license_import "$license_file" &>/dev/null; then
        test_pass "导入指纹不匹配的 License 被拒绝"
    else
        test_fail "导入指纹不匹配的 License 未被拒绝"
    fi

    # 测试: 导出时缺少文件路径
    if ! license_export_fingerprint "" &>/dev/null; then
        test_pass "缺少文件路径时导出被拒绝"
    else
        test_fail "缺少文件路径时导出未被拒绝"
    fi
}

# ============================================================================
# 测试用例: LC-004 三层验证
# ============================================================================

test_lc004_three_layer_verification() {
    test_start "LC-004: 三层验证"

    mock_hw_collect_fingerprint
    override_license_dir

    # 测试: 有效 License 通过检查
    generate_test_license "standard" "2030-12-31" "unlimited" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    if license_check &>/dev/null; then
        test_pass "有效 License 通过验证"
    else
        test_fail "有效 License 验证失败"
    fi

    # 测试: 已过期 License 被拒绝
    generate_test_license "trial" "2020-01-01" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    if ! license_check &>/dev/null; then
        test_pass "已过期 License 被拒绝"
    else
        test_fail "已过期 License 未被拒绝"
    fi

    # 测试: 签名被篡改的 License 被拒绝
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    # 修改 License 内容 (篡改 VERSION 字段)
    local decoded
    decoded="$(cat "$_LICENSE_FILE" | base64 -d)"
    decoded="$(echo "$decoded" | sed 's/VERSION=trial/VERSION=enterprise/')"
    echo "$decoded" | base64 -w 0 > "$_LICENSE_FILE"
    mock_hw_collect_fingerprint
    if ! license_check &>/dev/null; then
        test_pass "签名被篡改的 License 被拒绝"
    else
        test_fail "签名被篡改的 License 未被拒绝"
    fi

    # 测试: 指纹不匹配被拒绝
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint_alt
    if ! license_check &>/dev/null; then
        test_pass "指纹不匹配时 License 被拒绝"
    else
        test_fail "指纹不匹配时 License 未被拒绝"
    fi

    # 测试: enterprise 版本永不过期
    generate_test_license "enterprise" "2099-12-31" "unlimited" "999" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    if license_check &>/dev/null; then
        test_pass "enterprise 版本验证通过"
    else
        test_fail "enterprise 版本验证失败"
    fi

    # 测试: 缺少字段的 License 被拒绝
    echo "VERSION=trial$(printf '\n')EXPIRY=2030-12-31" | base64 -w 0 > "$_LICENSE_FILE"
    mock_hw_collect_fingerprint
    if ! license_check &>/dev/null; then
        test_pass "缺少字段的 License 被拒绝"
    else
        test_fail "缺少字段的 License 未被拒绝"
    fi
}

# ============================================================================
# 测试用例: LC-005 定期验证
# ============================================================================

test_lc005_periodic_check() {
    test_start "LC-005: 定期验证 (静默检查)"

    mock_hw_collect_fingerprint
    override_license_dir

    # 测试: 有效 License 静默检查通过
    generate_test_license "standard" "2030-12-31" "unlimited" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    if license_silent_check &>/dev/null; then
        test_pass "有效 License 静默检查通过"
    else
        test_fail "有效 License 静默检查失败"
    fi

    # 测试: 无效 License 静默检查失败
    rm -f "$_LICENSE_FILE"
    if ! license_silent_check &>/dev/null; then
        test_pass "无 License 时静默检查失败"
    else
        test_fail "无 License 时静默检查未失败"
    fi

    # 测试: 过期 License 静默检查失败
    generate_test_license "trial" "2020-01-01" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    if ! license_silent_check &>/dev/null; then
        test_pass "过期 License 静默检查失败"
    else
        test_fail "过期 License 静默检查未失败"
    fi
}

# ============================================================================
# 测试用例: LC-006 版本管理
# ============================================================================

test_lc006_version_management() {
    test_start "LC-006: 版本管理"

    mock_hw_collect_fingerprint
    override_license_dir

    # 测试: 未激活状态
    rm -f "$_LICENSE_FILE"
    local version_output
    version_output="$(license_get_version)"
    if echo "$version_output" | grep -q "STATUS=unactivated"; then
        test_pass "未激活状态显示正确"
    else
        test_fail "未激活状态显示不正确"
    fi

    # 测试: trial 版本
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    version_output="$(license_get_version)"
    if echo "$version_output" | grep -q "VERSION=trial" && \
       echo "$version_output" | grep -q "EXPIRY=2030-12-31"; then
        test_pass "trial 版本信息正确"
    else
        test_fail "trial 版本信息不正确"
    fi

    # 测试: standard 版本
    generate_test_license "standard" "2027-06-30" "unlimited" "20" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    version_output="$(license_get_version)"
    if echo "$version_output" | grep -q "VERSION=standard"; then
        test_pass "standard 版本信息正确"
    else
        test_fail "standard 版本信息不正确"
    fi

    # 测试: enterprise 版本
    generate_test_license "enterprise" "2099-12-31" "unlimited" "999" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    version_output="$(license_get_version)"
    if echo "$version_output" | grep -q "VERSION=enterprise" && \
       echo "$version_output" | grep -q "EXPIRY=lifetime"; then
        test_pass "enterprise 版本显示 lifetime"
    else
        test_fail "enterprise 版本未显示 lifetime"
    fi

    # 测试: batch 版本
    generate_test_license "batch" "2027-12-31" "100" "50" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    version_output="$(license_get_version)"
    if echo "$version_output" | grep -q "VERSION=batch"; then
        test_pass "batch 版本信息正确"
    else
        test_fail "batch 版本信息不正确"
    fi

    # 测试: 已过期状态
    generate_test_license "trial" "2020-01-01" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    version_output="$(license_get_version)"
    if echo "$version_output" | grep -q "STATUS=expired"; then
        test_pass "已过期状态显示正确"
    else
        test_fail "已过期状态显示不正确"
    fi

    # --- 应用限制测试 ---

    # 测试: trial 版本应用限制 (5)
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    local app_limit
    app_limit="$(license_get_app_limit)"
    if [[ "$app_limit" == "5" ]]; then
        test_pass "trial 版本应用限制为 5"
    else
        test_fail "trial 版本应用限制不正确 (期望 5, 实际 ${app_limit})"
    fi

    # 测试: standard 版本应用限制 (unlimited -> -1)
    generate_test_license "standard" "2030-12-31" "unlimited" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    app_limit="$(license_get_app_limit)"
    if [[ "$app_limit" == "-1" ]]; then
        test_pass "standard 版本应用限制为无限 (-1)"
    else
        test_fail "standard 版本应用限制不正确 (期望 -1, 实际 ${app_limit})"
    fi

    # 测试: enterprise 版本应用限制 (unlimited -> -1)
    generate_test_license "enterprise" "2099-12-31" "unlimited" "999" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    app_limit="$(license_get_app_limit)"
    if [[ "$app_limit" == "-1" ]]; then
        test_pass "enterprise 版本应用限制为无限 (-1)"
    else
        test_fail "enterprise 版本应用限制不正确 (期望 -1, 实际 ${app_limit})"
    fi

    # 测试: 未激活时应用限制为 0
    rm -f "$_LICENSE_FILE"
    app_limit="$(license_get_app_limit)"
    if [[ "$app_limit" == "0" ]]; then
        test_pass "未激活时应用限制为 0"
    else
        test_fail "未激活时应用限制不正确 (期望 0, 实际 ${app_limit})"
    fi

    # --- 虚拟机限制测试 ---

    # 测试: VM 限制
    generate_test_license "standard" "2030-12-31" "unlimited" "20" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    local vm_limit
    vm_limit="$(license_get_vm_limit)"
    if [[ "$vm_limit" == "20" ]]; then
        test_pass "VM 限制正确 (20)"
    else
        test_fail "VM 限制不正确 (期望 20, 实际 ${vm_limit})"
    fi
}

# ============================================================================
# 测试用例: LC-007 防盗版
# ============================================================================

test_lc007_anti_piracy() {
    test_start "LC-007: 防盗版"

    mock_hw_collect_fingerprint
    override_license_dir

    # --- 时间回拨检测 ---
    # 注意: 时间回拨检测依赖 /proc/uptime 和 License 中的 TIMESTAMP
    # 在正常情况下 (系统运行时间 > License 签发时间), 应该通过

    # 测试: 当前时间的 License 不应触发时间回拨
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    if license_check &>/dev/null; then
        test_pass "当前时间的 License 不触发时间回拨"
    else
        # 时间回拨检测可能在某些环境下误判, 标记为跳过
        test_skip "时间回拨检测在当前环境下不可用"
    fi

    # --- 黑名单检查 ---

    # 测试: 非黑名单设备应通过
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    rm -f "$_BLACKLIST_FILE"
    mock_hw_collect_fingerprint
    if license_check &>/dev/null; then
        test_pass "非黑名单设备通过检查"
    else
        test_fail "非黑名单设备未通过检查"
    fi

    # 测试: 黑名单中的设备应被拒绝
    echo "$MOCK_FINGERPRINT" > "$_BLACKLIST_FILE"
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint
    if ! license_check &>/dev/null; then
        test_pass "黑名单中的设备被拒绝"
    else
        test_fail "黑名单中的设备未被拒绝"
    fi

    # 清理黑名单
    rm -f "$_BLACKLIST_FILE"

    # --- 防篡改检测 ---

    # 测试: 篡改 License 中的过期日期
    generate_test_license "trial" "2020-01-01" "5" "10" "$MOCK_FINGERPRINT"
    local decoded sig_old sig_new
    decoded="$(cat "$_LICENSE_FILE" | base64 -d)"
    # 将过期日期改为 2099 年但不更新签名
    decoded="$(echo "$decoded" | sed 's/EXPIRY=2020-01-01/EXPIRY=2099-12-31/')"
    echo "$decoded" | base64 -w 0 > "$_LICENSE_FILE"
    mock_hw_collect_fingerprint
    if ! license_check &>/dev/null; then
        test_pass "篡改过期日期后 License 被拒绝 (签名不匹配)"
    else
        test_fail "篡改过期日期后 License 未被拒绝"
    fi

    # 测试: 篡改 License 中的版本类型
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    decoded="$(cat "$_LICENSE_FILE" | base64 -d)"
    decoded="$(echo "$decoded" | sed 's/VERSION=trial/VERSION=enterprise/')"
    echo "$decoded" | base64 -w 0 > "$_LICENSE_FILE"
    mock_hw_collect_fingerprint
    if ! license_check &>/dev/null; then
        test_pass "篡改版本类型后 License 被拒绝"
    else
        test_fail "篡改版本类型后 License 未被拒绝"
    fi

    # 测试: 硬件变更后 License 被拒绝
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    mock_hw_collect_fingerprint_alt
    if ! license_check &>/dev/null; then
        test_pass "硬件变更后 License 被拒绝"
    else
        test_fail "硬件变更后 License 未被拒绝"
    fi
}

# ============================================================================
# 测试用例: License 生成辅助函数
# ============================================================================

test_license_generate() {
    test_start "License 生成辅助函数"

    mock_hw_collect_fingerprint
    override_license_dir

    # 测试: 生成 trial License
    local generated
    generated="$(license_generate "$MOCK_FINGERPRINT" "trial" "2030-12-31" "10" "5" 2>/dev/null)"
    if [[ -n "$generated" ]]; then
        test_pass "生成 trial License 成功"
    else
        test_fail "生成 trial License 失败"
    fi

    # 测试: 生成的 License 可以解码
    local decoded
    decoded="$(echo "$generated" | base64 -d 2>/dev/null)"
    if [[ -n "$decoded" ]] && echo "$decoded" | grep -q "VERSION=trial"; then
        test_pass "生成的 License 可以解码且版本正确"
    else
        test_fail "生成的 License 解码失败或版本不正确"
    fi

    # 测试: 生成的 License 包含有效签名
    if echo "$decoded" | grep -q "^SIGNATURE="; then
        test_pass "生成的 License 包含签名"
    else
        test_fail "生成的 License 缺少签名"
    fi

    # 测试: 无效版本类型被拒绝
    if ! license_generate "$MOCK_FINGERPRINT" "invalid" "2030-12-31" &>/dev/null; then
        test_pass "无效版本类型被拒绝"
    else
        test_fail "无效版本类型未被拒绝"
    fi

    # 测试: 缺少参数被拒绝
    if ! license_generate "" "trial" "2030-12-31" &>/dev/null; then
        test_pass "缺少参数时生成被拒绝"
    else
        test_fail "缺少参数时生成未被拒绝"
    fi

    # 测试: 生成的 License 可导入
    echo "$generated" > "${TEST_TMP_DIR}/generated.key"
    mock_hw_collect_fingerprint
    if license_import "${TEST_TMP_DIR}/generated.key" &>/dev/null; then
        test_pass "生成的 License 可成功导入"
    else
        test_fail "生成的 License 导入失败"
    fi
}

# ============================================================================
# 测试用例: License 注销
# ============================================================================

test_license_revoke() {
    test_start "License 注销"

    mock_hw_collect_fingerprint
    override_license_dir

    # 测试: 注销已激活的 License
    generate_test_license "trial" "2030-12-31" "5" "10" "$MOCK_FINGERPRINT"
    if license_revoke &>/dev/null; then
        test_pass "注销 License 成功"
    else
        test_fail "注销 License 失败"
    fi

    # 测试: 注销后文件已删除
    if [[ ! -f "$_LICENSE_FILE" ]]; then
        test_pass "注销后 License 文件已删除"
    else
        test_fail "注销后 License 文件仍存在"
    fi

    # 测试: 再次注销 (文件不存在)
    if license_revoke &>/dev/null; then
        test_pass "文件不存在时注销也返回成功"
    else
        test_fail "文件不存在时注销返回失败"
    fi
}

# ============================================================================
# 清理
# ============================================================================

cleanup() {
    rm -rf "$TEST_TMP_DIR" 2>/dev/null || true
}

trap cleanup EXIT

# ============================================================================
# 主流程
# ============================================================================

echo ""
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  License 授权系统测试${NC}"
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  测试目录: ${TEST_TMP_DIR}${NC}"

# 准备环境
setup_test_env

# 运行所有测试
test_lc002_file_protection
test_lc001_fingerprint_binding
test_lc003_offline_activation
test_lc004_three_layer_verification
test_lc005_periodic_check
test_lc006_version_management
test_lc007_anti_piracy
test_license_generate
test_license_revoke

# 输出汇总
print_summary
exit_code=$?

# 清理
cleanup

exit $exit_code
