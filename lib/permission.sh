#!/bin/bash
# ============================================================================
# lib/permission.sh — 两级权限管理共享库
# ============================================================================
# 功能:
#   PM-001: 两级权限体系 (admin/user)
#   PM-002: 操作权限隔离 (管理员独占操作 vs 普通用户受限操作)
#
# 角色定义:
#   admin — 运维管理员: 虚拟机管理、日志导出/清除、授权管理、用户管理、系统配置
#   user  — 普通用户: 启动授权应用、查看个人应用列表、修改个人偏好
#
# 用户配置文件:
#   /opt/workspace/etc/users.conf
#   格式: username:hashed_password:role
#
# 使用方式:
#   source /opt/workspace/lib/logger.sh
#   source /opt/workspace/lib/permission.sh
#   perm_init                              # 初始化用户配置
#   perm_get_current_role                  # 获取当前用户角色
#   perm_require_admin                     # 要求管理员权限
#   perm_create_user user1 pass123 admin   # 创建用户 (管理员)
#   perm_remove_user user1                 # 删除用户 (管理员)
#   perm_list_users                        # 列出所有用户
#   perm_change_password user1 old new     # 修改密码
# ============================================================================

# 防止重复加载
if [[ -n "${_PERMISSION_SH_LOADED:-}" ]]; then
    return 0
fi
_PERMISSION_SH_LOADED=1

# ============================================================================
# 内部常量
# ============================================================================

# 用户配置文件路径
_PERM_CONF_DIR="/opt/workspace/etc"
_PERM_USERS_FILE="${_PERM_CONF_DIR}/users.conf"

# 有效角色列表
_PERM_VALID_ROLES=("admin" "user")

# ============================================================================
# 内部辅助函数
# ============================================================================

# _perm_print_info — 打印信息消息
# 参数: $1=消息文本
_perm_print_info() {
    if [[ -n "${BLUE:-}" && -n "${NC:-}" ]]; then
        echo -e "${BLUE}[PERM]${NC} $1"
    else
        echo "[PERM] $1"
    fi
}

# _perm_print_ok — 打印成功消息
# 参数: $1=消息文本
_perm_print_ok() {
    if [[ -n "${GREEN:-}" && -n "${NC:-}" ]]; then
        echo -e "${GREEN}[PERM] ✓${NC} $1"
    else
        echo "[PERM] OK: $1"
    fi
}

# _perm_print_warn — 打印警告消息
# 参数: $1=消息文本
_perm_print_warn() {
    if [[ -n "${YELLOW:-}" && -n "${NC:-}" ]]; then
        echo -e "${YELLOW}[PERM] ⚠${NC} $1"
    else
        echo "[PERM] WARN: $1"
    fi
}

# _perm_print_error — 打印错误消息
# 参数: $1=消息文本
_perm_print_error() {
    if [[ -n "${RED:-}" && -n "${NC:-}" ]]; then
        echo -e "${RED}[PERM] ✗${NC} $1"
    else
        echo "[PERM] ERROR: $1"
    fi
}

# _perm_hash_password — 使用 sha256sum 计算密码哈希
# 参数: $1=明文密码
# 输出: sha256 哈希值 (小写十六进制)
_perm_hash_password() {
    local password="$1"
    echo -n "$password" | sha256sum | awk '{print $1}'
}

# _perm_validate_role — 校验角色是否合法
# 参数: $1=角色名称
# 返回: 0=合法, 1=非法
_perm_validate_role() {
    local role="$1"
    local r
    for r in "${_PERM_VALID_ROLES[@]}"; do
        if [[ "$r" == "$role" ]]; then
            return 0
        fi
    done
    return 1
}

# _perm_ensure_conf_dir — 确保配置目录存在
# 返回: 0=成功, 1=失败
_perm_ensure_conf_dir() {
    if [[ ! -d "$_PERM_CONF_DIR" ]]; then
        mkdir -p "$_PERM_CONF_DIR" 2>/dev/null || {
            _perm_print_error "无法创建配置目录: ${_PERM_CONF_DIR}"
            return 1
        }
    fi
    return 0
}

# _perm_log — 通过 logger.sh 记录权限操作日志
# 使用 "app" 类别 (logger.sh 支持的合法类别)
# 参数: $1=级别 (INFO/WARN/ERROR), $2=消息
_perm_log() {
    local level="$1"
    local message="$2"

    if declare -f log_info &>/dev/null; then
        case "$level" in
            INFO)
                log_info "app" "[权限] $message"
                ;;
            WARN)
                log_warn "app" "[权限] $message"
                ;;
            ERROR)
                log_error "app" "[权限] $message"
                ;;
        esac
    fi
}

# _perm_get_os_user — 获取当前操作系统用户名
# 输出: 用户名
_perm_get_os_user() {
    if [[ -n "${USER:-}" ]]; then
        echo "$USER"
    else
        whoami 2>/dev/null || echo "unknown"
    fi
}

# _perm_find_user — 在 users.conf 中查找用户
# 参数: $1=用户名
# 输出: 用户行 (username:hash:role), 空如果未找到
_perm_find_user() {
    local username="$1"

    if [[ ! -f "$_PERM_USERS_FILE" ]]; then
        return 1
    fi

    local line
    line="$(grep -m1 "^${username}:" "$_PERM_USERS_FILE" 2>/dev/null)" || true
    if [[ -n "$line" ]]; then
        echo "$line"
        return 0
    fi
    return 1
}

# ============================================================================
# PM-001: perm_init — 初始化用户配置
# ============================================================================
# 首次安装时创建默认管理员账户 (当前系统用户作为管理员)
# 如果 users.conf 已存在且非空，则不做任何修改
# 返回: 0=成功, 1=失败
perm_init() {
    # 确保配置目录存在
    if ! _perm_ensure_conf_dir; then
        return 1
    fi

    # 如果 users.conf 已存在且有内容，跳过初始化
    if [[ -f "$_PERM_USERS_FILE" ]] && [[ -s "$_PERM_USERS_FILE" ]]; then
        # 验证文件格式: 过滤掉注释和空行后检查是否有有效行
        local valid_lines
        valid_lines="$(grep -vE '^\s*(#|$)' "$_PERM_USERS_FILE" 2>/dev/null | wc -l)"
        if [[ "$valid_lines" -gt 0 ]]; then
            _perm_print_info "用户配置文件已存在: ${_PERM_USERS_FILE}"
            return 0
        fi
    fi

    # 创建默认管理员账户: 当前系统用户
    local current_user
    current_user="$(_perm_get_os_user)"

    if [[ -z "$current_user" || "$current_user" == "unknown" ]]; then
        _perm_print_error "无法获取当前系统用户名"
        return 1
    fi

    # 生成默认密码哈希 (与用户名相同的默认密码，首次登录后应修改)
    local default_hash
    default_hash="$(_perm_hash_password "$current_user")"

    # 写入 users.conf
    # 格式: username:hashed_password:role
    cat > "$_PERM_USERS_FILE" <<CONFHEAD
# Workspace 用户配置文件
# 格式: username:hashed_password:role
# 角色: admin (运维管理员) / user (普通用户)
# 首次安装自动生成，请及时修改默认密码
#
${current_user}:${default_hash}:admin
CONFHEAD

    if [[ $? -ne 0 ]]; then
        _perm_print_error "无法写入用户配置文件: ${_PERM_USERS_FILE}"
        return 1
    fi

    # 设置文件权限: 仅 root 可读写
    chmod 600 "$_PERM_USERS_FILE" 2>/dev/null

    _perm_print_ok "用户配置初始化完成"
    _perm_print_info "默认管理员: ${current_user} (请及时修改默认密码)"
    _perm_log "INFO" "用户配置初始化完成，默认管理员: ${current_user}"

    return 0
}

# ============================================================================
# PM-001: perm_get_current_role — 获取当前用户的角色
# ============================================================================
# 根据当前 OS 用户名查找 users.conf 中的角色
# 如果用户不在 users.conf 中，默认返回 "user"
# 输出: "admin" 或 "user"
# 返回: 0=成功
perm_get_current_role() {
    local current_user
    current_user="$(_perm_get_os_user)"

    # 如果 users.conf 不存在或为空，返回 user
    if [[ ! -f "$_PERM_USERS_FILE" ]] || [[ ! -s "$_PERM_USERS_FILE" ]]; then
        echo "user"
        return 0
    fi

    # 查找用户行
    local user_line
    user_line="$(_perm_find_user "$current_user")" || true

    if [[ -z "$user_line" ]]; then
        # 用户不在配置文件中，默认为普通用户
        echo "user"
        return 0
    fi

    # 提取角色 (第三个字段)
    local role
    role="$(echo "$user_line" | cut -d':' -f3)"

    if [[ -z "$role" ]]; then
        echo "user"
        return 0
    fi

    echo "$role"
    return 0
}

# ============================================================================
# PM-002: perm_require_admin — 要求管理员权限
# ============================================================================
# 检查当前用户是否为管理员，如果不是则退出并输出错误信息
# 返回: 0=是管理员 (继续执行), 1=非管理员 (已输出错误)
perm_require_admin() {
    local current_user
    current_user="$(_perm_get_os_user)"

    local role
    role="$(perm_get_current_role)"

    if [[ "$role" == "admin" ]]; then
        return 0
    fi

    _perm_print_error "权限不足: 当前用户 '${current_user}' 不是管理员 (当前角色: ${role})"
    _perm_print_error "以下操作需要管理员权限: 虚拟机管理、日志导出/清除、授权管理、用户管理、系统配置"
    _perm_log "WARN" "非管理员用户 '${current_user}' 尝试执行管理员操作"
    return 1
}

# ============================================================================
# PM-002: perm_create_user — 创建用户 (管理员操作)
# ============================================================================
# 参数: $1=用户名, $2=密码, $3=角色 (admin/user)
# 前置条件: 当前用户必须是管理员
# 返回: 0=成功, 1=失败
perm_create_user() {
    local username="${1:-}"
    local password="${2:-}"
    local role="${3:-}"

    # 参数校验
    if [[ -z "$username" ]]; then
        _perm_print_error "缺少用户名参数"
        return 1
    fi

    if [[ -z "$password" ]]; then
        _perm_print_error "缺少密码参数"
        return 1
    fi

    if [[ -z "$role" ]]; then
        _perm_print_error "缺少角色参数"
        return 1
    fi

    # 校验角色合法性
    if ! _perm_validate_role "$role"; then
        _perm_print_error "无效的角色: '${role}' (有效值: ${_PERM_VALID_ROLES[*]})"
        return 1
    fi

    # 校验用户名格式: 仅允许字母、数字、下划线、连字符
    if ! echo "$username" | grep -qE '^[a-zA-Z0-9_-]+$'; then
        _perm_print_error "用户名格式无效: '${username}' (仅允许字母、数字、下划线、连字符)"
        return 1
    fi

    # 检查当前用户是否为管理员
    if ! perm_require_admin; then
        return 1
    fi

    # 确保配置目录存在
    if ! _perm_ensure_conf_dir; then
        return 1
    fi

    # 如果 users.conf 不存在，先初始化
    if [[ ! -f "$_PERM_USERS_FILE" ]]; then
        perm_init
    fi

    # 检查用户是否已存在
    local existing
    existing="$(_perm_find_user "$username")" || true
    if [[ -n "$existing" ]]; then
        _perm_print_error "用户已存在: '${username}'"
        return 1
    fi

    # 计算密码哈希
    local password_hash
    password_hash="$(_perm_hash_password "$password")"

    # 追加用户记录
    echo "${username}:${password_hash}:${role}" >> "$_PERM_USERS_FILE" 2>/dev/null || {
        _perm_print_error "无法写入用户配置文件"
        return 1
    }

    _perm_print_ok "用户创建成功: '${username}' (角色: ${role})"
    _perm_log "INFO" "用户创建成功: '${username}' (角色: ${role})"

    return 0
}

# ============================================================================
# PM-002: perm_remove_user — 删除用户 (管理员操作)
# ============================================================================
# 参数: $1=用户名
# 前置条件: 当前用户必须是管理员
# 返回: 0=成功, 1=失败
perm_remove_user() {
    local username="${1:-}"

    # 参数校验
    if [[ -z "$username" ]]; then
        _perm_print_error "缺少用户名参数"
        return 1
    fi

    # 检查当前用户是否为管理员
    if ! perm_require_admin; then
        return 1
    fi

    # 检查配置文件存在
    if [[ ! -f "$_PERM_USERS_FILE" ]]; then
        _perm_print_error "用户配置文件不存在"
        return 1
    fi

    # 检查用户是否存在
    local existing
    existing="$(_perm_find_user "$username")" || true
    if [[ -z "$existing" ]]; then
        _perm_print_error "用户不存在: '${username}'"
        return 1
    fi

    # 防止删除最后一个管理员
    local admin_count
    admin_count="$(grep -vE '^\s*(#|$)' "$_PERM_USERS_FILE" | grep -c ':admin$' 2>/dev/null || echo "0")"
    local user_role
    user_role="$(echo "$existing" | cut -d':' -f3)"

    if [[ "$user_role" == "admin" && "$admin_count" -le 1 ]]; then
        _perm_print_error "无法删除最后一个管理员账户: '${username}'"
        _perm_print_error "系统必须至少保留一个管理员"
        return 1
    fi

    # 防止删除自己
    local current_user
    current_user="$(_perm_get_os_user)"
    if [[ "$username" == "$current_user" ]]; then
        _perm_print_error "无法删除当前登录用户: '${username}'"
        return 1
    fi

    # 删除用户行 (保留注释和空行)
    local temp_file
    temp_file="$(mktemp)"
    grep -v "^${username}:" "$_PERM_USERS_FILE" > "$temp_file" 2>/dev/null || true
    mv "$temp_file" "$_PERM_USERS_FILE" 2>/dev/null || {
        _perm_print_error "无法更新用户配置文件"
        rm -f "$temp_file" 2>/dev/null
        return 1
    }

    chmod 600 "$_PERM_USERS_FILE" 2>/dev/null

    _perm_print_ok "用户删除成功: '${username}'"
    _perm_log "INFO" "用户删除成功: '${username}'"

    return 0
}

# ============================================================================
# PM-002: perm_list_users — 列出所有用户
# ============================================================================
# 输出格式: 每行一个用户 "用户名 角色"
# 返回: 0=成功, 1=失败
perm_list_users() {
    # 检查配置文件存在
    if [[ ! -f "$_PERM_USERS_FILE" ]]; then
        _perm_print_warn "用户配置文件不存在"
        return 1
    fi

    # 过滤注释和空行，提取用户名和角色
    local user_count
    user_count="$(grep -vE '^\s*(#|$)' "$_PERM_USERS_FILE" | wc -l)"

    if [[ "$user_count" -eq 0 ]]; then
        _perm_print_warn "没有注册用户"
        return 1
    fi

    _perm_print_info "已注册用户列表 (共 ${user_count} 个):"
    printf "  %-20s %s\n" "用户名" "角色"
    printf "  %-20s %s\n" "--------------------" "--------"

    grep -vE '^\s*(#|$)' "$_PERM_USERS_FILE" | while IFS=: read -r uname _uhash urole; do
        if [[ -n "$uname" && -n "$urole" ]]; then
            local role_display
            case "$urole" in
                admin) role_display="运维管理员" ;;
                user)  role_display="普通用户" ;;
                *)     role_display="$urole" ;;
            esac
            printf "  %-20s %s\n" "$uname" "$role_display"
        fi
    done

    return 0
}

# ============================================================================
# PM-002: perm_change_password — 修改密码
# ============================================================================
# 参数: $1=用户名, $2=旧密码, $3=新密码
# 管理员可以修改任何用户的密码 (传入任意旧密码即可)
# 普通用户只能修改自己的密码 (需要验证旧密码)
# 返回: 0=成功, 1=失败
perm_change_password() {
    local username="${1:-}"
    local old_password="${2:-}"
    local new_password="${3:-}"

    # 参数校验
    if [[ -z "$username" ]]; then
        _perm_print_error "缺少用户名参数"
        return 1
    fi

    if [[ -z "$old_password" ]]; then
        _perm_print_error "缺少旧密码参数"
        return 1
    fi

    if [[ -z "$new_password" ]]; then
        _perm_print_error "缺少新密码参数"
        return 1
    fi

    # 检查配置文件存在
    if [[ ! -f "$_PERM_USERS_FILE" ]]; then
        _perm_print_error "用户配置文件不存在"
        return 1
    fi

    # 查找用户
    local user_line
    user_line="$(_perm_find_user "$username")" || true
    if [[ -z "$user_line" ]]; then
        _perm_print_error "用户不存在: '${username}'"
        return 1
    fi

    # 提取当前密码哈希和角色
    local current_hash user_role
    current_hash="$(echo "$user_line" | cut -d':' -f2)"
    user_role="$(echo "$user_line" | cut -d':' -f3)"

    # 获取当前用户角色
    local my_role
    my_role="$(perm_get_current_role)"
    local current_user
    current_user="$(_perm_get_os_user)"

    # 权限检查: 管理员可修改任何人，普通用户只能改自己
    if [[ "$my_role" != "admin" && "$username" != "$current_user" ]]; then
        _perm_print_error "权限不足: 普通用户只能修改自己的密码"
        _perm_log "WARN" "用户 '${current_user}' 尝试修改其他用户 '${username}' 的密码"
        return 1
    fi

    # 验证旧密码 (管理员修改他人密码时跳过旧密码验证)
    if [[ "$my_role" == "admin" && "$username" != "$current_user" ]]; then
        # 管理员修改他人密码，不需要验证旧密码
        :
    else
        # 修改自己的密码，必须验证旧密码
        local old_hash
        old_hash="$(_perm_hash_password "$old_password")"
        if [[ "$old_hash" != "$current_hash" ]]; then
            _perm_print_error "旧密码不正确"
            _perm_log "WARN" "用户 '${username}' 密码修改失败: 旧密码不正确"
            return 1
        fi
    fi

    # 计算新密码哈希
    local new_hash
    new_hash="$(_perm_hash_password "$new_password")"

    # 更新用户配置文件
    local temp_file
    temp_file="$(mktemp)"
    sed "s|^${username}:[^:]*:${user_role}$|${username}:${new_hash}:${user_role}|" \
        "$_PERM_USERS_FILE" > "$temp_file" 2>/dev/null || {
        _perm_print_error "无法更新用户配置文件"
        rm -f "$temp_file" 2>/dev/null
        return 1
    }

    mv "$temp_file" "$_PERM_USERS_FILE" 2>/dev/null || {
        _perm_print_error "无法写入用户配置文件"
        rm -f "$temp_file" 2>/dev/null
        return 1
    }

    chmod 600 "$_PERM_USERS_FILE" 2>/dev/null

    _perm_print_ok "密码修改成功: '${username}'"
    _perm_log "INFO" "用户 '${username}' 密码修改成功"

    return 0
}
