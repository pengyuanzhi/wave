# 海光平台 Workspace Tools 商业化实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 将现有 workspace-tools 开源工具集改造为海光平台 openEuler 商业化产品，增加硬件检测、License 授权、增强日志、权限分级等商业化功能。

**Architecture:** 在现有 bash 脚本 + PyQt5 架构上扩展。新增共享函数库（`lib/`）提供硬件检测、License 校验、日志记录等跨模块能力。License 服务以 bash 守护进程 + systemd unit 实现。管理控制台基于 PyQt5 扩展现有 workspace-config.py。安装流程通过增强 RPM spec + 安装向导脚本实现。

**Tech Stack:** Bash 5.x, Python 3 + PyQt5, libvirt/virsh, FreeRDP, systemd, rpm-build, dmidecode/lshw

**Spec:** `docs/requirements/REQUIREMENTS.md` V1.3（46 项需求：P0=28, P1=16, P2=2）

---

## 文件结构

### 新建文件

| 文件 | 职责 |
|------|------|
| `lib/hardware.sh` | 硬件检测函数库：CPU 识别、虚拟化检测、指纹采集、兼容性校验 |
| `lib/license.sh` | License 引擎函数库：指纹生成、授权文件解析、三层校验、版本管理、防盗版 |
| `lib/logger.sh` | 日志框架函数库：分级日志、分类存储、一键导出 |
| `lib/network.sh` | 网络配置函数库：桥接/NAT 自动配置、端口放行 |
| `lib/permission.sh` | 权限管理函数库：角色判断、操作鉴权 |
| `workspace-license.sh` | License 守护进程：systemd 服务、定时校验、硬件变更检测 |
| `workspace-installer.sh` | 图形化安装向导：硬件检测、依赖部署、License 初始化 |
| `workspace-console.py` | 管理控制台 GUI（PyQt5）：整合配置、应用管理、License、日志、监控 |
| `etc/workspace-license.service` | systemd 服务单元文件 |
| `etc/workspace.conf.template` | 增强版配置文件模板 |
| `etc/hygon-cpu-list.conf` | 海光 CPU 型号支持列表 |

### 修改文件

| 文件 | 修改范围 |
|------|----------|
| `workspace-launcher.sh` | 增加硬件检测、License 校验、增强日志、文件拖拽支持 |
| `workspace-config.py` | 增加智能推荐、Virtio 预装、网络自动配置、权限检查 |
| `workspace-app.sh` | 增强：批量快捷方式、授权绑定、自定义配置、任务栏常驻、权限检查 |
| `workspace-connect.sh` | 增加日志记录、License 校验 |
| `compile.sh` | 增加新文件编译（lib/*.sh, workspace-license.sh 等） |
| `package-rpm.sh` | 增加 systemd unit、配置模板、安装向导集成 |
| `workspace-tools.spec` | 增加 systemd 依赖、service 文件、post-install 钩子 |
| `workspace.conf` | 增加 License、日志、权限相关配置项 |

---

## 任务依赖图

```
Task 1 (硬件检测库) ──┬──> Task 4 (License 系统)
                      │         │
Task 2 (日志框架) ────┤         ├──> Task 8 (增强 Launcher)
                      │         │
Task 3 (网络配置库) ──┤         ├──> Task 9 (增强 App 管理)
                      │         │
                      └─────────┼──> Task 10 (管理控制台)
                                │
Task 5 (权限管理库) ──┬────────> Task 11 (安装部署)
                      │
Task 6 (RDP 优化)     │
Task 7 (数据互通) ────┘
```

---

## Task 1: 硬件检测共享库 (`lib/hardware.sh`)

**需求覆盖:** HW-001, HW-002, HW-003, HW-004

**Files:**
- Create: `lib/hardware.sh`
- Create: `etc/hygon-cpu-list.conf`
- Create: `test/test-hardware.sh`

- [ ] **Step 1: 创建海光 CPU 支持列表配置**

```bash
# etc/hygon-cpu-list.conf
# 格式: 系列 代次 型号关键字 核心范围
# Hygon 3000 series (3rd gen)
HYGON_3000="C86 3***"
# Hygon 5000 series (4th gen)
HYGON_5000="C86 5***"
# Hygon 7000 series (5th gen)
HYGON_7000="C86 7***"
```

- [ ] **Step 2: 创建硬件检测库骨架**

`lib/hardware.sh` 需实现以下函数（source 即可用）：

```bash
#!/bin/bash
# lib/hardware.sh - 海光硬件检测共享库

# HW-001: CPU 自动识别
# 输出到全局变量: HW_CPU_MODEL, HW_CPU_CORES, HW_CPU_FREQ, HW_CPU_GEN, HW_VIRT_ENABLED
detect_hygon_cpu() { ... }

# HW-002: 虚拟化状态检测
# 返回: 0=已开启, 1=未开启
check_virtualization() { ... }

# HW-003: 硬件指纹采集
# 输出到全局变量: HW_FINGERPRINT (SHA256 哈希)
# 原始数据: HW_CPU_SERIAL, HW_BOARD_SERIAL, HW_DISK_ID, HW_MAC_ADDR
collect_hardware_fingerprint() { ... }

# HW-004: 硬件兼容性校验
# 返回: 0=通过, 1=不满足
check_hardware_compatibility() { ... }
```

- [ ] **Step 3: 实现 `detect_hygon_cpu()`**

使用 `lscpu` + `dmidecode -t processor` 获取 CPU 信息。解析海光型号命名规则识别代次（3000→3代, 5000→4代, 7000→5代）。检查 `/proc/cpuinfo` 中 `flags` 字段确认虚拟化（svm/vmx）。

- [ ] **Step 4: 实现 `check_virtualization()`**

检查 `/sys/module/kvm_amd/parameters` 或 `/proc/cpuinfo` flags 中 `svm` 标志。未开启时输出 BIOS 引导说明文本。

- [ ] **Step 5: 实现 `collect_hardware_fingerprint()`**

```bash
collect_hardware_fingerprint() {
    HW_CPU_SERIAL=$(dmidecode -t processor 2>/dev/null | grep "Serial Number" | head -1 | awk '{print $NF}')
    HW_BOARD_SERIAL=$(dmidecode -t baseboard 2>/dev/null | grep "Serial Number" | head -1 | awk '{print $NF}')
    HW_DISK_ID=$(lsblk -ndo SERIAL $(findmnt -n -o SOURCE /) 2>/dev/null | head -1)
    HW_MAC_ADDR=$(ip link show | grep -m1 "link/ether" | awk '{print $2}')
    HW_RAW_FINGERPRINT="${HW_CPU_SERIAL}:${HW_BOARD_SERIAL}:${HW_DISK_ID}:${HW_MAC_ADDR}"
    HW_FINGERPRINT=$(echo -n "$HW_RAW_FINGERPRINT" | sha256sum | awk '{print $1}')
}
```

- [ ] **Step 6: 实现 `check_hardware_compatibility()`**

校验：CPU 型号在 `etc/hygon-cpu-list.conf` 白名单内、`/etc/os-release` 中 ID=openEuler 且 VERSION_ID≥22.03、`free -g` 总内存≥8、`df` 根分区剩余≥100GB。

- [ ] **Step 7: 编写测试脚本 `test/test-hardware.sh`**

测试每个函数在真实海光环境和非海光环境下的输出，验证指纹生成一致性。

- [ ] **Step 8: 运行测试**

```bash
bash test/test-hardware.sh
```

- [ ] **Step 9: 提交**

```bash
git add lib/hardware.sh etc/hygon-cpu-list.conf test/test-hardware.sh
git commit -m "feat(hardware): 添加海光硬件检测共享库 (HW-001~004)"
```

---

## Task 2: 日志框架共享库 (`lib/logger.sh`)

**需求覆盖:** MO-001, MO-002

**Files:**
- Create: `lib/logger.sh`
- Create: `test/test-logger.sh`

- [ ] **Step 1: 创建日志框架**

`lib/logger.sh` 实现：

```bash
#!/bin/bash
# lib/logger.sh - 日志框架共享库

# 初始化日志目录
# LOG_DIR 默认 /opt/workspace/logs
# 子目录: hardware/ vm/ app/ license/ error/
log_init() { ... }

# 分级日志: log_info/log_warn/log_error <category> <message>
# category: hardware|vm|app|license|error
# 格式: [2026-05-16 14:30:00] [INFO] [vm] message
log_info() { ... }
log_warn() { ... }
log_error() { ... }

# MO-002: 日志一键导出
# 打包 /opt/workspace/logs/ 全部内容为 tar.gz
# 输出到 /tmp/workspace-logs-YYYYMMDD-HHMMSS.tar.gz
log_export() { ... }
```

日志文件按日期自动轮转，单文件最大 10MB。使用 `append-only` 属性保护日志完整性。

- [ ] **Step 2: 编写测试**

验证日志写入、分类、导出功能。

- [ ] **Step 3: 提交**

```bash
git add lib/logger.sh test/test-logger.sh
git commit -m "feat(logger): 添加日志框架共享库 (MO-001, MO-002)"
```

---

## Task 3: 网络配置共享库 (`lib/network.sh`)

**需求覆盖:** VM-005

**Files:**
- Create: `lib/network.sh`
- Create: `test/test-network.sh`

- [ ] **Step 1: 创建网络配置库**

```bash
#!/bin/bash
# lib/network.sh - 网络自动配置共享库

# 检测当前网络模式
# 返回: "bridge" 或 "nat"
net_detect_mode() { ... }

# 配置 libvirt NAT 网络（默认模式）
# 确保 default 网络活跃，VM 使用该网络
net_setup_nat() { ... }

# 配置桥接网络
# 创建 br0 桥接，绑定主网卡
net_setup_bridge() { ... }

# 放行 3389 端口
# 使用 firewall-cmd 或 iptables
net_allow_rdp_port() { ... }

# 自动配置：检测网络环境，选择最优模式
# 返回: 0=成功
net_auto_configure() { ... }
```

- [ ] **Step 2: 编写测试**

验证 NAT 模式配置、端口放行。

- [ ] **Step 3: 提交**

```bash
git add lib/network.sh test/test-network.sh
git commit -m "feat(network): 添加网络自动配置库 (VM-005)"
```

---

## Task 4: License 授权系统

**需求覆盖:** LC-001~007

**Files:**
- Create: `lib/license.sh`
- Create: `workspace-license.sh`
- Create: `etc/workspace-license.service`
- Create: `test/test-license.sh`

### 4A: License 引擎库

- [ ] **Step 1: 创建 License 引擎库 `lib/license.sh`**

```bash
#!/bin/bash
# lib/license.sh - License 授权引擎

# LC-001: 硬件绑定验证
# 比对当前硬件指纹与授权文件中记录的指纹
# 返回: 0=匹配, 1=不匹配
license_verify_binding() { ... }

# LC-002: 授权文件解析
# 解析 /opt/workspace/.license/license.dat
# 输出到全局变量: LIC_VERSION, LIC_EXPIRY, LIC_VM_LIMIT, LIC_APP_LIMIT, LIC_FINGERPRINT, LIC_SIGNATURE
license_parse() { ... }

# LC-003: 离线激活
# 导出设备指纹文件
license_export_fingerprint() { ... }
# 导入 License 文件并校验
license_import() { ... }

# LC-004: 三层校验
# 校验函数，供各模块调用
# 返回: 0=有效, 1=无效/过期/未激活
license_check() { ... }

# LC-005: 静默校验（定时调用）
# 检测硬件变更、时间篡改
license_silent_check() { ... }

# LC-006: 版本管理
# 输出当前授权版本信息
license_get_version() { ... }

# LC-007: 防盗版检测
# 时间回拨检测（单调时钟对比）、黑名单检查
license_anti_piracy_check() { ... }

# 检查授权是否激活
license_is_activated() { ... }

# 获取剩余天数
license_days_remaining() { ... }
```

授权文件格式（私有二进制，base64 编码）：
```
FINGERPRINT=<sha256>
VERSION=<trial|standard|enterprise|batch>
EXPIRY=<YYYY-MM-DD>
VM_LIMIT=<N>
APP_LIMIT=<N|unlimited>
SIGNATURE=<hmac-sha256>
TIMESTAMP=<epoch>
```

- [ ] **Step 2: 实现核心函数**

指纹绑定验证、授权文件解析与校验、离线激活导出/导入。

- [ ] **Step 3: 实现防盗版机制**

使用 `/proc/uptime` 获取单调时钟，对比 wall clock。允许 ±5 分钟 NTP 偏差。时间回拨超过 5 分钟触发授权失效。

- [ ] **Step 4: 编写测试 `test/test-license.sh`**

创建测试用 License 文件，验证解析、校验、过期、指纹不匹配等场景。

- [ ] **Step 5: 提交**

```bash
git add lib/license.sh test/test-license.sh
git commit -m "feat(license): 添加 License 授权引擎库 (LC-001~007)"
```

### 4B: License 守护进程

- [ ] **Step 6: 创建 License 服务 `workspace-license.sh`**

```bash
#!/bin/bash
# workspace-license.sh - License 守护进程
# 作为 systemd 服务运行，每 5 分钟执行静默校验

CHECK_INTERVAL=300  # 5 分钟
LOG_TAG="workspace-license"

while true; do
    source /opt/workspace/lib/license.sh
    source /opt/workspace/lib/hardware.sh
    source /opt/workspace/lib/logger.sh

    log_init
    result=$(license_silent_check 2>&1)
    if [ $? -ne 0 ]; then
        log_error "license" "授权校验失败: $result"
    fi

    sleep $CHECK_INTERVAL
done
```

- [ ] **Step 7: 创建 systemd 服务文件 `etc/workspace-license.service`**

```ini
[Unit]
Description=Workspace License Service
After=network.target libvirtd.service

[Service]
Type=simple
ExecStart=/opt/workspace/workspace-license.sh
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
```

- [ ] **Step 8: 提交**

```bash
git add workspace-license.sh etc/workspace-license.service
git commit -m "feat(license): 添加 License 守护进程和 systemd 服务"
```

---

## Task 5: 权限管理共享库 (`lib/permission.sh`)

**需求覆盖:** PM-001, PM-002

**Files:**
- Create: `lib/permission.sh`
- Create: `test/test-permission.sh`

- [ ] **Step 1: 创建权限管理库**

```bash
#!/bin/bash
# lib/permission.sh - 权限管理共享库

# 配置文件: /opt/workspace/etc/users.conf
# 格式: username:role (admin|user)

# 获取当前用户角色
# 返回: "admin" 或 "user"
perm_get_current_role() { ... }

# 检查当前用户是否为管理员
# 返回: 0=是, 1=否
perm_require_admin() { ... }

# 创建管理员账户
# perm_create_admin <username> <password>
perm_create_admin() { ... }

# 列出所有用户
perm_list_users() { ... }
```

首次安装时，安装向导调用 `perm_create_admin` 创建管理员账户。所有需要管理员权限的操作前调用 `perm_require_admin`，非管理员时提示并退出。

- [ ] **Step 2: 编写测试**

验证角色判断、权限拒绝。

- [ ] **Step 3: 提交**

```bash
git add lib/permission.sh test/test-permission.sh
git commit -m "feat(permission): 添加权限管理库 (PM-001, PM-002)"
```

---

## Task 6: RDP/RemoteApp 增强

**需求覆盖:** RD-003, RD-004, RD-006~010

**Files:**
- Modify: `workspace-launcher.sh:471-553` (runCommand 函数)

- [ ] **Step 1: 增强 FreeRDP 启动参数（RD-003 图形优化）**

在 `runCommand()` 中优化 xfreerdp 参数：
```bash
# 现有参数基础上增加:
# /gfx:AVC444  (H.264 压缩，降低带宽)
# /gfx-h264:AVC444  (4K 优化)
# /network:auto  (自动网络类型检测)
# +auto-reconnect  (断线重连)
# /audio-mode:0  (音频重定向 RD-010)
# /microphone:sys:alsa  (音频输入)
# /printer  (打印机重定向 RD-003→DT-003)
```

- [ ] **Step 2: 增加剪贴板文件支持（RD-006 增强）**

确认 `+clipboard` 参数启用，增加 `/clipboard:use-system-decorations` 支持。

- [ ] **Step 3: 增加音频重定向参数（RD-010）**

添加 `/audio-mode:0 /sound:sys:alsa` 参数。检测 PulseAudio/PipeWire 音频系统自动选择。

- [ ] **Step 4: 增加分辨率自适应（RD-009）**

通过 `xdpyinfo` 获取当前屏幕分辨率，动态设置 `/size:WxH` 参数。支持多显示器通过 `/monitors` 参数。

- [ ] **Step 5: 测试实际 RemoteApp 连接**

手动验证：音频播放、剪贴板共享、分辨率自适应、多应用并行。

- [ ] **Step 6: 提交**

```bash
git add workspace-launcher.sh
git commit -m "feat(rdp): 增强 RemoteApp 参数（音频/剪贴板/分辨率/图形优化）"
```

---

## Task 7: 数据与外设互通增强

**需求覆盖:** DT-004

**Files:**
- Modify: `workspace-launcher.sh` (runCommand 函数中的驱动映射)

- [ ] **Step 1: 增加文件拖拽/复制传输支持（DT-004）**

FreeRDP 驱动重定向已支持文件拖拽。确认以下参数已正确配置：
```bash
# 确保 /drive 参数启用且路径正确
# 现有: /drive:LinuxHome,$HOME /drive:Workspace,${SCRIPT_DIR_PATH}
# 增加中文桌面路径支持
DESKTOP_DIR=$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")
# /drive:桌面,${DESKTOP_DIR}
```

FreeRDP `/cliprdr` 通道默认支持文件复制粘贴，需确认 `+clipboard` 参数包含文件操作支持。

- [ ] **Step 2: 测试文件拖拽和复制粘贴**

在 RemoteApp 中测试：从 Linux 桌面拖拽文件到 Windows 应用、反向操作、Ctrl+C/V 文件操作。

- [ ] **Step 3: 提交**

```bash
git add workspace-launcher.sh
git commit -m "feat(drive): 增强文件拖拽和复制粘贴传输 (DT-004)"
```

---

## Task 8: 增强 workspace-launcher.sh

**需求覆盖:** HW-001, LC-004, LC-005, MO-001, RD-005(已有)

**Files:**
- Modify: `workspace-launcher.sh`

- [ ] **Step 1: 集成共享库**

在 `workspace-launcher.sh` 头部增加库加载：
```bash
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "${SCRIPT_DIR}/lib/hardware.sh"
source "${SCRIPT_DIR}/lib/license.sh"
source "${SCRIPT_DIR}/lib/logger.sh"
```

- [ ] **Step 2: 增加硬件检测（HW-001）**

在 main 逻辑入口（`loadConfig` 之后）增加 CPU 检测并记录到日志：
```bash
detect_hygon_cpu
log_info "hardware" "CPU: $HW_CPU_MODEL, 核心: $HW_CPU_CORES, 代次: $HW_CPU_GEN"
```

- [ ] **Step 3: 增加 License 校验（LC-004 三层校验）**

在 `checkVMRunning()` 和 `runCommand()` 入口增加：
```bash
license_check
if [ $? -ne 0 ]; then
    silentThrowExit $EC_LICENSE_INVALID
fi
```

- [ ] **Step 4: 增加增强日志**

将现有 `dprint()` 调用替换为 `lib/logger.sh` 的分级日志函数。关键操作点增加日志：
- VM 启动/停止
- 应用启动
- License 校验结果
- 错误信息

- [ ] **Step 5: 提交**

```bash
git add workspace-launcher.sh
git commit -m "feat(launcher): 集成硬件检测、License 校验、增强日志"
```

---

## Task 9: 增强 workspace-app.sh（快捷方式管理）

**需求覆盖:** SC-001~005

**Files:**
- Modify: `workspace-app.sh`

- [ ] **Step 1: 增加 License 校验绑定（SC-003）**

在 `create_desktop_shortcut()` 和 `create_menu_entry()` 中，.desktop 文件的 Exec 字段改为调用 launcher 时增加 License 校验。同时在应用启动时检查授权：
```bash
# .desktop 文件 Exec 行增加校验:
Exec=/opt/workspace/workspace-launcher --license-check && /opt/workspace/workspace-launcher <appname>
```

- [ ] **Step 2: 增加批量快捷方式生成（SC-002）**

新增 `batch_create_shortcuts()` 函数：
```bash
batch_create_shortcuts() {
    # 交互式列表展示所有 apps/*/info
    # 使用 zenity --list --checklist 勾选
    # 批量调用 create_desktop_shortcut + create_menu_entry
}
```

- [ ] **Step 3: 增加自定义配置（SC-004）**

增强 `add_app()` 交互流程：
- 支持自定义应用名称（默认从 exe 路径提取）
- 支持指定自定义图标（默认使用提取的 exe 图标或内嵌 SVG）
- 支持分组管理（在 .desktop 文件中设置 Categories 字段）

- [ ] **Step 4: 增加任务栏常驻（SC-005）**

在 .desktop 文件生成后，对于支持的桌面环境（UKUI/DDE），创建任务栏固定配置：
```bash
# UKUI (openEuler 默认): 复制 .desktop 到 ~/.config/ukui/panel/
# DDE: 使用 dbus 接口 dock --add
pin_to_taskbar() {
    local desktop_file="$1"
    # 检测桌面环境
    local de=$(echo "$XDG_CURRENT_DESKTOP" | tr '[:upper:]' '[:lower:]')
    case "$de" in
        *ukui*) cp "$desktop_file" "$HOME/.config/ukui/panel/" ;;
    esac
}
```

- [ ] **Step 5: 增加 Windows 应用自动扫描增强（SC-001）**

增强 `list_apps()` 显示更多信息（图标预览、路径、分组），支持 zenity 图形化列表。

- [ ] **Step 6: 提交**

```bash
git add workspace-app.sh
git commit -m "feat(app): 增强快捷方式管理 (SC-001~005)"
```

---

## Task 10: 增强 workspace-config.py

**需求覆盖:** VM-002, VM-003, VM-005

**Files:**
- Modify: `workspace-config.py`

- [ ] **Step 1: 增加智能参数推荐（VM-002）**

在 `VMConfigWindow` 中增加「推荐配置」按钮：
```python
def recommend_config(self):
    """根据海光硬件推荐最优配置"""
    import subprocess
    # 读取 CPU 核心数
    cores = int(subprocess.check_output(['nproc']).decode().strip())
    # 读取内存总量(MB)
    mem_kb = int(subprocess.check_output(['free', '-k']).decode().split()[7])
    mem_mb = mem_kb // 1024

    # 推荐规则:
    # vCPU: 物理核心数 * 0.75（向下取整），最少 2，最多 16
    rec_vcpu = max(2, min(16, int(cores * 0.75)))
    # 内存: 系统总内存的 60%，最少 2048MB
    rec_mem = max(2048, int(mem_mb * 0.6))
    # 磁盘: 推荐 virtio 总线

    self.vcpu_spin.setValue(rec_vcpu)
    self.memory_spin.setValue(rec_mem)
    # 设置磁盘总线为 virtio
```

- [ ] **Step 2: 增加 Virtio 预装选项（VM-003）**

在磁盘配置区域增加「使用海光优化 Virtio 驱动」复选框（默认勾选），勾选时磁盘总线自动设为 `virtio`，并在 VM XML 中注入 virtio 驱动配置。

- [ ] **Step 3: 增加网络自动配置（VM-005）**

新增网络配置标签页：
- 网络模式选择（NAT/桥接）
- 「自动配置」按钮，调用 `lib/network.sh`
- 端口 3389 自动放行

- [ ] **Step 4: 增加权限检查**

启动时调用 `lib/permission.sh` 的 `perm_require_admin`，非管理员只读模式。

- [ ] **Step 5: 提交**

```bash
git add workspace-config.py
git commit -m "feat(config): 增加智能推荐、Virtio 预装、网络配置 (VM-002~005)"
```

---

## Task 11: 安装部署增强

**需求覆盖:** DP-001~004, HW-002

**Files:**
- Create: `workspace-installer.sh`
- Modify: `workspace-tools.spec`
- Modify: `package-rpm.sh`
- Modify: `compile.sh`

- [ ] **Step 1: 创建安装向导 `workspace-installer.sh`**

图形化安装向导（zenity），流程：
1. 显示商用协议 → 用户同意
2. 硬件兼容性检测（调用 `lib/hardware.sh`）
3. 虚拟化检测（未开启提示引导）
4. 一键安装全部依赖
5. License 初始化（创建管理员账户）
6. 网络自动配置
7. 生成控制台快捷方式

```bash
#!/bin/bash
# workspace-installer.sh - 图形化安装向导

INSTALL_DIR="/opt/workspace"

step_welcome()           { zenity --info --title="海光 Workspace Tools" --text="欢迎使用..." ; }
step_license_agreement() { zenity --text-info --title="商用协议" ... ; }
step_hw_check()          { source lib/hardware.sh; check_hardware_compatibility; ... ; }
step_install_deps()      { dnf install -y qemu-kvm libvirt virt-install ... ; }
step_license_init()      { source lib/permission.sh; perm_create_admin ... ; }
step_network()           { source lib/network.sh; net_auto_configure; ... ; }
step_finish()            { zenity --info --text="安装完成" ; }
```

- [ ] **Step 2: 增强 `workspace-tools.spec`**

```spec
# 增加:
Requires: qemu-kvm, libvirt, virt-install, dmidecode, freeipa-client
Requires(post): systemd
BuildRequires: systemd

%post
systemctl enable workspace-license.service
systemctl start workspace-license.service
# 调用安装向导
/opt/workspace/workspace-installer.sh

%preun
systemctl stop workspace-license.service
systemctl disable workspace-license.service
```

- [ ] **Step 3: 更新 `compile.sh` 编译新文件**

增加 `lib/*.sh`、`workspace-license.sh`、`workspace-installer.sh`、`etc/` 目录到编译和打包流程。

- [ ] **Step 4: 更新 `package-rpm.sh`**

增加 systemd unit 文件、配置模板、安装向导到 RPM 打包流程。

- [ ] **Step 5: 测试完整安装流程**

在测试虚拟机上：编译 → 打包 RPM → 安装 → 验证所有服务启动。

- [ ] **Step 6: 提交**

```bash
git add workspace-installer.sh workspace-tools.spec compile.sh package-rpm.sh
git commit -m "feat(deploy): 图形化安装向导和 RPM 增强打包 (DP-001~004)"
```

---

## Task 12: 管理控制台 (`workspace-console.py`)

**需求覆盖:** 整合所有模块的统一管理入口

**Files:**
- Create: `workspace-console.py`

- [ ] **Step 1: 创建控制台主窗口**

PyQt5 主窗口，选项卡式布局：
- **概览** - 系统状态、License 状态、VM 状态
- **虚拟机** - 调用 workspace-config.py 的核心功能
- **应用管理** - 调用 workspace-app.sh 功能
- **License** - 激活状态、导出指纹、导入授权
- **日志** - 日志查看和导出
- **系统** - 硬件信息、网络配置、权限管理

- [ ] **Step 2: 实现各选项卡功能**

每个选项卡调用对应的 `lib/*.sh` 函数或现有脚本，通过 `subprocess` 交互。

- [ ] **Step 3: 创建桌面快捷方式**

安装时自动生成控制台 .desktop 文件。

- [ ] **Step 4: 提交**

```bash
git add workspace-console.py
git commit -m "feat(console): 添加统一管理控制台 GUI"
```

---

## Task 13: 集成测试与验收

**需求覆盖:** 第 7 节验收标准

**Files:**
- Create: `test/test-integration.sh`

- [ ] **Step 1: 编写集成测试脚本**

验证：
- 硬件检测 → 正确识别海光 CPU
- License 离线激活 → 指纹导出/导入/校验完整流程
- 快捷方式生成 → .desktop 文件正确、License 绑定生效
- 远程桌面连接 → RemoteApp 投射、剪贴板、音频
- 日志记录和导出 → 全场景日志写入、打包导出
- 权限管理 → 普通用户操作被拒绝

- [ ] **Step 2: 性能验收测试**

- 应用投射延迟测试（ping RDP 端口 + FreeRDP 连接计时）
- Virtio 驱动性能基准（fio 测试）

- [ ] **Step 3: 修复集成问题并提交**

---

## 执行顺序总结

| 任务 | 优先级 | 预估工时 | 依赖 |
|------|--------|----------|------|
| Task 1: 硬件检测库 | P0 | 2h | 无 |
| Task 2: 日志框架 | P0 | 1h | 无 |
| Task 3: 网络配置库 | P0 | 1h | 无 |
| Task 4: License 系统 | P0 | 4h | Task 1 |
| Task 5: 权限管理库 | P1 | 1h | 无 |
| Task 6: RDP 增强 | P1 | 2h | 无 |
| Task 7: 数据互通 | P0 | 1h | 无 |
| Task 8: Launcher 集成 | P0 | 2h | Task 1,2,4 |
| Task 9: App 管理 | P0 | 2h | Task 4 |
| Task 10: Config 增强 | P1 | 2h | Task 3,5 |
| Task 11: 安装部署 | P0 | 3h | Task 1~5 |
| Task 12: 管理控制台 | P1 | 4h | Task 1~5 |
| Task 13: 集成测试 | P0 | 2h | Task 8~12 |
