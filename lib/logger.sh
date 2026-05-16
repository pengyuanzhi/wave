#!/bin/bash
# ============================================================================
# lib/logger.sh — 结构化日志共享库
# ============================================================================
# 功能:
#   MO-001: 全场景日志采集 (hardware/vm/app/license/error)
#   MO-002: 一键日志导出 (tar.gz 打包)
#
# 日志格式:
#   [2026-05-16 14:30:00] [INFO] [vm] message
#
# 日志轮转:
#   按日期归档，单文件最大 10MB
#
# 使用方式:
#   source /opt/workspace/lib/logger.sh
#   log_init                         # 初始化日志目录
#   log_info  vm   "虚拟机启动成功"   # 写入 INFO 日志
#   log_warn  app  "内存使用率较高"   # 写入 WARN 日志
#   log_error vm   "虚拟机启动失败"   # 写入 ERROR 日志
#   log_export                       # 导出所有日志
# ============================================================================

# 防止重复加载
if [[ -n "${_LOGGER_SH_LOADED:-}" ]]; then
    return 0
fi
_LOGGER_SH_LOADED=1

# ============================================================================
# 内部常量
# ============================================================================

# 日志根目录（可通过环境变量 WORKSPACE_LOG_DIR 覆盖）
_LOG_DIR="${WORKSPACE_LOG_DIR:-/opt/workspace/logs}"

# 支持的日志类别
_LOG_CATEGORIES=("hardware" "vm" "app" "license" "error")

# 单文件最大尺寸 (字节): 10MB
_LOG_MAX_SIZE=$((10 * 1024 * 1024))

# ============================================================================
# 内部辅助函数
# ============================================================================

# _log_timestamp — 生成时间戳字符串
# 输出: YYYY-MM-DD HH:MM:SS
_log_timestamp() {
    date '+%Y-%m-%d %H:%M:%S'
}

# _log_date — 生成日期字符串
# 输出: YYYY-MM-DD
_log_date() {
    date '+%Y-%m-%d'
}

# _log_datetime_compact — 生成紧凑日期时间字符串（用于文件名）
# 输出: YYYYMMDD-HHMMSS
_log_datetime_compact() {
    date '+%Y%m%d-%H%M%S'
}

# _log_validate_category — 校验日志类别是否合法
# 参数: $1=类别名称
# 返回: 0=合法, 1=非法
_log_validate_category() {
    local category="$1"
    local cat
    for cat in "${_LOG_CATEGORIES[@]}"; do
        if [[ "$cat" == "$category" ]]; then
            return 0
        fi
    done
    return 1
}

# _log_print_info — 打印信息消息到终端
# 参数: $1=消息文本
_log_print_info() {
    if [[ -n "${BLUE:-}" && -n "${NC:-}" ]]; then
        echo -e "${BLUE}[LOG]${NC} $1"
    else
        echo "[LOG] $1"
    fi
}

# _log_print_ok — 打印成功消息到终端
# 参数: $1=消息文本
_log_print_ok() {
    if [[ -n "${GREEN:-}" && -n "${NC:-}" ]]; then
        echo -e "${GREEN}[LOG] ✓${NC} $1"
    else
        echo "[LOG] OK: $1"
    fi
}

# _log_print_warn — 打印警告消息到终端
# 参数: $1=消息文本
_log_print_warn() {
    if [[ -n "${YELLOW:-}" && -n "${NC:-}" ]]; then
        echo -e "${YELLOW}[LOG] ⚠${NC} $1"
    else
        echo "[LOG] WARN: $1"
    fi
}

# _log_print_error — 打印错误消息到终端
# 参数: $1=消息文本
_log_print_error() {
    if [[ -n "${RED:-}" && -n "${NC:-}" ]]; then
        echo -e "${RED}[LOG] ✗${NC} $1"
    else
        echo "[LOG] ERROR: $1"
    fi
}

# _log_rotate_file — 日志文件轮转
# 当文件超过 _LOG_MAX_SIZE 时，将其重命名为带日期后缀的归档文件
# 参数: $1=日志文件路径
_log_rotate_file() {
    local log_file="$1"

    # 文件不存在或未超过大小限制，无需轮转
    if [[ ! -f "$log_file" ]]; then
        return 0
    fi

    local file_size
    file_size="$(stat -c %s "$log_file" 2>/dev/null || echo "0")"

    if [[ "$file_size" -lt "$_LOG_MAX_SIZE" ]]; then
        return 0
    fi

    # 轮转: 重命名为带时间戳的归档文件
    local archive_file="${log_file}.$(_log_datetime_compact).old"
    mv "$log_file" "$archive_file"

    return 0
}

# _log_write — 写入日志条目到对应类别的日志文件
# 参数: $1=级别 (INFO/WARN/ERROR), $2=类别, $3=消息
_log_write() {
    local level="$1"
    local category="$2"
    local message="$3"

    # 校验类别
    if ! _log_validate_category "$category"; then
        _log_print_error "无效的日志类别: '${category}' (有效值: ${_LOG_CATEGORIES[*]})"
        return 1
    fi

    # 确保日志目录存在
    local category_dir="${_LOG_DIR}/${category}"
    if [[ ! -d "$category_dir" ]]; then
        mkdir -p "$category_dir" 2>/dev/null || {
            _log_print_error "无法创建日志目录: ${category_dir}"
            return 1
        }
    fi

    # 日志文件路径
    local log_file="${category_dir}/$(_log_date).log"

    # 检查是否需要轮转
    _log_rotate_file "$log_file"

    # 重新计算文件路径（轮转可能更改了文件名）
    log_file="${category_dir}/$(_log_date).log"

    # 格式化日志条目
    local timestamp
    timestamp="$(_log_timestamp)"
    local entry="[${timestamp}] [${level}] [${category}] ${message}"

    # 追加写入日志文件
    echo "$entry" >> "$log_file" 2>/dev/null || {
        _log_print_error "无法写入日志文件: ${log_file}"
        return 1
    }

    # 尝试设置 append-only 属性（需要 root 权限）
    if [[ "$(id -u)" -eq 0 ]]; then
        chattr +a "$log_file" 2>/dev/null || true
    fi

    return 0
}

# ============================================================================
# MO-001: 全场景日志采集
# ============================================================================

# log_init — 初始化日志目录结构
# 创建所有类别的日志子目录，并设置目录权限
# 返回: 0=成功, 1=失败
log_init() {
    # 创建日志根目录
    if [[ ! -d "$_LOG_DIR" ]]; then
        mkdir -p "$_LOG_DIR" 2>/dev/null || {
            _log_print_error "无法创建日志根目录: ${_LOG_DIR}"
            return 1
        }
    fi

    # 创建各类别子目录
    local cat
    for cat in "${_LOG_CATEGORIES[@]}"; do
        local category_dir="${_LOG_DIR}/${cat}"
        if [[ ! -d "$category_dir" ]]; then
            mkdir -p "$category_dir" 2>/dev/null || {
                _log_print_error "无法创建日志类别目录: ${category_dir}"
                return 1
            }
        fi
    done

    _log_print_ok "日志目录初始化完成: ${_LOG_DIR}"
    return 0
}

# log_info — 写入 INFO 级别日志
# 参数: $1=类别, $2=消息
# 返回: 0=成功, 1=失败
log_info() {
    local category="${1:-}"
    local message="${2:-}"

    if [[ -z "$category" ]]; then
        _log_print_error "log_info: 缺少日志类别参数"
        return 1
    fi
    if [[ -z "$message" ]]; then
        _log_print_error "log_info: 缺少日志消息参数"
        return 1
    fi

    _log_write "INFO" "$category" "$message"
}

# log_warn — 写入 WARN 级别日志
# 参数: $1=类别, $2=消息
# 返回: 0=成功, 1=失败
log_warn() {
    local category="${1:-}"
    local message="${2:-}"

    if [[ -z "$category" ]]; then
        _log_print_error "log_warn: 缺少日志类别参数"
        return 1
    fi
    if [[ -z "$message" ]]; then
        _log_print_error "log_warn: 缺少日志消息参数"
        return 1
    fi

    _log_write "WARN" "$category" "$message"
}

# log_error — 写入 ERROR 级别日志
# 参数: $1=类别, $2=消息
# 返回: 0=成功, 1=失败
log_error() {
    local category="${1:-}"
    local message="${2:-}"

    if [[ -z "$category" ]]; then
        _log_print_error "log_error: 缺少日志类别参数"
        return 1
    fi
    if [[ -z "$message" ]]; then
        _log_print_error "log_error: 缺少日志消息参数"
        return 1
    fi

    _log_write "ERROR" "$category" "$message"
}

# ============================================================================
# MO-002: 一键日志导出
# ============================================================================

# log_export — 将所有日志打包为 tar.gz 文件
# 输出文件: /tmp/workspace-logs-YYYYMMDD-HHMMSS.tar.gz
# 保留类别目录结构
# 返回: 0=成功, 1=失败
log_export() {
    # 检查日志目录是否存在
    if [[ ! -d "$_LOG_DIR" ]]; then
        _log_print_error "日志目录不存在: ${_LOG_DIR}"
        return 1
    fi

    # 检查是否有日志文件
    local log_count
    log_count="$(find "$_LOG_DIR" -name '*.log' -o -name '*.log.*.old' 2>/dev/null | wc -l)"
    if [[ "$log_count" -eq 0 ]]; then
        _log_print_warn "日志目录中没有日志文件"
        return 1
    fi

    # 生成导出文件名
    local export_file="/tmp/workspace-logs-$(_log_datetime_compact).tar.gz"

    # 打包日志（保留类别目录结构）
    _log_print_info "正在打包日志文件..."
    if tar -czf "$export_file" -C "$(dirname "$_LOG_DIR")" "$(basename "$_LOG_DIR")" 2>/dev/null; then
        local file_size
        file_size="$(stat -c %s "$export_file" 2>/dev/null || echo "未知")"
        if [[ "$file_size" != "未知" ]]; then
            if [[ "$file_size" -ge 1048576 ]]; then
                file_size="$((file_size / 1024 / 1024))MB"
            elif [[ "$file_size" -ge 1024 ]]; then
                file_size="$((file_size / 1024))KB"
            else
                file_size="${file_size}B"
            fi
        fi
        _log_print_ok "日志导出完成: ${export_file} (${file_size})"
        return 0
    else
        _log_print_error "日志打包失败"
        rm -f "$export_file" 2>/dev/null
        return 1
    fi
}
