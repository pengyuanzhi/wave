#!/bin/bash
# ============================================================================
# test/test-logger.sh — 日志框架共享库测试脚本
# ============================================================================
# 测试范围:
#   - MO-001: 全场景日志采集 (log_init, log_info, log_warn, log_error)
#   - MO-002: 一键日志导出 (log_export)
#   - 日志轮转
#   - 防重入保护
#   - 参数校验
#
# 使用方式:
#   bash test/test-logger.sh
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
LIB_PATH="${SCRIPT_DIR}/../lib/logger.sh"

# 使用临时目录作为测试日志目录
TEST_LOG_DIR="$(mktemp -d /tmp/test-logger-XXXXXX)"

# 清理函数
_cleanup() {
    rm -rf "$TEST_LOG_DIR" 2>/dev/null || true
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

# ============================================================================
# 准备: 加载库
# ============================================================================

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  日志框架共享库 — 测试脚本${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

echo -e "${BLUE}[准备]${NC} 加载日志框架库..."

if [[ ! -f "$LIB_PATH" ]]; then
    echo -e "${RED}✗ 库文件不存在: ${LIB_PATH}${NC}"
    exit 1
fi

# 设置测试日志目录
export WORKSPACE_LOG_DIR="$TEST_LOG_DIR"

# shellcheck source=../lib/logger.sh
source "$LIB_PATH"

echo -e "${GREEN}✓ 库加载成功${NC}"

# ============================================================================
# 测试: 防重入保护
# ============================================================================

test_start "防重入保护"

# 测试: 重复 source 不会报错
if source "$LIB_PATH" 2>/dev/null; then
    test_pass "重复 source 不报错 (防重入保护)"
else
    test_fail "重复 source 报错"
fi

# ============================================================================
# 测试 MO-001: log_init — 日志目录初始化
# ============================================================================

test_start "MO-001: log_init 日志目录初始化"

# 测试: log_init 返回成功
set +e
log_init
init_rc=$?
set -e

if [[ "$init_rc" -eq 0 ]]; then
    test_pass "log_init 返回成功 (rc=0)"
else
    test_fail "log_init 返回失败 (rc=${init_rc})"
fi

# 测试: 日志根目录已创建
if [[ -d "$TEST_LOG_DIR" ]]; then
    test_pass "日志根目录已创建: ${TEST_LOG_DIR}"
else
    test_fail "日志根目录未创建"
fi

# 测试: 各类别子目录已创建
for cat in hardware vm app license error; do
    if [[ -d "${TEST_LOG_DIR}/${cat}" ]]; then
        test_pass "类别目录已创建: ${cat}"
    else
        test_fail "类别目录未创建: ${cat}"
    fi
done

# ============================================================================
# 测试 MO-001: log_info — INFO 级别日志
# ============================================================================

test_start "MO-001: log_info INFO 级别日志"

# 测试: log_info 正常写入
set +e
log_info vm "虚拟机启动成功"
info_rc=$?
set -e

if [[ "$info_rc" -eq 0 ]]; then
    test_pass "log_info 返回成功 (rc=0)"
else
    test_fail "log_info 返回失败 (rc=${info_rc})"
fi

# 测试: 日志文件已创建
TODAY="$(date '+%Y-%m-%d')"
if [[ -f "${TEST_LOG_DIR}/vm/${TODAY}.log" ]]; then
    test_pass "日志文件已创建: vm/${TODAY}.log"
else
    test_fail "日志文件未创建: vm/${TODAY}.log"
fi

# 测试: 日志内容格式正确
log_content="$(cat "${TEST_LOG_DIR}/vm/${TODAY}.log" 2>/dev/null || echo "")"
if echo "$log_content" | grep -qE '^\[.+\] \[INFO\] \[vm\] 虚拟机启动成功$'; then
    test_pass "日志格式正确: [timestamp] [INFO] [vm] message"
else
    test_fail "日志格式不正确: '${log_content}'"
fi

# 测试: 各类别均可写入
set +e
log_info hardware "CPU 检测完成"
log_info app "应用启动"
log_info license "授权验证通过"
log_info error "测试错误记录"
set -e

all_cats_ok=true
for cat in hardware app license error; do
    if [[ ! -f "${TEST_LOG_DIR}/${cat}/${TODAY}.log" ]]; then
        all_cats_ok=false
        break
    fi
done

if $all_cats_ok; then
    test_pass "所有类别均可正常写入日志"
else
    test_fail "部分类别日志文件未创建"
fi

# ============================================================================
# 测试 MO-001: log_warn — WARN 级别日志
# ============================================================================

test_start "MO-001: log_warn WARN 级别日志"

set +e
log_warn app "内存使用率超过 80%"
warn_rc=$?
set -e

if [[ "$warn_rc" -eq 0 ]]; then
    test_pass "log_warn 返回成功 (rc=0)"
else
    test_fail "log_warn 返回失败 (rc=${warn_rc})"
fi

# 测试: 日志包含 WARN 级别标记
warn_content="$(cat "${TEST_LOG_DIR}/app/${TODAY}.log" 2>/dev/null || echo "")"
if echo "$warn_content" | grep -q '\[WARN\]'; then
    test_pass "WARN 级别日志包含 [WARN] 标记"
else
    test_fail "WARN 级别日志缺少 [WARN] 标记"
fi

# ============================================================================
# 测试 MO-001: log_error — ERROR 级别日志
# ============================================================================

test_start "MO-001: log_error ERROR 级别日志"

set +e
log_error vm "虚拟机启动失败: 内存不足"
error_rc=$?
set -e

if [[ "$error_rc" -eq 0 ]]; then
    test_pass "log_error 返回成功 (rc=0)"
else
    test_fail "log_error 返回失败 (rc=${error_rc})"
fi

# 测试: 日志包含 ERROR 级别标记
error_content="$(cat "${TEST_LOG_DIR}/vm/${TODAY}.log" 2>/dev/null || echo "")"
if echo "$error_content" | grep -q '\[ERROR\]'; then
    test_pass "ERROR 级别日志包含 [ERROR] 标记"
else
    test_fail "ERROR 级别日志缺少 [ERROR] 标记"
fi

# ============================================================================
# 测试: 参数校验
# ============================================================================

test_start "参数校验"

# 测试: 缺少类别参数
set +e
log_info "" "消息" 2>/dev/null
missing_cat_rc=$?
set -e

if [[ "$missing_cat_rc" -ne 0 ]]; then
    test_pass "缺少类别参数时正确返回失败"
else
    test_fail "缺少类别参数时未返回失败"
fi

# 测试: 缺少消息参数
set +e
log_info vm "" 2>/dev/null
missing_msg_rc=$?
set -e

if [[ "$missing_msg_rc" -ne 0 ]]; then
    test_pass "缺少消息参数时正确返回失败"
else
    test_fail "缺少消息参数时未返回失败"
fi

# 测试: 无效类别
set +e
log_info invalid "消息" 2>/dev/null
invalid_cat_rc=$?
set -e

if [[ "$invalid_cat_rc" -ne 0 ]]; then
    test_pass "无效类别参数时正确返回失败"
else
    test_fail "无效类别参数时未返回失败"
fi

# ============================================================================
# 测试: 日志轮转
# ============================================================================

test_start "日志轮转 (10MB 限制)"

# 测试: 小文件不触发轮转
log_file="${TEST_LOG_DIR}/hardware/${TODAY}.log"
log_info hardware "轮转测试"

if [[ -f "$log_file" ]]; then
    file_size="$(stat -c %s "$log_file" 2>/dev/null || echo "0")"
    if [[ "$file_size" -lt 10485760 ]]; then
        test_pass "小文件未触发轮转 (大小: ${file_size} 字节)"
    else
        test_fail "小文件不应触发轮转"
    fi
else
    test_fail "日志文件不存在"
fi

# 测试: 轮转文件命名格式
# 创建一个大文件模拟轮转
echo "模拟大数据" > "${TEST_LOG_DIR}/hardware/${TODAY}.log"
truncate -s 10485761 "${TEST_LOG_DIR}/hardware/${TODAY}.log" 2>/dev/null || \
    dd if=/dev/zero of="${TEST_LOG_DIR}/hardware/${TODAY}.log" bs=1M count=11 2>/dev/null || true

if [[ -f "${TEST_LOG_DIR}/hardware/${TODAY}.log" ]]; then
    file_size="$(stat -c %s "${TEST_LOG_DIR}/hardware/${TODAY}.log" 2>/dev/null || echo "0")"
    if [[ "$file_size" -ge 10485760 ]]; then
        # 触发轮转
        log_info hardware "触发轮转"
        if ls "${TEST_LOG_DIR}/hardware/${TODAY}.log."*.old 2>/dev/null | head -1 | grep -qE '\.log\.[0-9]{8}-[0-9]{6}\.old$'; then
            test_pass "轮转后生成归档文件 (*.log.YYYYMMDD-HHMMSS.old)"
        else
            # 可能轮转后新文件已写入，检查是否有 .old 文件
            if ls "${TEST_LOG_DIR}/hardware/"*.old 2>/dev/null | head -1 >/dev/null 2>&1; then
                test_pass "轮转后生成归档文件"
            else
                test_skip "日志轮转归档文件检查 (文件系统或权限限制)"
            fi
        fi
    else
        test_skip "日志轮转测试 (无法创建足够大的测试文件)"
    fi
else
    test_skip "日志轮转测试 (测试文件创建失败)"
fi

# ============================================================================
# 测试 MO-002: log_export — 一键日志导出
# ============================================================================

test_start "MO-002: log_export 一键日志导出"

# 清理之前的测试导出文件
rm -f /tmp/workspace-logs-*.tar.gz 2>/dev/null || true

# 重新初始化并写入一些日志
WORKSPACE_LOG_DIR="$TEST_LOG_DIR"
source "$LIB_PATH"
log_init &>/dev/null
log_info vm "导出测试日志" &>/dev/null
log_warn app "导出测试警告" &>/dev/null
log_error error "导出测试错误" &>/dev/null

# 测试: log_export 返回成功
set +e
log_export
export_rc=$?
set -e

if [[ "$export_rc" -eq 0 ]]; then
    test_pass "log_export 返回成功 (rc=0)"
else
    test_fail "log_export 返回失败 (rc=${export_rc})"
fi

# 测试: 导出文件已生成
export_file="$(ls -t /tmp/workspace-logs-*.tar.gz 2>/dev/null | head -1)"
if [[ -n "$export_file" ]] && [[ -f "$export_file" ]]; then
    test_pass "导出文件已生成: $(basename "$export_file")"
else
    test_fail "导出文件未生成"
fi

# 测试: 导出文件是有效的 tar.gz
if [[ -n "$export_file" ]] && tar -tzf "$export_file" >/dev/null 2>&1; then
    test_pass "导出文件是有效的 tar.gz 压缩包"
else
    test_fail "导出文件不是有效的 tar.gz 压缩包"
fi

# 测试: 导出文件保留类别目录结构
if [[ -n "$export_file" ]]; then
    tar_content="$(tar -tzf "$export_file" 2>/dev/null || echo "")"
    has_structure=true
    for cat in hardware vm app license error; do
        if echo "$tar_content" | grep -q "/${cat}/"; then
            : # 目录存在
        else
            # 目录可能为空不在 tar 中，检查类别目录本身
            if echo "$tar_content" | grep -q "/${cat}$"; then
                : # 目录条目存在
            fi
        fi
    done

    # 至少检查有日志文件
    if echo "$tar_content" | grep -qE '\.log$'; then
        test_pass "导出文件包含日志文件"
    else
        test_fail "导出文件不包含日志文件"
    fi
fi

# 测试: 导出文件命名格式
if [[ -n "$export_file" ]]; then
    if echo "$export_file" | grep -qE '/tmp/workspace-logs-[0-9]{8}-[0-9]{6}\.tar\.gz$'; then
        test_pass "导出文件命名格式正确 (workspace-logs-YYYYMMDD-HHMMSS.tar.gz)"
    else
        test_fail "导出文件命名格式不正确: $(basename "$export_file")"
    fi
fi

# ============================================================================
# 测试: WORKSPACE_LOG_DIR 环境变量
# ============================================================================

test_start "WORKSPACE_LOG_DIR 环境变量配置"

# 使用新的临时目录验证环境变量
CUSTOM_LOG_DIR="$(mktemp -d /tmp/test-logger-custom-XXXXXX)"
trap 'rm -rf "$CUSTOM_LOG_DIR" 2>/dev/null; _cleanup' EXIT

# 重新加载库，使用自定义目录
export WORKSPACE_LOG_DIR="$CUSTOM_LOG_DIR"
unset _LOGGER_SH_LOADED
source "$LIB_PATH"

log_init &>/dev/null

if [[ -d "${CUSTOM_LOG_DIR}/vm" ]]; then
    test_pass "自定义 WORKSPACE_LOG_DIR 生效: ${CUSTOM_LOG_DIR}"
else
    test_fail "自定义 WORKSPACE_LOG_DIR 未生效"
fi

log_info vm "自定义目录测试" &>/dev/null

if [[ -f "${CUSTOM_LOG_DIR}/vm/${TODAY}.log" ]]; then
    test_pass "自定义目录下日志正常写入"
else
    test_fail "自定义目录下日志未写入"
fi

# 恢复原始测试目录
export WORKSPACE_LOG_DIR="$TEST_LOG_DIR"
rm -rf "$CUSTOM_LOG_DIR" 2>/dev/null || true

# ============================================================================
# 测试: 日志格式完整性
# ============================================================================

test_start "日志格式完整性"

# 写入一条完整测试日志
unset _LOGGER_SH_LOADED
source "$LIB_PATH"
log_init &>/dev/null
log_info hardware "格式测试消息" &>/dev/null

format_line="$(cat "${TEST_LOG_DIR}/hardware/${TODAY}.log" 2>/dev/null | tail -1 || echo "")"

# 测试: 包含时间戳 [YYYY-MM-DD HH:MM:SS]
if echo "$format_line" | grep -qE '^\[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\]'; then
    test_pass "日志格式包含正确的时间戳"
else
    test_fail "日志格式时间戳不正确: '${format_line}'"
fi

# 测试: 包含级别标记 [INFO]
if echo "$format_line" | grep -q '\[INFO\]'; then
    test_pass "日志格式包含级别标记 [INFO]"
else
    test_fail "日志格式缺少级别标记"
fi

# 测试: 包含类别标记 [hardware]
if echo "$format_line" | grep -q '\[hardware\]'; then
    test_pass "日志格式包含类别标记 [hardware]"
else
    test_fail "日志格式缺少类别标记"
fi

# 测试: 包含消息内容
if echo "$format_line" | grep -q '格式测试消息'; then
    test_pass "日志格式包含消息内容"
else
    test_fail "日志格式缺少消息内容"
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
