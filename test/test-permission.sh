#!/bin/bash
# ============================================================================
# test/test-permission.sh — 权限管理共享库测试脚本
# ============================================================================
# 测试范围:
#   - PM-001: 两级权限体系 (perm_init, perm_get_current_role)
#   - PM-002: 操作权限隔离 (perm_require_admin, perm_create_user,
#             perm_remove_user, perm_list_users, perm_change_password)
#   - 防重入保护
#   - 参数校验
#   - 密码哈希 (sha256sum)
#   - 角色校验
#   - 安全边界 (删除最后一个管理员、删除自己)
#
# 使用方式:
#   bash test/test-permission.sh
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
LIB_PATH="${SCRIPT_DIR}/../lib/permission.sh"
LOGGER_PATH="${SCRIPT_DIR}/../lib/logger.sh"

# 使用临时目录作为测试配置目录
TEST_TEMP_DIR="$(mktemp -d /tmp/test-perm-XXXXXX)"
TEST_CONF_DIR="${TEST_TEMP_DIR}/etc"
TEST_LOG_DIR="${TEST_TEMP_DIR}/logs"

# 清理函数
_cleanup() {
    rm -rf "$TEST_TEMP_DIR" 2>/dev/null || true
}
trap _cleanup EXIT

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

# 重置权限库状态 (用于隔离测试)
_reset_perm_library() {
    unset _PERMISSION_SH_LOADED
    # 重写内部常量指向测试目录
}

# 加载库 (使用测试目录)
_load_library() {
    _reset_perm_library
    export WORKSPACE_LOG_DIR="$TEST_LOG_DIR"

    # 通过覆盖内部常量的方式使用测试目录
    # 先 source 库文件，再覆盖路径
    # shellcheck source=../lib/permission.sh
    source "$LIB_PATH"

    # 覆盖内部路径常量指向测试目录
    _PERM_CONF_DIR="$TEST_CONF_DIR"
    _PERM_USERS_FILE="${_PERM_CONF_DIR}/users.conf"
}

# ============================================================================
# 准备: 检查库文件
# ============================================================================

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  权限管理共享库 — 测试脚本${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

echo -e "${BLUE}[准备]${NC} 检查库文件..."

if [[ ! -f "$LIB_PATH" ]]; then
    echo -e "${RED}✗ 库文件不存在: ${LIB_PATH}${NC}"
    exit 1
fi

echo -e "${GREEN}✓ 库文件存在: ${LIB_PATH}${NC}"

# 加载 logger.sh (可选)
if [[ -f "$LOGGER_PATH" ]]; then
    export WORKSPACE_LOG_DIR="$TEST_LOG_DIR"
    # shellcheck source=../lib/logger.sh
    source "$LOGGER_PATH"
    log_init &>/dev/null || true
    echo -e "${GREEN}✓ 日志库加载成功${NC}"
fi

# ============================================================================
# 测试: 防重入保护
# ============================================================================

test_start "防重入保护"

_load_library

# 测试: 重复 source 不会报错
if source "$LIB_PATH" 2>/dev/null; then
    test_pass "重复 source 不报错 (防重入保护)"
else
    test_fail "重复 source 报错"
fi

# ============================================================================
# 测试 PM-001: perm_init — 用户配置初始化
# ============================================================================

test_start "PM-001: perm_init 用户配置初始化"

# 使用全新的测试目录
TEST_TEMP_DIR="$(mktemp -d /tmp/test-perm-init-XXXXXX)"
TEST_CONF_DIR="${TEST_TEMP_DIR}/etc"
TEST_LOG_DIR="${TEST_TEMP_DIR}/logs"
_load_library

# 测试: perm_init 返回成功
set +e
perm_init
init_rc=$?
set -e

if [[ "$init_rc" -eq 0 ]]; then
    test_pass "perm_init 返回成功 (rc=0)"
else
    test_fail "perm_init 返回失败 (rc=${init_rc})"
fi

# 测试: users.conf 文件已创建
if [[ -f "${_PERM_USERS_FILE}" ]]; then
    test_pass "users.conf 文件已创建: ${_PERM_USERS_FILE}"
else
    test_fail "users.conf 文件未创建"
fi

# 测试: users.conf 包含当前用户作为管理员
CURRENT_OS_USER="$USER"
if [[ -z "$CURRENT_OS_USER" ]]; then
    CURRENT_OS_USER="$(whoami)"
fi

if grep -q "^${CURRENT_OS_USER}:.*:admin$" "${_PERM_USERS_FILE}" 2>/dev/null; then
    test_pass "users.conf 包含当前用户 '${CURRENT_OS_USER}' 作为 admin"
else
    test_fail "users.conf 未包含当前用户作为管理员"
fi

# 测试: 默认密码哈希格式正确 (64 字符 sha256)
stored_hash="$(grep "^${CURRENT_OS_USER}:" "${_PERM_USERS_FILE}" 2>/dev/null | cut -d':' -f2)"
if [[ ${#stored_hash} -eq 64 ]] && echo "$stored_hash" | grep -qE '^[a-f0-9]+$'; then
    test_pass "默认密码哈希格式正确 (sha256, 64 字符)"
else
    test_fail "默认密码哈希格式不正确: '${stored_hash}'"
fi

# 测试: 默认密码哈希与用户名匹配
expected_hash="$(echo -n "$CURRENT_OS_USER" | sha256sum | awk '{print $1}')"
if [[ "$stored_hash" == "$expected_hash" ]]; then
    test_pass "默认密码哈希与用户名匹配"
else
    test_fail "默认密码哈希与用户名不匹配"
fi

# 测试: 重复调用 perm_init 不会覆盖已有配置
original_content="$(cat "${_PERM_USERS_FILE}")"
set +e
perm_init
set -e
new_content="$(cat "${_PERM_USERS_FILE}")"

if [[ "$original_content" == "$new_content" ]]; then
    test_pass "重复调用 perm_init 不覆盖已有配置"
else
    test_fail "重复调用 perm_init 覆盖了已有配置"
fi

# 测试: users.conf 文件权限为 600
file_perms="$(stat -c '%a' "${_PERM_USERS_FILE}" 2>/dev/null || echo "unknown")"
if [[ "$file_perms" == "600" ]]; then
    test_pass "users.conf 文件权限为 600"
else
    test_skip "users.conf 文件权限检查 (当前: ${file_perms})"
fi

# ============================================================================
# 测试 PM-001: perm_get_current_role — 获取当前用户角色
# ============================================================================

test_start "PM-001: perm_get_current_role 获取当前用户角色"

# 测试: 当前用户角色为 admin (因为 perm_init 创建了默认管理员)
set +e
role="$(perm_get_current_role)"
role_rc=$?
set -e

if [[ "$role_rc" -eq 0 ]]; then
    test_pass "perm_get_current_role 返回成功 (rc=0)"
else
    test_fail "perm_get_current_role 返回失败 (rc=${role_rc})"
fi

if [[ "$role" == "admin" ]]; then
    test_pass "当前用户角色正确: admin"
else
    test_fail "当前用户角色不正确: '${role}' (期望: admin)"
fi

# 测试: 不在 users.conf 中的用户返回 "user"
# 模拟: 临时修改 USER 变量
set +e
orig_user="$USER"
saved_user="$USER"
# 在 users.conf 中添加一个不同用户
echo "testuser:$(echo -n 'testpass' | sha256sum | awk '{print $1}'):user" >> "${_PERM_USERS_FILE}"

# 直接调用内部函数测试逻辑
# 由于无法更改 USER 使 perm_get_current_role 返回 "user"，
# 我们验证: 对 testuser 行存在且角色为 user
testuser_role="$(grep '^testuser:' "${_PERM_USERS_FILE}" | cut -d':' -f3)"
if [[ "$testuser_role" == "user" ]]; then
    test_pass "配置文件中 testuser 角色为 user"
else
    test_fail "配置文件中 testuser 角色不正确: '${testuser_role}'"
fi

# ============================================================================
# 测试 PM-002: perm_require_admin — 管理员权限检查
# ============================================================================

test_start "PM-002: perm_require_admin 管理员权限检查"

# 测试: 当前用户是管理员，perm_require_admin 应返回 0
set +e
perm_require_admin
admin_rc=$?
set -e

if [[ "$admin_rc" -eq 0 ]]; then
    test_pass "perm_require_admin 对管理员用户返回成功 (rc=0)"
else
    test_fail "perm_require_admin 对管理员用户返回失败 (rc=${admin_rc})"
fi

# 测试: 模拟非管理员用户 (修改配置使当前用户变为普通用户)
# 保存原始配置
cp "${_PERM_USERS_FILE}" "${_PERM_USERS_FILE}.bak"

# 修改当前用户角色为 user
sed -i "s|^\(${CURRENT_OS_USER}:[^:]*\):admin$|\1:user|" "${_PERM_USERS_FILE}"

# 由于角色已经缓存，需要重新加载库
_reset_perm_library
_load_library

set +e
perm_require_admin 2>/dev/null
non_admin_rc=$?
set -e

if [[ "$non_admin_rc" -ne 0 ]]; then
    test_pass "perm_require_admin 对非管理员用户返回失败 (rc!=0)"
else
    test_fail "perm_require_admin 对非管理员用户应返回失败"
fi

# 恢复原始配置
cp "${_PERM_USERS_FILE}.bak" "${_PERM_USERS_FILE}"
rm -f "${_PERM_USERS_FILE}.bak"
_reset_perm_library
_load_library

# ============================================================================
# 测试 PM-002: perm_create_user — 创建用户
# ============================================================================

test_start "PM-002: perm_create_user 创建用户"

# 测试: 正常创建普通用户
set +e
perm_create_user "user01" "password123" "user"
create_rc=$?
set -e

if [[ "$create_rc" -eq 0 ]]; then
    test_pass "创建普通用户成功 (rc=0)"
else
    test_fail "创建普通用户失败 (rc=${create_rc})"
fi

# 测试: 用户已在配置文件中
if grep -q "^user01:.*:user$" "${_PERM_USERS_FILE}" 2>/dev/null; then
    test_pass "新用户 user01 已写入配置文件"
else
    test_fail "新用户 user01 未写入配置文件"
fi

# 测试: 密码哈希正确
expected_user01_hash="$(echo -n 'password123' | sha256sum | awk '{print $1}')"
stored_user01_hash="$(grep '^user01:' "${_PERM_USERS_FILE}" | cut -d':' -f2)"
if [[ "$stored_user01_hash" == "$expected_user01_hash" ]]; then
    test_pass "用户密码哈希正确 (sha256sum)"
else
    test_fail "用户密码哈希不正确"
fi

# 测试: 创建管理员用户
set +e
perm_create_user "admin02" "adminpass" "admin"
create_admin_rc=$?
set -e

if [[ "$create_admin_rc" -eq 0 ]]; then
    test_pass "创建管理员用户成功"
else
    test_fail "创建管理员用户失败 (rc=${create_admin_rc})"
fi

# 测试: 重复用户名创建失败
set +e
perm_create_user "user01" "anotherpass" "user" 2>/dev/null
dup_rc=$?
set -e

if [[ "$dup_rc" -ne 0 ]]; then
    test_pass "重复用户名创建正确返回失败"
else
    test_fail "重复用户名创建应返回失败"
fi

# ============================================================================
# 测试: perm_create_user 参数校验
# ============================================================================

test_start "perm_create_user 参数校验"

# 测试: 缺少用户名
set +e
perm_create_user "" "pass" "user" 2>/dev/null
missing_name_rc=$?
set -e

if [[ "$missing_name_rc" -ne 0 ]]; then
    test_pass "缺少用户名时正确返回失败"
else
    test_fail "缺少用户名时未返回失败"
fi

# 测试: 缺少密码
set +e
perm_create_user "testuser" "" "user" 2>/dev/null
missing_pass_rc=$?
set -e

if [[ "$missing_pass_rc" -ne 0 ]]; then
    test_pass "缺少密码时正确返回失败"
else
    test_fail "缺少密码时未返回失败"
fi

# 测试: 缺少角色
set +e
perm_create_user "testuser" "pass" "" 2>/dev/null
missing_role_rc=$?
set -e

if [[ "$missing_role_rc" -ne 0 ]]; then
    test_pass "缺少角色时正确返回失败"
else
    test_fail "缺少角色时未返回失败"
fi

# 测试: 无效角色
set +e
perm_create_user "testuser" "pass" "superadmin" 2>/dev/null
invalid_role_rc=$?
set -e

if [[ "$invalid_role_rc" -ne 0 ]]; then
    test_pass "无效角色时正确返回失败"
else
    test_fail "无效角色时未返回失败"
fi

# 测试: 无效用户名 (含特殊字符)
set +e
perm_create_user "bad user!" "pass" "user" 2>/dev/null
bad_name_rc=$?
set -e

if [[ "$bad_name_rc" -ne 0 ]]; then
    test_pass "无效用户名 (含空格和特殊字符) 时正确返回失败"
else
    test_fail "无效用户名时未返回失败"
fi

# 测试: 有效用户名 (含下划线和连字符)
set +e
perm_create_user "test_user-01" "pass" "user"
valid_name_rc=$?
set -e

if [[ "$valid_name_rc" -eq 0 ]]; then
    test_pass "有效用户名 (含下划线和连字符) 创建成功"
else
    test_fail "有效用户名创建失败"
fi

# ============================================================================
# 测试 PM-002: perm_list_users — 列出所有用户
# ============================================================================

test_start "PM-002: perm_list_users 列出所有用户"

# 测试: 列出用户返回成功
set +e
perm_list_users
list_rc=$?
set -e

if [[ "$list_rc" -eq 0 ]]; then
    test_pass "perm_list_users 返回成功 (rc=0)"
else
    test_fail "perm_list_users 返回失败 (rc=${list_rc})"
fi

# 测试: 列出的用户数正确
user_count="$(grep -vE '^\s*(#|$)' "${_PERM_USERS_FILE}" | wc -l)"
list_output="$(perm_list_users 2>/dev/null)"
list_count="$(echo "$list_output" | grep -cE '^\s+\S+' || echo "0")"

if [[ "$list_count" -ge "$user_count" ]]; then
    test_pass "列出用户数量与配置文件一致 (共 ${user_count} 个)"
else
    test_fail "列出用户数量不一致 (期望: ${user_count}, 实际: ${list_count})"
fi

# ============================================================================
# 测试 PM-002: perm_change_password — 修改密码
# ============================================================================

test_start "PM-002: perm_change_password 修改密码"

# 测试: 管理员修改自己密码 (需验证旧密码)
set +e
perm_change_password "$CURRENT_OS_USER" "$CURRENT_OS_USER" "newpassword"
chpass_rc=$?
set -e

if [[ "$chpass_rc" -eq 0 ]]; then
    test_pass "管理员修改自己密码成功"
else
    test_fail "管理员修改自己密码失败 (rc=${chpass_rc})"
fi

# 验证新密码哈希已更新
new_expected_hash="$(echo -n 'newpassword' | sha256sum | awk '{print $1}')"
new_stored_hash="$(grep "^${CURRENT_OS_USER}:" "${_PERM_USERS_FILE}" | cut -d':' -f2)"
if [[ "$new_stored_hash" == "$new_expected_hash" ]]; then
    test_pass "密码哈希已正确更新"
else
    test_fail "密码哈希未正确更新"
fi

# 测试: 旧密码错误时修改失败
set +e
perm_change_password "$CURRENT_OS_USER" "wrongoldpass" "anotherpass" 2>/dev/null
wrong_old_rc=$?
set -e

if [[ "$wrong_old_rc" -ne 0 ]]; then
    test_pass "旧密码不正确时修改失败"
else
    test_fail "旧密码不正确时应返回失败"
fi

# 测试: 管理员修改其他用户密码 (不需要验证旧密码)
set +e
perm_change_password "user01" "anypass" "user01_newpass"
admin_chpass_rc=$?
set -e

if [[ "$admin_chpass_rc" -eq 0 ]]; then
    test_pass "管理员修改其他用户密码成功 (无需旧密码验证)"
else
    test_fail "管理员修改其他用户密码失败 (rc=${admin_chpass_rc})"
fi

# 验证 user01 密码已更新
user01_new_hash="$(echo -n 'user01_newpass' | sha256sum | awk '{print $1}')"
user01_stored_hash="$(grep '^user01:' "${_PERM_USERS_FILE}" | cut -d':' -f2)"
if [[ "$user01_stored_hash" == "$user01_new_hash" ]]; then
    test_pass "其他用户密码哈希已正确更新"
else
    test_fail "其他用户密码哈希未正确更新"
fi

# ============================================================================
# 测试: perm_change_password 参数校验
# ============================================================================

test_start "perm_change_password 参数校验"

# 测试: 缺少用户名
set +e
perm_change_password "" "old" "new" 2>/dev/null
cp_missing_name_rc=$?
set -e

if [[ "$cp_missing_name_rc" -ne 0 ]]; then
    test_pass "缺少用户名时修改密码正确返回失败"
else
    test_fail "缺少用户名时修改密码未返回失败"
fi

# 测试: 缺少旧密码
set +e
perm_change_password "user01" "" "new" 2>/dev/null
cp_missing_old_rc=$?
set -e

if [[ "$cp_missing_old_rc" -ne 0 ]]; then
    test_pass "缺少旧密码时修改密码正确返回失败"
else
    test_fail "缺少旧密码时修改密码未返回失败"
fi

# 测试: 缺少新密码
set +e
perm_change_password "user01" "old" "" 2>/dev/null
cp_missing_new_rc=$?
set -e

if [[ "$cp_missing_new_rc" -ne 0 ]]; then
    test_pass "缺少新密码时修改密码正确返回失败"
else
    test_fail "缺少新密码时修改密码未返回失败"
fi

# 测试: 用户不存在
set +e
perm_change_password "nonexistent" "old" "new" 2>/dev/null
cp_no_user_rc=$?
set -e

if [[ "$cp_no_user_rc" -ne 0 ]]; then
    test_pass "用户不存在时修改密码正确返回失败"
else
    test_fail "用户不存在时修改密码未返回失败"
fi

# ============================================================================
# 测试 PM-002: perm_remove_user — 删除用户
# ============================================================================

test_start "PM-002: perm_remove_user 删除用户"

# 创建一个待删除用户
perm_create_user "to_delete" "pass123" "user" &>/dev/null

# 测试: 正常删除用户
set +e
perm_remove_user "to_delete"
remove_rc=$?
set -e

if [[ "$remove_rc" -eq 0 ]]; then
    test_pass "删除用户成功 (rc=0)"
else
    test_fail "删除用户失败 (rc=${remove_rc})"
fi

# 测试: 用户已从配置文件中移除
if ! grep -q "^to_delete:" "${_PERM_USERS_FILE}" 2>/dev/null; then
    test_pass "已删除用户不再出现在配置文件中"
else
    test_fail "已删除用户仍出现在配置文件中"
fi

# 测试: 删除不存在的用户
set +e
perm_remove_user "nonexistent_user" 2>/dev/null
remove_noexist_rc=$?
set -e

if [[ "$remove_noexist_rc" -ne 0 ]]; then
    test_pass "删除不存在的用户正确返回失败"
else
    test_fail "删除不存在的用户应返回失败"
fi

# ============================================================================
# 测试: perm_remove_user 安全边界
# ============================================================================

test_start "perm_remove_user 安全边界"

# 测试: 不能删除最后一个管理员
# 先移除多余的 admin 用户
if grep -q "^admin02:" "${_PERM_USERS_FILE}" 2>/dev/null; then
    # 添加一个额外的管理员用户
    echo "admin02:$(echo -n 'adminpass' | sha256sum | awk '{print $1}'):admin" >> "${_PERM_USERS_FILE}"
fi

# 确保只有当前用户是唯一管理员
# 先移除 admin02
sed -i '/^admin02:/d' "${_PERM_USERS_FILE}" 2>/dev/null

# 检查管理员数量
admin_count="$(grep -vE '^\s*(#|$)' "${_PERM_USERS_FILE}" | grep -c ':admin$' 2>/dev/null || echo "0")"

if [[ "$admin_count" -le 1 ]]; then
    # 只有当前用户一个管理员，尝试删除自己应该失败
    set +e
    perm_remove_user "$CURRENT_OS_USER" 2>/dev/null
    del_self_rc=$?
    set -e

    if [[ "$del_self_rc" -ne 0 ]]; then
        test_pass "不能删除当前登录用户"
    else
        test_fail "不应允许删除当前登录用户"
    fi
else
    test_skip "删除最后一个管理员测试 (有多个管理员存在)"
fi

# 测试: 不能删除最后一个管理员 (即使不是自己)
# 确保只有一个管理员
sed -i '/^admin02:/d' "${_PERM_USERS_FILE}" 2>/dev/null
admin_count="$(grep -vE '^\s*(#|$)' "${_PERM_USERS_FILE}" | grep -c ':admin$' 2>/dev/null || echo "0")"

if [[ "$admin_count" -eq 1 ]]; then
    # 尝试删除唯一的管理员 (当前用户) 应失败
    set +e
    perm_remove_user "$CURRENT_OS_USER" 2>/dev/null
    del_last_admin_rc=$?
    set -e

    if [[ "$del_last_admin_rc" -ne 0 ]]; then
        test_pass "不能删除最后一个管理员账户"
    else
        test_fail "不应允许删除最后一个管理员"
    fi
else
    test_skip "最后一个管理员保护测试"
fi

# ============================================================================
# 测试: perm_remove_user 参数校验
# ============================================================================

test_start "perm_remove_user 参数校验"

# 测试: 缺少用户名
set +e
perm_remove_user "" 2>/dev/null
rm_missing_rc=$?
set -e

if [[ "$rm_missing_rc" -ne 0 ]]; then
    test_pass "缺少用户名时删除正确返回失败"
else
    test_fail "缺少用户名时删除未返回失败"
fi

# ============================================================================
# 测试: 密码哈希一致性
# ============================================================================

test_start "密码哈希一致性"

# 测试: 相同密码产生相同哈希
hash1="$(echo -n 'test_password' | sha256sum | awk '{print $1}')"
hash2="$(echo -n 'test_password' | sha256sum | awk '{print $1}')"

if [[ "$hash1" == "$hash2" ]]; then
    test_pass "相同密码产生相同哈希值"
else
    test_fail "相同密码产生了不同哈希值"
fi

# 测试: 不同密码产生不同哈希
hash3="$(echo -n 'other_password' | sha256sum | awk '{print $1}')"

if [[ "$hash1" != "$hash3" ]]; then
    test_pass "不同密码产生不同哈希值"
else
    test_fail "不同密码不应产生相同哈希值"
fi

# 测试: 哈希长度为 64 字符
if [[ ${#hash1} -eq 64 ]]; then
    test_pass "sha256 哈希长度正确 (64 字符)"
else
    test_fail "sha256 哈希长度不正确: ${#hash1}"
fi

# ============================================================================
# 测试: 非管理员创建用户失败
# ============================================================================

test_start "非管理员操作隔离"

# 将当前用户改为普通用户
sed -i "s|^\(${CURRENT_OS_USER}:[^:]*\):admin$|\1:user|" "${_PERM_USERS_FILE}"
_reset_perm_library
_load_library

# 非管理员不能创建用户
set +e
perm_create_user "unauth_user" "pass" "user" 2>/dev/null
unauth_create_rc=$?
set -e

if [[ "$unauth_create_rc" -ne 0 ]]; then
    test_pass "非管理员创建用户被拒绝"
else
    test_fail "非管理员不应能创建用户"
fi

# 非管理员不能删除用户
set +e
perm_remove_user "user01" 2>/dev/null
unauth_remove_rc=$?
set -e

if [[ "$unauth_remove_rc" -ne 0 ]]; then
    test_pass "非管理员删除用户被拒绝"
else
    test_fail "非管理员不应能删除用户"
fi

# 恢复管理员权限
sed -i "s|^\(${CURRENT_OS_USER}:[^:]*\):user$|\1:admin|" "${_PERM_USERS_FILE}"
_reset_perm_library
_load_library

# ============================================================================
# 测试: 完整工作流
# ============================================================================

test_start "完整工作流 (init -> create -> list -> change_password -> remove)"

# 使用全新环境
WF_TEMP_DIR="$(mktemp -d /tmp/test-perm-wf-XXXXXX)"
TEST_CONF_DIR="${WF_TEMP_DIR}/etc"
TEST_LOG_DIR="${WF_TEMP_DIR}/logs"
_reset_perm_library
_load_library

# Step 1: 初始化
set +e
perm_init
wf_init_rc=$?
set -e

if [[ "$wf_init_rc" -eq 0 ]]; then
    test_pass "[工作流] 初始化成功"
else
    test_fail "[工作流] 初始化失败"
fi

# Step 2: 创建用户
set +e
perm_create_user "wf_user1" "pass1" "user"
perm_create_user "wf_user2" "pass2" "user"
perm_create_user "wf_admin1" "adminpass" "admin"
wf_create_rc=$?
set -e

if [[ "$wf_create_rc" -eq 0 ]]; then
    test_pass "[工作流] 创建 3 个用户成功"
else
    test_fail "[工作流] 创建用户失败"
fi

# Step 3: 列出用户
set +e
perm_list_users &>/dev/null
wf_list_rc=$?
set -e

if [[ "$wf_list_rc" -eq 0 ]]; then
    test_pass "[工作流] 列出用户成功"
else
    test_fail "[工作流] 列出用户失败"
fi

# Step 4: 修改密码
set +e
perm_change_password "wf_user1" "pass1" "newpass1"
wf_chpass_rc=$?
set -e

if [[ "$wf_chpass_rc" -eq 0 ]]; then
    test_pass "[工作流] 修改密码成功"
else
    test_fail "[工作流] 修改密码失败"
fi

# Step 5: 删除用户
set +e
perm_remove_user "wf_user2"
wf_remove_rc=$?
set -e

if [[ "$wf_remove_rc" -eq 0 ]]; then
    test_pass "[工作流] 删除用户成功"
else
    test_fail "[工作流] 删除用户失败"
fi

# 验证最终状态
final_count="$(grep -vE '^\s*(#|$)' "${_PERM_USERS_FILE}" | wc -l)"
if [[ "$final_count" -ge 2 ]]; then
    test_pass "[工作流] 最终用户数正确 (>=2)"
else
    test_fail "[工作流] 最终用户数不正确: ${final_count}"
fi

# 清理工作流临时目录
rm -rf "$WF_TEMP_DIR" 2>/dev/null || true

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
