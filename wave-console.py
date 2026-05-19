#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
海光 Wave 管理控制台
Unified Management Console GUI

统一管理虚拟机、应用、授权、日志和系统配置
"""

import sys
import os
import subprocess
import glob
import re
import shutil
from datetime import datetime
from xml.etree import ElementTree as ET

# 修复 QStandardPaths 警告：在导入 PyQt5 之前设置 XDG_RUNTIME_DIR
if os.geteuid() == 0:
    os.environ['XDG_RUNTIME_DIR'] = '/run/user/0'

try:
    from PyQt5.QtWidgets import (
        QApplication, QMainWindow, QWidget, QVBoxLayout, QHBoxLayout,
        QLabel, QPushButton, QTabWidget, QGroupBox, QFormLayout,
        QTextEdit, QComboBox, QListWidget, QListWidgetItem,
        QFileDialog, QMessageBox, QStatusBar, QSplitter,
        QLineEdit, QDialog, QDialogButtonBox, QHeaderView,
        QTableWidget, QTableWidgetItem, QAbstractItemView,
        QProgressBar, QFrame, QSpinBox, QCheckBox, QScrollArea
    )
    from PyQt5.QtCore import Qt, QTimer, QThread, pyqtSignal, QDir
    from PyQt5.QtGui import QFont, QColor, QIcon, QPalette, QPixmap
except ImportError:
    print("错误: PyQt5 未安装")
    print("请安装: sudo apt-get install python3-pyqt5")
    sys.exit(1)

# ============================================================================
# 常量
# ============================================================================

WAVE_DIR = os.environ.get("WAVE_DIR", "/opt/wave")
LIB_DIR = os.path.join(WAVE_DIR, "lib")
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
LOCAL_LIB_DIR = os.path.join(SCRIPT_DIR, "lib")
LOG_DIR = os.path.join(WAVE_DIR, "logs")
LOG_FILE = os.path.join(LOG_DIR, "wave-console.log")
LOG_CATEGORIES = ["全部", "INFO", "WARN", "ERROR"]
APPS_DIR = os.path.join(WAVE_DIR, "apps")
LICENSE_DIR = os.path.join(WAVE_DIR, ".license")
USERS_CONF = os.path.join(WAVE_DIR, "etc", "users.conf")

# 使用本地 lib 目录优先，回退到安装路径
ACTIVE_LIB_DIR = LOCAL_LIB_DIR if os.path.isdir(LOCAL_LIB_DIR) else LIB_DIR

# 产品版本
PRODUCT_VERSION = "2.0.0"

# VM 配置常量
LIBVIRT_DIR = "/etc/libvirt/qemu"
LIBVIRT_NS = {"libvirt": "http://libvirt.org/schemas/domain/1.0"}
DEFAULT_CPUS = 2
DEFAULT_MEMORY = 4096
DEFAULT_DISK_PATH = os.path.join(WAVE_DIR, "wave-vm.qcow2")

# 颜色常量

# 样式
STYLE_SHEET = """
QMainWindow {
    background-color: #F5F5F5;
}
QTabWidget::pane {
    border: 1px solid #CCC;
    border-radius: 4px;
    background-color: #FFFFFF;
}
QTabBar::tab {
    padding: 8px 20px;
    font-size: 13px;
    border: 1px solid #CCC;
    border-bottom: none;
    border-top-left-radius: 4px;
    border-top-right-radius: 4px;
    margin-right: 2px;
    background-color: #E0E0E0;
}
QTabBar::tab:selected {
    background-color: #FFFFFF;
    border-bottom: 2px solid #FFFFFF;
    font-weight: bold;
    color: #1565C0;
}
QTabBar::tab:hover {
    background-color: #E3F2FD;
}
QGroupBox {
    font-weight: bold;
    font-size: 13px;
    border: 1px solid #BDBDBD;
    border-radius: 6px;
    margin-top: 10px;
    padding-top: 14px;
}
QGroupBox::title {
    subcontrol-origin: margin;
    left: 12px;
    padding: 0 6px;
    color: #1565C0;
}
QPushButton {
    padding: 6px 16px;
    border-radius: 4px;
    font-size: 13px;
    min-height: 28px;
}
QPushButton:disabled {
    background-color: #BDBDBD;
    color: #757575;
}
QTextEdit {
    border: 1px solid #BDBDBD;
    border-radius: 4px;
    font-family: "Monospace", "Courier New";
    font-size: 12px;
    padding: 4px;
    background-color: #FAFAFA;
}
QListWidget {
    border: 1px solid #BDBDBD;
    border-radius: 4px;
    font-size: 12px;
    padding: 2px;
}
QComboBox {
    padding: 4px 8px;
    border: 1px solid #BDBDBD;
    border-radius: 4px;
    min-height: 24px;
}
QLabel {
    font-size: 13px;
}
QTableWidget {
    border: 1px solid #BDBDBD;
    border-radius: 4px;
    gridline-color: #E0E0E0;
    font-size: 12px;
}
QTableWidget::item {
    padding: 4px;
}
QHeaderView::section {
    background-color: #E3F2FD;
    padding: 6px;
    border: 1px solid #BDBDBD;
    font-weight: bold;
    font-size: 12px;
}
"""

# 按钮颜色方案
BTN_PRIMARY = "background-color: #1565C0; color: white;"
BTN_SUCCESS = "background-color: #4CAF50; color: white;"
BTN_DANGER = "background-color: #F44336; color: white;"
BTN_WARNING = "background-color: #FF9800; color: white;"
BTN_INFO = "background-color: #2196F3; color: white;"
BTN_DEFAULT = "background-color: #EEEEEE; color: #333333;"

# 状态颜色
COLOR_ACTIVE = "#2E7D32"
COLOR_INACTIVE = "#C62828"
COLOR_WARNING = "#E65100"
COLOR_INFO = "#1565C0"
COLOR_MUTED = "#757575"


# ============================================================================
# 日志记录
# ============================================================================

def _fix_log_permissions():
    """确保日志目录和文件对实际用户可读写"""
    try:
        import pwd
        for p in pwd.getpwall():
            if p.pw_uid >= 1000 and p.pw_name != "nobody":
                uid, gid = p.pw_uid, p.pw_gid
                if os.geteuid() == 0:
                    if os.path.isdir(LOG_DIR):
                        os.chown(LOG_DIR, uid, gid)
                    if os.path.isfile(LOG_FILE):
                        os.chown(LOG_FILE, uid, gid)
                break
    except Exception:
        pass


def _log(level, module, message):
    """写入日志到统一日志文件"""
    try:
        first_create = not os.path.isdir(LOG_DIR)
        os.makedirs(LOG_DIR, exist_ok=True)
        ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        entry = f"[{ts}] [{level}] [{module}] {message}\n"
        with open(LOG_FILE, "a", encoding="utf-8") as f:
            f.write(entry)
        if first_create:
            _fix_log_permissions()
    except Exception:
        pass

def log_info(module, message):
    _log("INFO", module, message)

def log_warn(module, message):
    _log("WARN", module, message)

def log_error(module, message):
    _log("ERROR", module, message)


# ============================================================================
# 辅助函数
# ============================================================================

def _source_libs_cmd():
    """构建 source 所有库的 bash 命令前缀（支持 .enc 混淆文件）"""
    libs = ["logger.sh", "hardware.sh", "license.sh", "permission.sh", "network.sh"]
    parts = []
    lib_dirs = [ACTIVE_LIB_DIR, LIB_DIR, "/opt/wave/lib"]
    for lib in libs:
        for lib_dir in lib_dirs:
            enc = os.path.join(lib_dir, lib + ".enc")
            plain = os.path.join(lib_dir, lib)
            if os.path.isfile(enc):
                parts.append(f"eval \"$(base64 -d '{enc}')\" 2>/dev/null")
                break
            elif os.path.isfile(plain):
                parts.append(f"source '{plain}' 2>/dev/null")
                break
    return "; ".join(parts) if parts else "true"


def run_bash(cmd, timeout=15):
    """执行 bash 命令，加载所有库，返回 (stdout, stderr, returncode)"""
    full_cmd = f'{_source_libs_cmd()}; {cmd}'
    try:
        result = subprocess.run(
            ['bash', '-c', full_cmd],
            capture_output=True, text=True, timeout=timeout
        )
        return result.stdout.strip(), result.stderr.strip(), result.returncode
    except subprocess.TimeoutExpired:
        return "", "命令执行超时", -1
    except Exception as e:
        return "", str(e), -1


def run_bash_simple(cmd, timeout=15):
    """执行 bash 命令（不加载库），返回 stdout"""
    try:
        result = subprocess.run(
            ['bash', '-c', cmd],
            capture_output=True, text=True, timeout=timeout
        )
        return result.stdout.strip(), result.stderr.strip(), result.returncode
    except Exception as e:
        return "", str(e), -1


# VIRSH 默认连接（非 root 用户 virsh 默认连接 session，VM 注册在 system 级别）
VIRSH_CMD = "virsh -c qemu:///system"


def _get_vm_name():
    """从配置文件读取 VM 名称；如果配置的名称不存在则自动检测 libvirt 中的 VM"""
    config_name = None
    for conf_path in [
        os.path.join(SCRIPT_DIR, "wave.conf"),
        "/opt/wave/wave.conf",
    ]:
        if os.path.isfile(conf_path):
            try:
                with open(conf_path, 'r') as f:
                    for line in f:
                        if line.strip().startswith("VM_NAME="):
                            name = line.split("=", 1)[1].strip().strip('"\'')
                            if name:
                                config_name = name
                                break
            except Exception:
                pass
        if config_name:
            break

    # 验证配置的 VM 名称是否存在于 libvirt
    if config_name:
        stdout, _, rc = run_bash_simple(
            f'{VIRSH_CMD} dominfo {config_name} 2>/dev/null'
        )
        if rc == 0:
            return config_name

    # 自动检测：取 libvirt 中第一个 VM
    stdout, _, _ = run_bash_simple(
        f'{VIRSH_CMD} list --all --name 2>/dev/null'
    )
    for line in stdout.split('\n'):
        name = line.strip()
        if name:
            return name

    return config_name or "WaveVM"


def create_status_indicator(active=True, text=""):
    """创建带颜色圆点的状态标签"""
    color = COLOR_ACTIVE if active else COLOR_INACTIVE
    label = QLabel(text)
    label.setStyleSheet(f"color: {color}; font-weight: bold; font-size: 14px;")
    return label


# ============================================================================
# 主窗口
# ============================================================================

class WaveConsole(QMainWindow):
    """海光 Wave 统一管理控制台"""

    def __init__(self):
        super().__init__()
        self.setWindowTitle("海光 Wave 管理控制台")
        self.setMinimumSize(900, 680)
        self.resize(1000, 720)
        log_info("console", "管理控制台启动")

        # 以 root 权限采集硬件指纹并缓存，供 wave-launcher.sh 普通用户读取
        self._cache_fingerprint()

        # VM 配置状态
        self.vm_root_element = None
        self.vm_config = {}
        self.vm_disks = []
        self.vm_devices = []
        self.vm_disk_widgets = []

        self._init_ui()

    def _cache_fingerprint(self):
        """采集硬件指纹并缓存到文件，供 wave-launcher.sh 普通用户读取"""
        try:
            stdout, _, rc = run_bash_simple("bash -c 'source /opt/wave/lib/hardware.sh 2>/dev/null || source /home/sclead/wave/wave/lib/hardware.sh 2>/dev/null; hw_collect_fingerprint 2>/dev/null; echo $HW_FINGERPRINT'")
            fp = stdout.strip()
            if rc == 0 and fp and len(fp) == 64:
                # 写入多个位置确保 launcher 能找到
                for cache_dir in [LICENSE_DIR, os.path.join(SCRIPT_DIR, ".license")]:
                    cache_file = os.path.join(cache_dir, ".fingerprint_cache")
                    try:
                        os.makedirs(cache_dir, exist_ok=True)
                        with open(cache_file, 'w') as f:
                            f.write(fp)
                        os.chmod(cache_file, 0o644)
                        self._chown_to_user(cache_file)
                    except Exception:
                        pass
                log_info("console", f"硬件指纹已缓存: {fp[:16]}...")
            else:
                log_warn("console", f"硬件指纹采集失败: rc={rc}, output={stdout.strip()[:50]}")
        except Exception as e:
            log_warn("console", f"硬件指纹缓存失败: {e}")

    def _init_ui(self):
        """初始化界面"""
        # 选项卡
        self.tabs = QTabWidget()
        self.tabs.addTab(self._create_overview_tab(), "概览")
        self.tabs.addTab(self._create_vm_tab(), "虚拟机")
        self.tabs.addTab(self._create_app_tab(), "应用管理")
        self.tabs.addTab(self._create_license_tab(), "授权管理")
        self.tabs.addTab(self._create_log_tab(), "日志")

        # 中央布局
        central = QWidget()
        layout = QVBoxLayout()
        layout.setContentsMargins(8, 4, 8, 4)
        layout.addWidget(self.tabs, 1)

        central.setLayout(layout)
        self.setCentralWidget(central)

        self.status_bar = type('StatusBar', (), {'showMessage': lambda self, *a: None})()

    def _create_header(self):
        """创建顶部标题栏"""
        header = QFrame()
        header.setStyleSheet(
            "background-color: #1565C0; border-radius: 6px; padding: 8px;"
        )
        layout = QHBoxLayout()
        layout.setContentsMargins(12, 6, 12, 6)

        title = QLabel("海光 Wave 管理控制台")
        title.setStyleSheet("color: white; font-size: 18px; font-weight: bold;")
        layout.addWidget(title)

        layout.addStretch()

        version_label = QLabel(f"v{PRODUCT_VERSION}")
        version_label.setStyleSheet("color: #BBDEFB; font-size: 12px;")
        layout.addWidget(version_label)

        header.setLayout(layout)
        return header

    # ========================================================================
    # Tab 1: 概览
    # ========================================================================

    def _create_overview_tab(self):
        """创建概览选项卡"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(10)

        # 系统状态
        sys_group = QGroupBox("系统状态")
        sys_form = QFormLayout()
        sys_form.setSpacing(6)

        self.lbl_hostname = QLabel("--")
        self.lbl_os_version = QLabel("--")
        self.lbl_uptime = QLabel("--")

        sys_form.addRow("主机名:", self.lbl_hostname)
        sys_form.addRow("操作系统:", self.lbl_os_version)
        sys_form.addRow("运行时间:", self.lbl_uptime)
        sys_group.setLayout(sys_form)
        layout.addWidget(sys_group)

        # 硬件信息
        hw_group = QGroupBox("硬件信息")
        hw_form = QFormLayout()
        hw_form.setSpacing(5)

        self.lbl_cpu_model = QLabel("--")
        self.lbl_cpu_sockets = QLabel("--")
        self.lbl_cpu_cores = QLabel("--")
        self.lbl_hyperthread = QLabel("--")
        self.lbl_cpu_freq = QLabel("--")
        self.lbl_cpu_cache = QLabel("--")
        self.lbl_cpu_cache.setWordWrap(True)
        self.lbl_total_mem = QLabel("--")

        hw_form.addRow("CPU 型号:", self.lbl_cpu_model)
        hw_form.addRow("CPU 插槽:", self.lbl_cpu_sockets)
        hw_form.addRow("核心/线程:", self.lbl_cpu_cores)
        hw_form.addRow("超线程:", self.lbl_hyperthread)
        hw_form.addRow("CPU 频率:", self.lbl_cpu_freq)
        hw_form.addRow("CPU 缓存:", self.lbl_cpu_cache)
        hw_form.addRow("CPU 内存:", self.lbl_total_mem)
        hw_group.setLayout(hw_form)
        layout.addWidget(hw_group)

        # License 状态
        lic_group = QGroupBox("授权状态")
        lic_form = QFormLayout()
        lic_form.setSpacing(6)

        self.lbl_lic_version = QLabel("--")
        self.lbl_lic_expiry = QLabel("--")
        self.lbl_lic_status = QLabel("--")

        lic_form.addRow("授权版本:", self.lbl_lic_version)
        lic_form.addRow("到期日期:", self.lbl_lic_expiry)
        lic_form.addRow("授权状态:", self.lbl_lic_status)
        lic_group.setLayout(lic_form)
        layout.addWidget(lic_group)

        # VM 状态
        vm_group = QGroupBox("虚拟机状态")
        vm_form = QFormLayout()
        vm_form.setSpacing(6)

        self.lbl_vm_status = QLabel("--")
        vm_form.addRow("虚拟机:", self.lbl_vm_status)
        vm_group.setLayout(vm_form)
        layout.addWidget(vm_group)

        layout.addStretch()
        page.setLayout(layout)

        # 首次加载 + 每 30 秒自动刷新
        QTimer.singleShot(100, self._refresh_overview)
        self._overview_timer = QTimer()
        self._overview_timer.timeout.connect(self._refresh_overview)
        self._overview_timer.start(5000)
        return page

    def _refresh_overview(self):
        """刷新概览信息"""

        # 系统信息
        stdout, _, _ = run_bash_simple('hostname')
        self.lbl_hostname.setText(stdout if stdout else "未知")

        stdout, _, _ = run_bash_simple(
            "grep '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '\"'"
        )
        if stdout and stdout.startswith("open"):
            stdout = "O" + stdout[1:]
        self.lbl_os_version.setText(stdout if stdout else "未知")

        stdout, _, _ = run_bash_simple(
            'uptime -p 2>/dev/null | sed "s/^up //" || uptime -p 2>/dev/null'
        )
        self.lbl_uptime.setText(stdout if stdout else "未知")

        # 硬件信息
        stdout, _, _ = run_bash('hw_detect_cpu && echo "$HW_CPU_MODEL"')
        self.lbl_cpu_model.setText(stdout if stdout else "检测失败")

        stdout, _, _ = run_bash('hw_detect_cpu 2>/dev/null; echo "${HW_SOCKETS:-未知}"')
        self.lbl_cpu_sockets.setText(f"{stdout} 路" if stdout and stdout != "未知" else "未知")

        stdout, _, _ = run_bash(
            'hw_detect_cpu 2>/dev/null; '
            'echo "${HW_CPU_CORES:-?}/${HW_CPU_THREADS:-?} (${HW_THREADS_PER_CORE:-?} 线程/核)"'
        )
        if stdout and "?" not in stdout:
            self.lbl_cpu_cores.setText(stdout)
        else:
            self.lbl_cpu_cores.setText("未知")

        stdout, _, _ = run_bash('hw_detect_cpu 2>/dev/null; echo "${HW_THREADS_PER_CORE:-未知}"')
        if stdout and stdout == "2":
            self.lbl_hyperthread.setText("已启用")
            self.lbl_hyperthread.setStyleSheet(f"color: {COLOR_ACTIVE}; font-weight: bold;")
        elif stdout and stdout != "未知":
            self.lbl_hyperthread.setText(f"未启用")
            self.lbl_hyperthread.setStyleSheet(f"color: {COLOR_MUTED};")
        else:
            self.lbl_hyperthread.setText("未知")

        stdout, _, _ = run_bash('hw_detect_cpu 2>/dev/null; printf "%.0f MHz" "${HW_CPU_FREQ:-0}"')
        self.lbl_cpu_freq.setText(stdout if stdout and not stdout.startswith("0 ") else "未知")

        stdout, _, _ = run_bash(
            'hw_detect_cpu 2>/dev/null; '
            'echo "L1D: ${HW_L1D_CACHE:-?}  L1I: ${HW_L1I_CACHE:-?}  L2: ${HW_L2_CACHE:-?}  L3: ${HW_L3_CACHE:-?}"'
            ' | sed "s/ ([0-9]* instances)//g; s/[Kk]iB/KB/g; s/MiB/MB/g"'
        )
        self.lbl_cpu_cache.setText(stdout if stdout and "?" not in stdout else "未知")

        stdout, _, _ = run_bash('hw_detect_cpu 2>/dev/null; echo "${HW_TOTAL_MEM_GB:-未知}"')
        self.lbl_total_mem.setText(f"{stdout} GB" if stdout and stdout != "未知" else "未知")

        # License 状态
        stdout, _, _ = run_bash('license_get_version')
        if stdout:
            info = {}
            for line in stdout.split('\n'):
                if '=' in line:
                    k, v = line.split('=', 1)
                    info[k.strip()] = v.strip()

            version_map = {
                "trial": "试用版",
                "standard": "标准版",
                "enterprise": "企业版",
                "batch": "批量版",
                "none": "未激活",
            }
            ver = info.get("VERSION", "none")
            self.lbl_lic_version.setText(version_map.get(ver, ver))

            expiry = info.get("EXPIRY", "N/A")
            if expiry == "lifetime":
                self.lbl_lic_expiry.setText("终身授权")
            else:
                self.lbl_lic_expiry.setText(expiry)

            status = info.get("STATUS", "unactivated")
            if status == "valid":
                self.lbl_lic_status.setText("有效")
                self.lbl_lic_status.setStyleSheet(f"color: {COLOR_ACTIVE}; font-weight: bold;")
            elif status == "expired":
                self.lbl_lic_status.setText("已过期")
                self.lbl_lic_status.setStyleSheet(f"color: {COLOR_INACTIVE}; font-weight: bold;")
            else:
                self.lbl_lic_status.setText("未激活")
                self.lbl_lic_status.setStyleSheet(f"color: {COLOR_WARNING}; font-weight: bold;")
        else:
            self.lbl_lic_version.setText("未激活")
            self.lbl_lic_expiry.setText("N/A")
            self.lbl_lic_status.setText("未激活")
            self.lbl_lic_status.setStyleSheet(f"color: {COLOR_WARNING}; font-weight: bold;")

        # VM 状态
        vm_name = _get_vm_name()
        stdout, _, rc = run_bash_simple(
            f'LANG=C {VIRSH_CMD} domstate {vm_name} 2>/dev/null || echo "NOT_FOUND"'
        )
        if "running" in stdout.lower():
            self.lbl_vm_status.setText("运行中")
            self.lbl_vm_status.setStyleSheet(f"color: {COLOR_ACTIVE}; font-weight: bold;")
        elif "shut off" in stdout.lower():
            self.lbl_vm_status.setText("已关闭")
            self.lbl_vm_status.setStyleSheet(f"color: {COLOR_INACTIVE}; font-weight: bold;")
        else:
            self.lbl_vm_status.setText("未创建或未找到")
            self.lbl_vm_status.setStyleSheet(f"color: {COLOR_MUTED};")

        self.status_bar.showMessage("概览已刷新")

    # ========================================================================
    # Tab 2: 虚拟机（子选项卡：状态控制 + 硬件配置）
    # ========================================================================

    def _create_vm_tab(self):
        """创建虚拟机选项卡（含子选项卡）"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(6)

        sub_tabs = QTabWidget()
        sub_tabs.setMinimumWidth(400)
        sub_tabs.setStyleSheet("QTabBar::tab { min-width: 80px; }")
        sub_tabs.addTab(self._create_vm_status_subtab(), "状态控制")
        sub_tabs.addTab(self._create_vm_config_subtab(), "硬件配置")

        layout.addWidget(sub_tabs)
        page.setLayout(layout)

        QTimer.singleShot(200, self._refresh_vm_tab)
        QTimer.singleShot(250, self._load_vm_config)

        self._vm_tab_timer = QTimer()
        self._vm_tab_timer.timeout.connect(self._refresh_vm_tab)
        self._vm_tab_timer.start(5000)
        return page

    # --- 子页1: 状态控制 ---

    def _create_vm_status_subtab(self):
        """创建状态与控制子页"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(8)

        # VM 配置信息
        config_group = QGroupBox("虚拟机配置")
        config_form = QFormLayout()
        config_form.setSpacing(5)

        self.lbl_vm_cpu = QLabel("--")
        self.lbl_vm_memory = QLabel("--")
        self.lbl_vm_name = QLabel("--")

        self.vm_status_disk_list = QListWidget()
        self.vm_status_disk_list.setMaximumHeight(80)
        self.vm_status_dev_list = QListWidget()
        self.vm_status_dev_list.setMaximumHeight(80)

        config_form.addRow("名称:", self.lbl_vm_name)
        config_form.addRow("CPU:", self.lbl_vm_cpu)
        config_form.addRow("内存:", self.lbl_vm_memory)
        config_form.addRow("磁盘:", self.vm_status_disk_list)
        config_form.addRow("设备:", self.vm_status_dev_list)
        config_group.setLayout(config_form)
        layout.addWidget(config_group)

        # VM 状态
        status_group = QGroupBox("虚拟机状态")
        status_layout = QVBoxLayout()

        self.lbl_vm_state = QLabel("检测中...")
        self.lbl_vm_state.setStyleSheet(f"color: {COLOR_MUTED}; font-size: 14px;")
        status_layout.addWidget(self.lbl_vm_state)

        status_group.setLayout(status_layout)
        layout.addWidget(status_group)

        # 虚拟机控制
        ctrl_group = QGroupBox("虚拟机控制")
        ctrl_layout = QHBoxLayout()
        start_btn = QPushButton("启动虚拟机")
        start_btn.setStyleSheet(BTN_SUCCESS)
        start_btn.clicked.connect(self._vm_start)
        stop_btn = QPushButton("关闭虚拟机")
        stop_btn.setStyleSheet(BTN_DANGER)
        stop_btn.clicked.connect(self._vm_stop)
        connect_btn = QPushButton("连接虚拟机")
        connect_btn.setStyleSheet(BTN_INFO)
        connect_btn.clicked.connect(self._vm_connect)
        ctrl_layout.addWidget(start_btn)
        ctrl_layout.addWidget(stop_btn)
        ctrl_layout.addWidget(connect_btn)
        ctrl_layout.addStretch()
        ctrl_group.setLayout(ctrl_layout)
        layout.addWidget(ctrl_group)

        layout.addStretch()
        page.setLayout(layout)
        return page

    # --- 子页2: 硬件配置 ---

    def _create_vm_config_subtab(self):
        """创建硬件配置子页"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(4)
        layout.setContentsMargins(6, 6, 6, 6)

        # CPU/内存配置
        res_group = QGroupBox("CPU / 内存")
        res_layout = QFormLayout()
        res_layout.setSpacing(4)
        self.vm_cpus_spin = QSpinBox()
        self.vm_cpus_spin.setMinimum(1)
        self.vm_cpus_spin.setMaximum(16)
        res_layout.addRow("核心数:", self.vm_cpus_spin)
        self.vm_memory_spin = QSpinBox()
        self.vm_memory_spin.setMinimum(512)
        self.vm_memory_spin.setMaximum(32768)
        self.vm_memory_spin.setSingleStep(512)
        res_layout.addRow("内存 (MB):", self.vm_memory_spin)
        res_group.setLayout(res_layout)
        layout.addWidget(res_group)

        # 磁盘配置
        disk_group = QGroupBox("磁盘配置")
        disk_layout = QVBoxLayout()
        disk_layout.setSpacing(2)

        self.vm_disk_count_label = QLabel("磁盘数量: 0")
        disk_layout.addWidget(self.vm_disk_count_label)

        self.vm_disk_config_widget = QWidget()
        self.vm_disk_config_layout = QVBoxLayout()
        self.vm_disk_config_layout.setSpacing(2)
        self.vm_disk_config_widget.setLayout(self.vm_disk_config_layout)
        disk_layout.addWidget(self.vm_disk_config_widget)

        disk_btn_layout = QHBoxLayout()
        add_disk_btn = QPushButton("添加磁盘")
        add_disk_btn.setStyleSheet(BTN_INFO)
        add_disk_btn.setMaximumWidth(120)
        add_disk_btn.clicked.connect(self._add_disk)
        remove_disk_btn = QPushButton("删除磁盘")
        remove_disk_btn.setStyleSheet(BTN_DANGER)
        remove_disk_btn.setMaximumWidth(120)
        remove_disk_btn.clicked.connect(self._remove_disk)
        disk_btn_layout.addWidget(add_disk_btn)
        disk_btn_layout.addWidget(remove_disk_btn)
        disk_btn_layout.addStretch()
        disk_layout.addLayout(disk_btn_layout)

        disk_group.setLayout(disk_layout)
        layout.addWidget(disk_group)

        # 设备透传
        dev_group = QGroupBox("设备透传")
        dev_layout = QVBoxLayout()
        dev_layout.setSpacing(2)

        self.vm_device_list = QListWidget()
        self.vm_device_list.setMaximumHeight(80)
        dev_layout.addWidget(self.vm_device_list)

        dev_btn_layout = QHBoxLayout()
        usb_btn = QPushButton("添加 USB 设备")
        usb_btn.setStyleSheet(BTN_INFO)
        usb_btn.setMinimumWidth(120)
        usb_btn.clicked.connect(self._scan_usb_devices)
        pci_btn = QPushButton("添加 PCI 设备")
        pci_btn.setStyleSheet(BTN_INFO)
        pci_btn.setMinimumWidth(120)
        pci_btn.clicked.connect(self._scan_pci_devices)
        rm_dev_btn = QPushButton("删除设备")
        rm_dev_btn.setStyleSheet(BTN_DANGER)
        rm_dev_btn.setMinimumWidth(120)
        rm_dev_btn.clicked.connect(self._remove_device)
        dev_btn_layout.addWidget(usb_btn)
        dev_btn_layout.addWidget(pci_btn)
        dev_btn_layout.addWidget(rm_dev_btn)
        dev_btn_layout.addStretch()
        dev_layout.addLayout(dev_btn_layout)

        dev_group.setLayout(dev_layout)
        layout.addWidget(dev_group)

        # 操作按钮
        action_layout = QHBoxLayout()
        apply_btn = QPushButton("应用配置")
        apply_btn.setStyleSheet(BTN_SUCCESS)
        apply_btn.setMinimumWidth(120)
        apply_btn.clicked.connect(self._apply_vm_config)
        action_layout.addWidget(apply_btn)
        action_layout.addStretch()
        layout.addLayout(action_layout)

        layout.addStretch()
        page.setLayout(layout)
        return page

    # --- VM 状态刷新（状态与控制子页）---

    def _refresh_vm_tab(self):
        """刷新虚拟机状态信息"""
        self.status_bar.showMessage("正在刷新虚拟机信息...")

        vm_name = _get_vm_name()
        self.lbl_vm_name.setText(vm_name)

        awk_p2 = "{print $2}"
        awk_mem = "{print int($1/1024)}"

        # CPU
        stdout, _, _ = run_bash_simple(
            f'LANG=C {VIRSH_CMD} dominfo {vm_name} 2>/dev/null | grep "CPU(s)" | awk \'{awk_p2}\''
        )
        if stdout:
            self.lbl_vm_cpu.setText(f"{stdout} 核")
        else:
            stdout, _, _ = run_bash_simple(
                f'xmllint --xpath "string(//vcpu)" /etc/libvirt/qemu/{vm_name}.xml 2>/dev/null'
            )
            self.lbl_vm_cpu.setText(f"{stdout} 核" if stdout else "未知")

        # 内存
        stdout, _, _ = run_bash_simple(
            f'{VIRSH_CMD} dominfo {vm_name} 2>/dev/null | grep "内存使用" | awk \'{{print $3}}\''
        )
        if stdout:
            self.lbl_vm_memory.setText(stdout)
        else:
            stdout, _, _ = run_bash_simple(
                f'xmllint --xpath "string(//memory)" /etc/libvirt/qemu/{vm_name}.xml 2>/dev/null'
                f' | awk \'{awk_mem}\''
            )
            self.lbl_vm_memory.setText(f"{stdout} MB" if stdout else "未知")

        # 磁盘信息（通过 virsh domblklist + domblkinfo 获取大小）
        disk_info = []
        stdout, _, _ = run_bash_simple(
            f'LANG=C {VIRSH_CMD} domblklist {vm_name} 2>/dev/null | tail -n +3'
        )
        if stdout:
            for line in stdout.strip().split('\n'):
                parts = line.strip().split()
                if len(parts) >= 2:
                    target, source = parts[0], parts[1]
                    if source.endswith('.qcow2'):
                        # 获取磁盘容量
                        cap_stdout, _, cap_rc = run_bash_simple(
                            f'LANG=C {VIRSH_CMD} domblkinfo {vm_name} {target} 2>/dev/null | grep "^Capacity" | awk \'{{print $2}}\''
                        )
                        if cap_rc == 0 and cap_stdout:
                            gb = int(cap_stdout) / 1024 / 1024 / 1024
                            disk_info.append(f"{source} ({gb:.0f}GB)")
                        else:
                            disk_info.append(source)
        if not disk_info:
            for d in self.vm_disks:
                disk_info.append(d.get('path', ''))
        self.vm_status_disk_list.clear()
        if disk_info:
            for d in disk_info:
                self.vm_status_disk_list.addItem(d)
        else:
            self.vm_status_disk_list.addItem("未知")

        # 设备信息
        self.vm_status_dev_list.clear()
        dev_info = []
        for dev in self.vm_devices:
            if isinstance(dev, dict):
                if dev["type"] == "usb":
                    label = dev.get("info") or f"USB [{dev['vid']}:{dev['pid']}]"
                else:
                    label = dev.get("info") or f"PCI [{dev['bdf']}]"
                dev_info.append(label)
            else:
                dev_info.append(str(dev))
        if dev_info:
            for d in dev_info:
                self.vm_status_dev_list.addItem(d)
        else:
            self.vm_status_dev_list.addItem("无")

        # VM 状态
        stdout, _, _ = run_bash_simple(
            f'LANG=C {VIRSH_CMD} domstate {vm_name} 2>/dev/null || echo "NOT_FOUND"'
        )
        if "running" in stdout.lower():
            self.lbl_vm_state.setText("运行中")
            self.lbl_vm_state.setStyleSheet(f"color: {COLOR_ACTIVE}; font-weight: bold; font-size: 14px;")
        elif "shut off" in stdout.lower():
            self.lbl_vm_state.setText("已关闭")
            self.lbl_vm_state.setStyleSheet(f"color: {COLOR_INACTIVE}; font-weight: bold; font-size: 14px;")
        else:
            self.lbl_vm_state.setText("未创建或未找到")
            self.lbl_vm_state.setStyleSheet(f"color: {COLOR_MUTED}; font-size: 14px;")

        self.status_bar.showMessage("虚拟机信息已刷新")

    def _vm_start(self):
        """启动虚拟机"""
        vm_name = _get_vm_name()
        log_info("vm", f"启动虚拟机: {vm_name}")
        stdout, _, rc = run_bash_simple(f'LANG=C {VIRSH_CMD} domstate {vm_name} 2>&1')
        state = stdout.strip().lower() if rc == 0 else ""
        log_info("vm", f"虚拟机当前状态: {state or '未知'}")
        if state == "running":
            self.status_bar.showMessage("虚拟机已在运行中")
            log_info("vm", "虚拟机已在运行中，跳过启动")
            return
        if state in ("shut off", "saved", "paused", ""):
            stdout, stderr, rc = run_bash_simple(f'{VIRSH_CMD} start {vm_name} 2>&1')
            if rc == 0:
                log_info("vm", f"虚拟机启动成功: {vm_name}")
                self.status_bar.showMessage("虚拟机已启动")
            else:
                log_error("vm", f"虚拟机启动失败: {stderr or stdout}")
                QMessageBox.warning(self, "启动失败", f"虚拟机启动失败:\n{stderr or stdout}")
        self._refresh_vm_tab()

    def _vm_stop(self):
        """关闭虚拟机"""
        vm_name = _get_vm_name()
        log_info("vm", f"关闭虚拟机: {vm_name}")
        reply = QMessageBox.question(
            self, "确认关闭", "确定要关闭虚拟机吗？\n未保存的工作可能会丢失。",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No
        )
        if reply != QMessageBox.Yes:
            return
        log_info("vm", f"确认关闭虚拟机: {vm_name}")

        # 先尝试优雅关机
        stdout, stderr, rc = run_bash_simple(f'{VIRSH_CMD} shutdown {vm_name} 2>&1')
        log_info("vm", f"virsh shutdown 返回: rc={rc}, stdout={stdout}, stderr={stderr}")

        # 等待 5 秒检查是否关机成功
        from PyQt5.QtCore import QElapsedTimer
        timer = QElapsedTimer()
        timer.start()
        while timer.elapsed() < 5000:
            QApplication.processEvents()
            import time
            time.sleep(0.5)

        stdout2, _, rc2 = run_bash_simple(f'LANG=C {VIRSH_CMD} domstate {vm_name} 2>&1')
        state = stdout2.strip().lower() if rc2 == 0 else ""
        log_info("vm", f"关机后状态: {state}")

        if state == "running":
            log_warn("vm", "优雅关机未生效，使用 destroy 强制关机")
            stdout3, stderr3, rc3 = run_bash_simple(f'{VIRSH_CMD} destroy {vm_name} 2>&1')
            log_info("vm", f"virsh destroy 返回: rc={rc3}, stdout={stdout3}, stderr={stderr3}")

        self._refresh_vm_tab()

    def _vm_connect(self):
        """连接虚拟机远程桌面"""
        vm_name = _get_vm_name()
        log_info("vm", f"=== 开始连接虚拟机远程桌面 ===")
        log_info("vm", f"VM名称: {vm_name}")
        log_info("vm", f"SCRIPT_DIR: {SCRIPT_DIR}")
        log_info("vm", f"WAVE_DIR: {WAVE_DIR}")

        # 检查虚拟机是否在运行
        check_cmd = f'LANG=C {VIRSH_CMD} domstate {vm_name} 2>&1'
        log_info("vm", f"执行命令: {check_cmd}")
        stdout, stderr, rc = run_bash_simple(check_cmd)
        state = stdout.strip().lower() if rc == 0 else ""
        log_info("vm", f"虚拟机状态: state={state}, rc={rc}, stdout={stdout.strip()}, stderr={stderr.strip()}")
        if state != "running":
            QMessageBox.warning(self, "提示", f"虚拟机未运行 (state={state})，请先启动虚拟机")
            log_warn("vm", f"虚拟机未运行，无法连接: state={state}")
            return

        # 读取连接配置
        host, username, password = "", "", ""
        for conf_path in [
            os.path.join(SCRIPT_DIR, "wave.conf"),
            os.path.join(WAVE_DIR, "wave.conf"),
        ]:
            log_info("vm", f"检查配置文件: {conf_path}, 存在={os.path.isfile(conf_path)}")
            if os.path.isfile(conf_path):
                try:
                    with open(conf_path, 'r') as f:
                        for line in f:
                            if line.strip().startswith("#") or "=" not in line:
                                continue
                            k, v = line.split("=", 1)
                            k = k.strip().upper()
                            v = v.strip().strip('"\'')
                            if k in ("WAVE_IP", "RDP_IP", "HOST"):
                                host = v
                            elif k in ("WAVE_USER", "RDP_USER", "USERNAME"):
                                username = v
                            elif k in ("WAVE_PASS", "RDP_PASS", "PASSWORD"):
                                password = v
                    log_info("vm", f"从 {conf_path} 读取配置: host={host}, user={username}")
                except Exception as e:
                    log_warn("vm", f"读取配置文件失败: {conf_path}, 错误: {e}")
            if host:
                break

        # 如果配置中没有 IP，尝试从 libvirt 获取
        if not host:
            ip_cmd = f'LANG=C {VIRSH_CMD} domifaddr {vm_name} 2>/dev/null'
            log_info("vm", f"配置中无IP，尝试从libvirt获取: {ip_cmd}")
            ip_stdout, ip_stderr, ip_rc = run_bash_simple(ip_cmd)
            log_info("vm", f"domifaddr结果: rc={ip_rc}, stdout={ip_stdout.strip()}")
            # 提取 IP
            import re
            ip_match = re.search(r'([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)', ip_stdout)
            if ip_match:
                host = ip_match.group(1)
                log_info("vm", f"从libvirt获取到IP: {host}")

        if not host:
            log_warn("vm", "无法获取虚拟机 IP 地址")
            QMessageBox.warning(self, "提示", "无法获取虚拟机 IP 地址，请检查网络配置")
            return

        if not username:
            username = "Administrator"

        log_info("vm", f"连接参数: host={host}, user={username}, password={'***' if password else '(空)'}")

        # 查找 RDP 客户端
        rdp_client = None
        for client in ["/opt/wave/bin/wave-rdp", "/usr/bin/wave-rdp",
                        "/usr/bin/xfreerdp3", "/usr/bin/xfreerdp"]:
            exists = os.path.isfile(client)
            executable = os.access(client, os.X_OK) if exists else False
            log_info("vm", f"检查RDP客户端: {client}, 存在={exists}, 可执行={executable}")
            if exists and executable:
                rdp_client = client
                break

        if not rdp_client:
            # 尝试 which 查找
            for name in ["wave-rdp", "xfreerdp3", "xfreerdp"]:
                r = subprocess.run(["which", name], capture_output=True, text=True)
                if r.returncode == 0:
                    rdp_client = r.stdout.strip()
                    log_info("vm", f"通过which找到RDP客户端: {rdp_client}")
                    break

        if not rdp_client:
            log_error("vm", "未找到 RDP 客户端")
            QMessageBox.warning(self, "错误", "未找到 RDP 客户端\n请安装 xfreerdp3 或 wave-rdp")
            return

        # 构建连接命令
        cmd_base = f'"{rdp_client}" /v:{host}:3389 /u:{username}'
        if password:
            cmd_base += f' /p:{password}'
        cmd_base += ' +clipboard /scale:100 /title:Wave'

        log_info("vm", f"RDP客户端: {rdp_client}")
        log_info("vm", f"完整启动参数（可手动执行）:\n{cmd_base}")

        cmd = cmd_base + ' &'

        proc = subprocess.Popen(cmd, shell=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        log_info("vm", f"RDP进程已启动, PID={proc.pid}")
        self.status_bar.showMessage(f"正在连接 {host}...")

    # --- VM 硬件配置（硬件配置子页）---

    def _get_vm_xml_path(self):
        """获取 VM XML 配置文件路径（先 libvirt 目录，回退到本地）"""
        vm_name = _get_vm_name()
        # 优先 libvirt 系统目录
        system_path = os.path.join(LIBVIRT_DIR, f"{vm_name}.xml")
        if os.path.exists(system_path):
            return system_path
        # 回退: 源码目录中的 WaveVM.xml
        local_path = os.path.join(SCRIPT_DIR, "WaveVM.xml")
        if os.path.exists(local_path):
            return local_path
        # 再尝试原始名称
        local_path2 = os.path.join(SCRIPT_DIR, f"{vm_name}.xml")
        if os.path.exists(local_path2):
            return local_path2
        return system_path

    def _load_vm_config(self):
        """加载 VM 配置到硬件配置子页"""
        log_info("vm", "加载虚拟机配置")
        self.vm_config = {"vm_name": _get_vm_name(), "cpus": DEFAULT_CPUS, "memory": DEFAULT_MEMORY}
        self.vm_disks = []
        self.vm_devices = []
        self.vm_root_element = None

        vm_name = _get_vm_name()
        xml_path = os.path.join(LIBVIRT_DIR, f"{vm_name}.xml")
        xml_loaded = False

        # 优先从文件读取
        if os.path.exists(xml_path) and os.access(xml_path, os.R_OK):
            try:
                tree = ET.parse(xml_path)
                root = tree.getroot()
                self.vm_root_element = root
                xml_loaded = True
            except Exception:
                pass

        # 回退：从 virsh dumpxml 获取
        if not xml_loaded:
            stdout, _, rc = run_bash_simple(f'LANG=C {VIRSH_CMD} dumpxml --inactive {vm_name} 2>/dev/null')
            if rc == 0 and stdout.strip():
                try:
                    root = ET.fromstring(stdout.strip())
                    self.vm_root_element = root
                    xml_loaded = True
                except Exception:
                    pass

        if xml_loaded:
            root = self.vm_root_element

            name_elem = root.find("name")
            if name_elem is not None:
                self.vm_config["vm_name"] = name_elem.text

            vcpu_elem = root.find("vcpu")
            if vcpu_elem is not None:
                self.vm_config["cpus"] = int(vcpu_elem.text)

            mem_elem = root.find("memory")
            if mem_elem is not None:
                self.vm_config["memory"] = int(mem_elem.text) // 1024

            devices_elem = root.find("devices")
            if devices_elem is not None:
                for disk_elem in devices_elem.findall("disk", LIBVIRT_NS):
                    if disk_elem.get("type") == "file":
                        src = disk_elem.find("source")
                        tgt = disk_elem.find("target")
                        if src is not None:
                            self.vm_disks.append({
                                "path": src.get("file", ""),
                                "device": disk_elem.get("device", "disk"),
                                "bus": tgt.get("bus", "sata") if tgt is not None else "sata"
                            })

                for hostdev in devices_elem.findall("hostdev", LIBVIRT_NS):
                    dtype = hostdev.get("type")
                    if dtype == "usb":
                        v = hostdev.find("source/vendor")
                        p = hostdev.find("source/product")
                        if v is not None and p is not None:
                            vid, pid = v.get("id"), p.get("id")
                            self.vm_devices.append({"type": "usb", "vid": vid, "pid": pid, "info": ""})
                    elif dtype == "pci":
                        addr = hostdev.find("source/address")
                        if addr is not None:
                            d = addr.get("domain", "0x0000").lstrip("0x") or "0000"
                            d = d.zfill(4)
                            b = (addr.get("bus", "0x00") or "0").lstrip("0x") or "00"
                            b = b.zfill(2)
                            s = (addr.get("slot", "0x00") or "0").lstrip("0x") or "00"
                            s = s.zfill(2)
                            f = (addr.get("function", "0") or "0").lstrip("0x") or "0"
                            bdf = f"{d}:{b}:{s}.{f}"
                            self.vm_devices.append({"type": "pci", "bdf": bdf, "info": ""})

        # 更新 UI
        self.vm_cpus_spin.setValue(self.vm_config["cpus"])
        self.vm_memory_spin.setValue(self.vm_config["memory"])
        self._update_disk_widgets()
        self.vm_device_list.clear()
        for dev in self.vm_devices:
            if isinstance(dev, dict):
                if dev["type"] == "usb":
                    label = dev.get("info") or f"USB [{dev['vid']}:{dev['pid']}]"
                else:
                    label = dev.get("info") or f"PCI [{dev['bdf']}]"
                self.vm_device_list.addItem(label)
            else:
                self.vm_device_list.addItem(str(dev))

        # 后台解析设备名称
        self._resolve_device_names()

    def _resolve_device_names(self):
        """后台解析 USB/PCI 设备名称，完成后更新 UI"""
        devices = list(self.vm_devices)

        def resolve():
            for dev in devices:
                if not isinstance(dev, dict):
                    continue
                try:
                    if dev["type"] == "usb" and not dev.get("info"):
                        info = self._get_usb_info(dev["vid"], dev["pid"])
                        dev["info"] = f"USB: {info} [{dev['vid']}:{dev['pid']}]" if info else f"USB: [{dev['vid']}:{dev['pid']}]"
                    elif dev["type"] == "pci" and not dev.get("info"):
                        info = self._get_pci_info(dev["bdf"])
                        dev["info"] = f"PCI: {info}" if info else f"PCI: [{dev['bdf']}]"
                except Exception:
                    pass
            # 回到主线程更新 UI
            QTimer.singleShot(0, self._update_device_display)

        import threading
        t = threading.Thread(target=resolve, daemon=True)
        t.start()

    def _update_device_display(self):
        """设备名称解析完成后更新显示"""
        self.vm_device_list.clear()
        self.vm_status_dev_list.clear()
        for dev in self.vm_devices:
            if isinstance(dev, dict):
                label = dev.get("info") or (f"USB [{dev['vid']}:{dev['pid']}]" if dev["type"] == "usb" else f"PCI [{dev['bdf']}]")
            else:
                label = str(dev)
            self.vm_device_list.addItem(label)
            self.vm_status_dev_list.addItem(label)

    def _get_usb_info(self, vendor_id, product_id):
        """获取 USB 设备名称"""
        try:
            vid = vendor_id.lstrip("0x")
            pid = product_id.lstrip("0x")
            r = subprocess.run(['lsusb', '-d', f'{vid}:{pid}'], capture_output=True, text=True)
            if r.stdout:
                text = r.stdout.strip()
                if 'ID ' in text:
                    id_part = text.split('ID ')[1]
                    parts = id_part.split(' ', 2)
                    if len(parts) > 2:
                        return parts[2].strip()
                    elif len(parts) > 1:
                        return parts[1].strip()
        except Exception:
            pass
        return None

    def _get_pci_info(self, bdf):
        """获取 PCI 设备名称"""
        try:
            # bdf 格式 "0000:02:00.0"，lspci 用 "02:00.0" 格式
            short_bdf = bdf
            if ':' in bdf:
                parts = bdf.split(':')
                if len(parts) == 3:
                    short_bdf = f"{parts[1]}:{parts[2]}"
            r = subprocess.run(['lspci', '-s', short_bdf], capture_output=True, text=True)
            if r.stdout:
                return r.stdout.strip()
        except Exception:
            pass
        return None

    def _update_disk_widgets(self):
        """重建磁盘配置 UI"""
        for w in self.vm_disk_widgets:
            w['frame'].setParent(None)
            w['frame'].deleteLater()
        self.vm_disk_widgets.clear()

        while self.vm_disk_config_layout.count():
            item = self.vm_disk_config_layout.takeAt(0)
            if item.widget():
                item.widget().deleteLater()

        self.vm_disk_count_label.setText(f"磁盘数量: {len(self.vm_disks)}")

        for i, disk in enumerate(self.vm_disks):
            frame = QGroupBox(f"磁盘 {i + 1}")
            fl = QHBoxLayout()
            fl.addWidget(QLabel("路径:"))
            path_edit = QLineEdit(disk['path'])
            path_edit.setPlaceholderText("/path/to/disk.qcow2")
            fl.addWidget(path_edit)

            browse_btn = QPushButton("浏览")
            browse_btn.setStyleSheet(
                "QPushButton { background-color: #EEEEEE; border: 1px solid #BDBDBD; "
                "border-radius: 3px; padding: 2px 6px; min-height: 22px; font-size: 12px; }"
                "QPushButton:hover { background-color: #E0E0E0; }"
                "QPushButton:pressed { background-color: #BDBDBD; }"
            )

            def _browse_for_disk(checked=False, edit=path_edit):
                dlg = QFileDialog(self, "选择磁盘镜像", edit.text() or "/var/lib/libvirt/images",
                                  "QCOW2 磁盘镜像 (*.qcow2);;所有文件 (*.*)")
                dlg.setFileMode(QFileDialog.ExistingFile)
                dlg.setOption(QFileDialog.DontUseNativeDialog, True)
                dlg.setFilter(dlg.filter() | QDir.Hidden)
                if dlg.exec_() == QDialog.Accepted:
                    files = dlg.selectedFiles()
                    if files:
                        edit.setText(files[0])

            browse_btn.clicked.connect(_browse_for_disk)
            fl.addWidget(browse_btn)

            fl.addWidget(QLabel("总线:"))
            bus_combo = QComboBox()
            bus_combo.addItems(["virtio", "sata", "ide", "scsi", "usb"])
            bus_type = disk.get("bus", "sata")
            idx = bus_combo.findText(bus_type)
            if idx >= 0:
                bus_combo.setCurrentIndex(idx)
            fl.addWidget(bus_combo)

            frame.setLayout(fl)
            self.vm_disk_config_layout.addWidget(frame)
            self.vm_disk_widgets.append({'frame': frame, 'path': path_edit, 'bus': bus_combo, 'index': i})

        self.vm_disk_config_layout.addStretch()

    def _add_disk(self):
        """添加磁盘"""
        log_info("vm", "添加磁盘")
        filename, _ = QFileDialog.getOpenFileName(
            self, "选择磁盘镜像", "/var/lib/libvirt/images",
            "QCOW2 磁盘镜像 (*.qcow2);;所有文件 (*.*)"
        )
        if filename:
            self.vm_disks.append({"path": filename, "device": "disk", "bus": "sata"})
            self._update_disk_widgets()
            self.status_bar.showMessage(f"已添加磁盘: {filename}")

    def _remove_disk(self):
        """删除磁盘"""
        log_info("vm", "删除磁盘")
        if not self.vm_disks:
            QMessageBox.warning(self, "警告", "没有可删除的磁盘")
            return
        if len(self.vm_disks) > 1:
            removed = self.vm_disks.pop()
            self._update_disk_widgets()
            self.status_bar.showMessage(f"已删除磁盘: {removed['path']}")
        else:
            QMessageBox.warning(self, "警告", "至少需要保留一个磁盘")

    def _scan_usb_devices(self):
        """扫描并添加 USB 设备"""
        log_info("device", "扫描 USB 设备")
        try:
            r = subprocess.run(['lsusb'], capture_output=True, text=True)
            devices = r.stdout.strip().split('\n') if r.stdout else []
            if not devices:
                QMessageBox.information(self, "信息", "未找到 USB 设备")
                return
            dialog = USBDeviceDialog(devices, self)
            if dialog.exec_() == QDialog.Accepted:
                for dev in dialog.get_selected_devices():
                    self.vm_devices.append({"type": "usb", "vid": "", "pid": "", "info": f"USB: {dev}"})
                    self.vm_device_list.addItem(f"USB: {dev}")
                    log_info("device", f"添加 USB 设备: {dev}")
                self.status_bar.showMessage(f"已添加 {len(dialog.get_selected_devices())} 个 USB 设备")
        except Exception as e:
            QMessageBox.critical(self, "错误", f"扫描 USB 设备失败: {e}")

    def _scan_pci_devices(self):
        """扫描并添加 PCI 设备"""
        log_info("device", "扫描 PCI 设备")
        try:
            r = subprocess.run(['lspci', '-nn'], capture_output=True, text=True)
            devices = r.stdout.strip().split('\n') if r.stdout else []
            if not devices:
                QMessageBox.information(self, "信息", "未找到 PCI 设备")
                return
            dialog = PCIDeviceDialog(devices, self)
            if dialog.exec_() == QDialog.Accepted:
                for dev in dialog.get_selected_devices():
                    self.vm_devices.append({"type": "pci", "bdf": "", "info": f"PCI: {dev}"})
                    self.vm_device_list.addItem(f"PCI: {dev}")
                    log_info("device", f"添加 PCI 设备: {dev}")
                self.status_bar.showMessage(f"已添加 {len(dialog.get_selected_devices())} 个 PCI 设备")
        except Exception as e:
            QMessageBox.critical(self, "错误", f"扫描 PCI 设备失败: {e}")

    def _remove_device(self):
        """删除选中的直通设备"""
        log_info("device", "删除直通设备")
        item = self.vm_device_list.currentItem()
        if item:
            row = self.vm_device_list.row(item)
            dev = self.vm_devices.pop(row)
            self.vm_device_list.takeItem(row)
            dev_label = dev.get("info", str(dev)) if isinstance(dev, dict) else str(dev)
            self.status_bar.showMessage(f"已删除设备: {dev_label}")
        else:
            QMessageBox.warning(self, "提示", "请选择要删除的设备")

    def _generate_vm_xml(self):
        """从 UI 状态生成 libvirt XML"""
        log_info("vm", "生成 VM XML 配置")
        if self.vm_root_element is not None:
            root = self.vm_root_element

            name_elem = root.find("name")
            if name_elem is not None:
                name_elem.text = _get_vm_name()

            mem_kib = str(self.vm_memory_spin.value() * 1024)
            for tag in ("memory", "currentMemory"):
                elem = root.find(tag)
                if elem is not None:
                    elem.text = mem_kib

            vcpu_elem = root.find("vcpu")
            if vcpu_elem is not None:
                vcpu_elem.text = str(self.vm_cpus_spin.value())

            devices_elem = root.find("devices")
            if devices_elem is not None:
                # 更新磁盘
                for w in self.vm_disk_widgets:
                    idx = w['index']
                    if idx < len(self.vm_disks):
                        self.vm_disks[idx]['path'] = w['path'].text().strip()
                        self.vm_disks[idx]['bus'] = w['bus'].currentText()

                # 移除旧磁盘
                for d in devices_elem.findall("disk", LIBVIRT_NS):
                    devices_elem.remove(d)

                # 添加新磁盘
                for i, disk in enumerate(self.vm_disks):
                    d = ET.SubElement(devices_elem, "disk", type="file", device=disk["device"])
                    ET.SubElement(d, "driver", name="qemu", type="qcow2")
                    ET.SubElement(d, "source", file=disk["path"])
                    dev_name = f"vd{chr(97+i)}" if disk["bus"] == "virtio" else f"sd{chr(97+i)}"
                    ET.SubElement(d, "target", dev=dev_name, bus=disk["bus"])

                # 移除旧 hostdev
                for h in devices_elem.findall("hostdev", LIBVIRT_NS):
                    devices_elem.remove(h)

                # 添加新 hostdev
                for dev in self.vm_devices:
                    if isinstance(dev, dict):
                        if dev["type"] == "usb":
                            vid, pid = dev.get("vid", ""), dev.get("pid", "")
                            if not vid or not pid:
                                info = dev.get("info", "")
                                m = re.search(r'\[([0-9a-fA-F]+):([0-9a-fA-F]+)\]', info)
                                if not m:
                                    m = re.search(r'USB:\s*([0-9a-fA-F]+):([0-9a-fA-F]+)', info)
                                if m:
                                    vid, pid = m.group(1), m.group(2)
                                else:
                                    continue
                            if not vid.startswith("0x"):
                                vid = f"0x{vid}"
                            if not pid.startswith("0x"):
                                pid = f"0x{pid}"
                            h = ET.SubElement(devices_elem, "hostdev", mode="subsystem", type="usb", managed="yes")
                            s = ET.SubElement(h, "source")
                            ET.SubElement(s, "vendor", id=vid)
                            ET.SubElement(s, "product", id=pid)
                        elif dev["type"] == "pci":
                            pci_info = dev.get("bdf", "") or dev.get("info", "")
                            m = re.search(r'([0-9a-fA-F]{4}):([0-9a-fA-F]{2}):([0-9a-fA-F]{2})\.([0-9a-fA-F])', pci_info)
                            if not m:
                                m = re.search(r'([0-9a-fA-F]{2}):([0-9a-fA-F]{2})\.([0-9a-fA-F])', pci_info)
                                if m:
                                    domain, bus, slot, func = "0000", m.group(1), m.group(2), m.group(3)
                            else:
                                domain, bus, slot, func = m.group(1), m.group(2), m.group(3), m.group(4)
                            if m:
                                h = ET.SubElement(devices_elem, "hostdev", mode="subsystem", type="pci", managed="yes")
                                s = ET.SubElement(h, "source")
                                ET.SubElement(s, "address", domain=f"0x{domain}", bus=bus, slot=slot, function=func)

            ET.indent(root, space="  ")
            return '<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(root, encoding="unicode")

        return None

    def _apply_vm_config(self):
        """应用 VM 配置"""
        log_info("vm", f"应用配置: CPU={self.vm_cpus_spin.value()} 核, 内存={self.vm_memory_spin.value()} MB, 磁盘={len(self.vm_disks)}, 设备={len(self.vm_devices)}")
        reply = QMessageBox.question(
            self, "确认", "确定要应用此配置吗？\n配置将保存到虚拟机配置文件。",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No
        )
        if reply != QMessageBox.Yes:
            return

        xml_content = self._generate_vm_xml()
        if not xml_content:
            QMessageBox.warning(self, "警告", "无法生成配置，可能缺少原始配置文件。")
            return

        try:
            vm_name = _get_vm_name()
            xml_path = os.path.join(LIBVIRT_DIR, f"{vm_name}.xml")

            # 备份
            if os.path.exists(xml_path):
                shutil.copy2(xml_path, xml_path + ".backup")

            # 写入文件
            with open(xml_path, 'w', encoding='utf-8') as f:
                f.write(xml_content)

            # 用 virsh define 让 libvirt 重新加载
            run_bash_simple(f'{VIRSH_CMD} define {xml_path} 2>/dev/null')

            log_info("vm", f"配置已保存到 {xml_path}")
            QMessageBox.information(self, "成功", "配置已保存\n\n需要重启虚拟机以使配置生效")
            self._load_vm_config()
            self._refresh_vm_tab()
        except PermissionError:
            log_error("vm", "保存配置失败: 权限不足")
            QMessageBox.critical(self, "错误", "权限不足，请使用 sudo 运行。")
        except Exception as e:
            log_error("vm", f"保存配置失败: {e}")
            QMessageBox.critical(self, "错误", f"保存配置失败: {e}")

    # ========================================================================
    # Tab 3: 应用管理
    # ========================================================================

    def _create_app_tab(self):
        """创建应用管理选项卡"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(10)

        # 已注册应用列表
        list_group = QGroupBox("已注册应用")
        list_layout = QVBoxLayout()

        self.app_table = QTableWidget()
        self.app_table.setColumnCount(6)
        self.app_table.setHorizontalHeaderLabels(["名称", "Windows 路径", "分类", "桌面", "菜单", "任务栏"])
        self.app_table.setSelectionBehavior(QAbstractItemView.SelectRows)
        self.app_table.setSelectionMode(QAbstractItemView.SingleSelection)
        self.app_table.setEditTriggers(QAbstractItemView.NoEditTriggers)
        self.app_table.verticalHeader().setVisible(False)
        self.app_table.setAlternatingRowColors(True)
        header = self.app_table.horizontalHeader()
        header.setSectionResizeMode(0, QHeaderView.ResizeToContents)
        header.setSectionResizeMode(1, QHeaderView.Stretch)
        header.setSectionResizeMode(2, QHeaderView.ResizeToContents)
        header.setSectionResizeMode(3, QHeaderView.ResizeToContents)
        header.setSectionResizeMode(4, QHeaderView.ResizeToContents)
        header.setSectionResizeMode(5, QHeaderView.ResizeToContents)
        list_layout.addWidget(self.app_table)
        self.app_table.cellDoubleClicked.connect(self._app_edit)

        list_group.setLayout(list_layout)
        layout.addWidget(list_group)

        # 操作按钮
        btn_grid = QHBoxLayout()

        add_btn = QPushButton("添加应用")
        add_btn.setStyleSheet(BTN_SUCCESS)
        add_btn.clicked.connect(self._app_add)

        remove_btn = QPushButton("移除应用")
        remove_btn.setStyleSheet(BTN_DANGER)
        remove_btn.clicked.connect(self._app_remove)

        btn_grid.addWidget(add_btn)
        btn_grid.addWidget(remove_btn)
        btn_grid.addStretch()
        layout.addLayout(btn_grid)

        page.setLayout(layout)

        QTimer.singleShot(300, self._refresh_app_list)
        self._app_refresh_timer = QTimer(self)
        self._app_refresh_timer.timeout.connect(self._refresh_app_list)
        self._app_refresh_timer.start(5000)
        return page

    def _refresh_app_list(self):
        """刷新应用列表"""
        self.app_table.setRowCount(0)
        apps_path = os.path.join(SCRIPT_DIR, "apps")
        if not os.path.isdir(apps_path):
            apps_path = APPS_DIR

        if not os.path.isdir(apps_path):
            self.app_table.setRowCount(1)
            item = QTableWidgetItem("应用目录不存在")
            item.setFlags(item.flags() & ~Qt.ItemIsEnabled)
            self.app_table.setItem(0, 0, item)
            return

        # Detect user home for shortcut checks
        real_home = self._get_real_user_home()
        desktop_dir = os.path.join(real_home, "桌面")
        if not os.path.isdir(desktop_dir):
            desktop_dir = os.path.join(real_home, "Desktop")

        rows = []
        for entry in sorted(os.listdir(apps_path)):
            app_dir = os.path.join(apps_path, entry)
            info_file = os.path.join(app_dir, "info")
            if not os.path.isfile(info_file):
                continue

            exe_path = ""
            category = ""
            try:
                with open(info_file, 'r') as f:
                    for line in f:
                        if line.startswith("WIN_EXECUTABLE="):
                            exe_path = line.split("=", 1)[1].strip().strip('"\'')
                        elif line.startswith("APP_CATEGORY="):
                            category = line.split("=", 1)[1].strip().strip('"\'')
            except Exception:
                pass

            # Check shortcut status
            has_desktop = os.path.isfile(os.path.join(desktop_dir, f"wave-{entry}.desktop"))
            has_menu = os.path.isfile(f"/usr/share/applications/wave-{entry}.desktop")
            has_taskbar = os.path.isfile(os.path.join(real_home, ".config", "ukui", "panel", f"wave-{entry}.desktop"))

            rows.append((entry, exe_path, category, has_desktop, has_menu, has_taskbar))

        self.app_table.setRowCount(len(rows))
        for i, (name, exe, cat, desk, menu, taskbar) in enumerate(rows):
            self.app_table.setItem(i, 0, QTableWidgetItem(name))
            self.app_table.setItem(i, 1, QTableWidgetItem(exe))
            self.app_table.setItem(i, 2, QTableWidgetItem(cat))

            for col, checked in [(3, desk), (4, menu), (5, taskbar)]:
                cb = QCheckBox()
                cb.setChecked(checked)
                cb.setStyleSheet("QCheckBox { margin-left: 50%; margin-right: 50%; }")
                cb.stateChanged.connect(lambda state, r=i, c=col: self._app_toggle_shortcut(r, c, state))
                cell = QWidget()
                cell_layout = QHBoxLayout(cell)
                cell_layout.addWidget(cb)
                cell_layout.setAlignment(Qt.AlignCenter)
                cell_layout.setContentsMargins(0, 0, 0, 0)
                self.app_table.setCellWidget(i, col, cell)

    def _app_toggle_shortcut(self, row, col, state):
        """表格中快捷方式复选框切换"""
        item = self.app_table.item(row, 0)
        if not item:
            return
        app_name = item.text()
        desktop_content = self._build_desktop_file(app_name)
        desktop_dir = self._get_desktop_dir()
        home = self._get_real_user_home()
        checked = state == Qt.Checked

        if col == 3:  # 桌面
            target = os.path.join(desktop_dir, f"wave-{app_name}.desktop")
            if checked:
                try:
                    os.makedirs(desktop_dir, exist_ok=True)
                    with open(target, 'w') as f:
                        f.write(desktop_content)
                    os.chmod(target, 0o755)
                    self._chown_to_user(target)
                    log_info("app", f"桌面快捷方式已创建: {app_name}")
                except Exception as e:
                    log_warn("app", f"桌面快捷方式创建失败: {e}")
            else:
                if os.path.isfile(target):
                    os.remove(target)
                    log_info("app", f"桌面快捷方式已删除: {app_name}")

        elif col == 4:  # 菜单
            target = f"/usr/share/applications/wave-{app_name}.desktop"
            if checked:
                try:
                    with open(target, 'w') as f:
                        f.write(desktop_content)
                    os.chmod(target, 0o644)
                    log_info("app", f"系统菜单入口已创建: {app_name}")
                except Exception as e:
                    log_warn("app", f"系统菜单入口创建失败: {e}")
            else:
                if os.path.isfile(target):
                    os.remove(target)
                    log_info("app", f"系统菜单入口已删除: {app_name}")

        elif col == 5:  # 任务栏
            panel_dir = os.path.join(home, ".config", "ukui", "panel")
            target = os.path.join(panel_dir, f"wave-{app_name}.desktop")
            if checked:
                try:
                    os.makedirs(panel_dir, exist_ok=True)
                    with open(target, 'w') as f:
                        f.write(desktop_content)
                    os.chmod(target, 0o755)
                    self._chown_to_user(target)
                    self._chown_to_user(panel_dir)
                    log_info("app", f"任务栏固定已创建: {app_name}")
                except Exception as e:
                    log_warn("app", f"任务栏固定创建失败: {e}")
            else:
                if os.path.isfile(target):
                    os.remove(target)
                    log_info("app", f"任务栏固定已删除: {app_name}")

    def _app_edit(self, row, col):
        """双击编辑应用"""
        item = self.app_table.item(row, 0)
        if not item:
            return
        old_name = item.text()
        info = self._get_app_info(old_name)
        old_path = info.get("WIN_EXECUTABLE", "")
        old_category = info.get("APP_CATEGORY", "")
        old_drives = info.get("WIN_DRIVES", "")

        # 编辑对话框
        dialog = QDialog(self)
        dialog.setWindowTitle(f"编辑应用 - {old_name}")
        dialog.setMinimumWidth(450)
        dlg_layout = QVBoxLayout(dialog)

        form = QFormLayout()
        path_edit = QLineEdit(old_path)
        path_edit.setPlaceholderText("例如: C:\\Program Files\\App.exe")
        name_edit = QLineEdit(old_name)

        category_combo = QComboBox()
        category_combo.setEditable(True)
        category_combo.addItems(["Application", "Office", "Development", "Graphics", "Network", "Education", "Utility"])
        idx = category_combo.findText(old_category)
        if idx >= 0:
            category_combo.setCurrentIndex(idx)
        else:
            category_combo.setCurrentText(old_category)

        drives_edit = QLineEdit(old_drives)
        drives_edit.setPlaceholderText("可选，格式: ShareName:Path，多个用逗号分隔")
        icon_btn = QPushButton("选择图标文件（可选）")
        icon_path = [""]

        def _pick_icon():
            p, _ = QFileDialog.getOpenFileName(dialog, "选择图标", "", "图标 (*.png *.svg *.ico *.xpm)")
            if p:
                icon_path[0] = p
                icon_btn.setText(p)

        icon_btn.clicked.connect(_pick_icon)

        form.addRow("应用路径 *:", path_edit)
        form.addRow("应用名称 *:", name_edit)
        form.addRow("分类:", category_combo)
        form.addRow("驱动映射:", drives_edit)
        form.addRow("图标:", icon_btn)
        dlg_layout.addLayout(form)

        btn_box = QDialogButtonBox(QDialogButtonBox.Ok | QDialogButtonBox.Cancel)
        btn_box.accepted.connect(dialog.accept)
        btn_box.rejected.connect(dialog.reject)
        dlg_layout.addWidget(btn_box)

        if dialog.exec_() != QDialog.Accepted:
            return

        new_name = name_edit.text().strip()
        new_path = path_edit.text().strip()
        if not new_name or not new_path:
            QMessageBox.warning(self, "提示", "应用名称和应用路径为必填项")
            return

        category = category_combo.currentText().strip()
        drives = drives_edit.text().strip()
        icon = icon_path[0]

        apps_path = self._get_apps_path()

        # 如果改名，需要重命名目录
        if new_name != old_name:
            old_dir = os.path.join(apps_path, old_name)
            new_dir = os.path.join(apps_path, new_name)
            if os.path.isdir(old_dir):
                os.rename(old_dir, new_dir)
            # 重命名快捷方式文件
            home = self._get_real_user_home()
            desktop_dir = self._get_desktop_dir()
            old_files = [
                os.path.join(desktop_dir, f"wave-{old_name}.desktop"),
                f"/usr/share/applications/wave-{old_name}.desktop",
                os.path.join(home, ".config", "ukui", "panel", f"wave-{old_name}.desktop"),
            ]
            for old_file in old_files:
                if os.path.isfile(old_file):
                    new_file = old_file.replace(f"wave-{old_name}", f"wave-{new_name}")
                    os.rename(old_file, new_file)

        app_dir = os.path.join(apps_path, new_name)
        os.makedirs(app_dir, exist_ok=True)

        # 写入 info 文件
        info_lines = [f'WIN_EXECUTABLE="{new_path}"']
        if drives:
            info_lines.append(f'WIN_DRIVES="{drives}"')
        if category:
            info_lines.append(f'APP_CATEGORY="{category}"')
        with open(os.path.join(app_dir, "info"), 'w') as f:
            f.write("\n".join(info_lines) + "\n")

        # 复制新图标
        if icon and os.path.isfile(icon):
            import shutil
            ext = os.path.splitext(icon)[1]
            for old in os.listdir(app_dir):
                if old.startswith("icon.") and os.path.isfile(os.path.join(app_dir, old)):
                    os.remove(os.path.join(app_dir, old))
            shutil.copy2(icon, os.path.join(app_dir, f"icon{ext}"))

        log_info("app", f"应用已编辑: {old_name} -> {new_name}")
        self._refresh_app_list()
        self.status_bar.showMessage("就绪")

    def _app_add(self):
        """添加应用"""
        log_info("app", "添加应用")

        # 添加应用对话框
        dialog = QDialog(self)
        dialog.setWindowTitle("添加应用")
        dialog.setMinimumWidth(450)
        dlg_layout = QVBoxLayout(dialog)

        form = QFormLayout()
        path_edit = QLineEdit()
        path_edit.setPlaceholderText("例如: C:\\Program Files\\App.exe")
        name_edit = QLineEdit()

        def _on_path_changed(text):
            if not name_edit.text().strip():
                p = text.strip().rstrip('\\/')
                if p:
                    # 兼容 Windows 反斜杠路径
                    name = p.replace('\\', '/').split('/')[-1]
                    name = os.path.splitext(name)[0]
                    name_edit.setText(name)

        path_edit.textChanged.connect(_on_path_changed)

        category_combo = QComboBox()
        category_combo.setEditable(True)
        category_combo.addItems(["Application", "Office", "Development", "Graphics", "Network", "Education", "Utility"])
        drives_edit = QLineEdit()
        drives_edit.setPlaceholderText("可选，格式: ShareName:Path，多个用逗号分隔")
        icon_btn = QPushButton("选择图标文件（可选）")
        icon_path = [""]

        def _pick_icon():
            p, _ = QFileDialog.getOpenFileName(dialog, "选择图标", "", "图标 (*.png *.svg *.ico *.xpm)")
            if p:
                icon_path[0] = p
                icon_btn.setText(p)

        icon_btn.clicked.connect(_pick_icon)

        form.addRow("应用路径 *:", path_edit)
        form.addRow("应用名称 *:", name_edit)
        form.addRow("分类:", category_combo)
        form.addRow("驱动映射:", drives_edit)
        form.addRow("图标:", icon_btn)
        dlg_layout.addLayout(form)

        btn_box = QDialogButtonBox(QDialogButtonBox.Ok | QDialogButtonBox.Cancel)
        btn_box.accepted.connect(dialog.accept)
        btn_box.rejected.connect(dialog.reject)
        dlg_layout.addWidget(btn_box)

        if dialog.exec_() != QDialog.Accepted:
            return

        name = name_edit.text().strip()
        win_path = path_edit.text().strip()
        if not name or not win_path:
            QMessageBox.warning(self, "提示", "应用名称和 Windows 路径为必填项")
            return

        category = category_combo.currentText().strip()
        drives = drives_edit.text().strip()
        icon = icon_path[0]

        log_info("app", f"添加应用: {name}, 路径: {win_path}")

        # 创建应用目录和 info 文件
        apps_path = os.path.join(SCRIPT_DIR, "apps")
        if not os.path.isdir(apps_path):
            apps_path = APPS_DIR

        app_dir = os.path.join(apps_path, name)
        os.makedirs(app_dir, exist_ok=True)

        # 写入 info 文件
        info_lines = [
            f'WIN_EXECUTABLE="{win_path}"',
        ]
        if drives:
            info_lines.append(f'WIN_DRIVES="{drives}"')
        if category:
            info_lines.append(f'APP_CATEGORY="{category}"')

        info_path = os.path.join(app_dir, "info")
        with open(info_path, 'w') as f:
            f.write("\n".join(info_lines) + "\n")

        # 复制图标
        if icon and os.path.isfile(icon):
            ext = os.path.splitext(icon)[1]
            import shutil
            shutil.copy2(icon, os.path.join(app_dir, f"icon{ext}"))

        # 自动创建桌面快捷方式、系统菜单入口和任务栏固定
        desktop_content = self._build_desktop_file(name)
        desktop_dir = self._get_desktop_dir()
        home = self._get_real_user_home()
        created = []
        failed = []

        log_info("app", f"开始创建快捷方式: desktop_dir={desktop_dir}, home={home}")

        # 桌面快捷方式
        desktop_file = os.path.join(desktop_dir, f"wave-{name}.desktop")
        try:
            os.makedirs(desktop_dir, exist_ok=True)
            with open(desktop_file, 'w') as f:
                f.write(desktop_content)
            os.chmod(desktop_file, 0o755)
            self._chown_to_user(desktop_file)
            created.append("桌面快捷方式")
            log_info("app", f"桌面快捷方式已创建: {desktop_file}")
        except Exception as e:
            failed.append(f"桌面快捷方式: {e}")
            log_warn("app", f"自动创建桌面快捷方式失败: {e}")

        # 系统菜单入口
        menu_file = f"/usr/share/applications/wave-{name}.desktop"
        try:
            with open(menu_file, 'w') as f:
                f.write(desktop_content)
            os.chmod(menu_file, 0o644)
            created.append("系统菜单入口")
            log_info("app", f"系统菜单入口已创建: {menu_file}")
        except Exception as e:
            failed.append(f"系统菜单入口: {e}")
            log_warn("app", f"自动创建系统菜单入口失败: {e}")

        # 任务栏固定
        panel_dir = os.path.join(home, ".config", "ukui", "panel")
        taskbar_file = os.path.join(panel_dir, f"wave-{name}.desktop")
        try:
            os.makedirs(panel_dir, exist_ok=True)
            with open(taskbar_file, 'w') as f:
                f.write(desktop_content)
            os.chmod(taskbar_file, 0o755)
            self._chown_to_user(taskbar_file)
            self._chown_to_user(panel_dir)
            created.append("任务栏固定")
            log_info("app", f"任务栏固定已创建: {taskbar_file}")
        except Exception as e:
            failed.append(f"任务栏固定: {e}")
            log_warn("app", f"自动固定到任务栏失败: {e}")

        log_info("app", f"应用 '{name}' 添加成功，创建: {', '.join(created)}，失败: {', '.join(failed)}")
        msg = f"应用 '{name}' 添加成功"
        if created:
            msg += f"\n已创建: {', '.join(created)}"
        if failed:
            msg += f"\n失败: {chr(10).join(failed)}"
        QMessageBox.information(self, "成功", msg)
        self._refresh_app_list()
        self.status_bar.showMessage("就绪")

    def _get_apps_path(self):
        """获取应用目录路径"""
        apps_path = os.path.join(SCRIPT_DIR, "apps")
        if not os.path.isdir(apps_path):
            apps_path = APPS_DIR
        return apps_path

    def _get_app_info(self, app_name):
        """读取应用 info 文件，返回字典"""
        apps_path = self._get_apps_path()
        info_file = os.path.join(apps_path, app_name, "info")
        info = {}
        if not os.path.isfile(info_file):
            return info
        try:
            with open(info_file, 'r') as f:
                for line in f:
                    if '=' in line and not line.startswith('#'):
                        k, v = line.split('=', 1)
                        info[k.strip()] = v.strip().strip('"\'')
        except Exception:
            pass
        return info

    def _resolve_icon(self, app_name):
        """获取应用图标路径"""
        apps_path = self._get_apps_path()
        app_dir = os.path.join(apps_path, app_name)
        for ext in ['.svg', '.png', '.ico', '.xpm']:
            p = os.path.join(app_dir, f"icon{ext}")
            if os.path.isfile(p):
                return p
        # 回退到系统默认应用图标
        for fallback in [
            "/usr/share/icons/hicolor/scalable/apps/wave.svg",
            "/usr/share/pixmaps/wave.png",
            "/usr/share/icons/ukui-icon-theme-default/scalable/apps/application-default.svg",
        ]:
            if os.path.isfile(fallback):
                return fallback
        return "applications-other"

    def _get_real_user_home(self):
        """获取实际用户家目录"""
        real_user = self._get_real_user()
        if real_user and real_user != "root":
            return os.path.expanduser(f"~{real_user}")
        # 最后回退：检查常见用户目录
        for d in ["/home/sclead"]:
            if os.path.isdir(d):
                return d
        return os.path.expanduser("~")

    def _get_real_user(self):
        """获取实际用户名"""
        real_user = os.environ.get("SUDO_USER", "")
        if not real_user:
            real_user = os.environ.get("PKEXEC_UID", "")
        if not real_user:
            try:
                import pwd
                for p in pwd.getpwall():
                    if p.pw_uid >= 1000 and p.pw_name != "nobody":
                        real_user = p.pw_name
                        break
            except Exception:
                pass
        return real_user if real_user else "root"

    def _chown_to_user(self, path):
        """将文件属主改为实际用户（以 root 运行时）"""
        real_user = self._get_real_user()
        if real_user and real_user != "root" and os.geteuid() == 0:
            try:
                import pwd
                pw = pwd.getpwnam(real_user)
                os.chown(path, pw.pw_uid, pw.pw_gid)
            except Exception:
                pass

    def _get_desktop_dir(self):
        """获取桌面目录"""
        home = self._get_real_user_home()
        desktop = os.path.join(home, "桌面")
        if os.path.isdir(desktop):
            return desktop
        return os.path.join(home, "Desktop")

    def _build_desktop_file(self, app_name):
        """生成 .desktop 文件内容"""
        info = self._get_app_info(app_name)
        exe_path = info.get("WIN_EXECUTABLE", "")
        desc = info.get("APP_DESCRIPTION", "Wave Application")
        category = info.get("APP_CATEGORY", "Application")
        icon = self._resolve_icon(app_name)
        # 查找 launcher 脚本
        launcher = ""
        for p in [
            os.path.join(WAVE_DIR, "bin", "wave-launcher"),
            os.path.join(WAVE_DIR, "bin", "wave-launcher.sh"),
            os.path.join(SCRIPT_DIR, "wave-launcher.sh"),
        ]:
            if os.path.isfile(p) and os.access(p, os.X_OK):
                launcher = p
                break

        if not launcher:
            log_warn("app", f"未找到 wave-launcher 脚本，应用 '{app_name}' 可能无法启动")
        log_info("app", f"desktop文件: app={app_name}, launcher={launcher}, exec={launcher} {app_name}, icon={icon}")

        console_log = LOG_FILE
        return f"""[Desktop Entry]
Version=1.0
Type=Application
Name={app_name}
Comment={desc}
Exec=bash -c 'echo "[\\$(date \\"+%Y-%m-%d %H:%M:%S\\")] [INFO] [launcher] 启动应用: {app_name}, launcher={launcher}, WAVE_DIR={SCRIPT_DIR}" >>{console_log} 2>&1; WAVE_DIR={SCRIPT_DIR} WAVE_LOG_DIR={LOG_DIR} {launcher} {app_name} >>{console_log} 2>&1'
Icon={icon}
Terminal=false
Path={WAVE_DIR}
Categories={category};
"""

    def _app_remove(self):
        """移除应用"""
        log_info("app", "移除应用")
        row = self.app_table.currentRow()
        if row < 0:
            QMessageBox.warning(self, "提示", "请先选择要移除的应用")
            return

        app_name = self.app_table.item(row, 0).text()
        reply = QMessageBox.question(
            self, "确认移除",
            f"确定要移除应用 '{app_name}' 吗？\n将同时删除快捷方式和任务栏固定。",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No
        )
        if reply != QMessageBox.Yes:
            return

        self.status_bar.showMessage(f"正在移除应用: {app_name}...")
        apps_path = self._get_apps_path()
        app_dir = os.path.join(apps_path, app_name)
        desktop_dir = self._get_desktop_dir()
        home = self._get_real_user_home()

        # 删除应用目录
        if os.path.isdir(app_dir):
            shutil.rmtree(app_dir)

        # 删除桌面快捷方式
        desktop_file = os.path.join(desktop_dir, f"wave-{app_name}.desktop")
        if os.path.isfile(desktop_file):
            os.remove(desktop_file)

        # 删除系统菜单入口
        menu_file = f"/usr/share/applications/wave-{app_name}.desktop"
        if os.path.isfile(menu_file):
            os.remove(menu_file)

        # 删除任务栏固定
        taskbar_file = os.path.join(home, ".config", "ukui", "panel", f"wave-{app_name}.desktop")
        if os.path.isfile(taskbar_file):
            os.remove(taskbar_file)

        log_info("app", f"应用 '{app_name}' 已移除")
        QMessageBox.information(self, "成功", f"应用 '{app_name}' 已移除")
        self._refresh_app_list()
        self.status_bar.showMessage("就绪")

    # ========================================================================
    # Tab 4: 授权管理
    # ========================================================================

    def _create_license_tab(self):
        """创建授权管理选项卡"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(8)

        # 当前授权状态
        status_group = QGroupBox("授权状态")
        status_form = QFormLayout()
        status_form.setSpacing(5)

        self.lbl_lic_ver_detail = QLabel("--")
        self.lbl_lic_expiry_detail = QLabel("--")
        self.lbl_lic_vm_limit = QLabel("--")
        self.lbl_lic_app_limit = QLabel("--")
        self.lbl_lic_status_detail = QLabel("--")

        status_form.addRow("授权版本:", self.lbl_lic_ver_detail)
        status_form.addRow("到期日期:", self.lbl_lic_expiry_detail)
        status_form.addRow("虚拟机限制:", self.lbl_lic_vm_limit)
        status_form.addRow("应用限制:", self.lbl_lic_app_limit)
        status_form.addRow("激活状态:", self.lbl_lic_status_detail)

        status_group.setLayout(status_form)
        layout.addWidget(status_group)

        # 操作按钮
        btn_layout = QHBoxLayout()
        export_btn = QPushButton("导出设备指纹")
        export_btn.setStyleSheet(BTN_INFO)
        export_btn.setMinimumWidth(120)
        export_btn.clicked.connect(self._license_export_fingerprint)

        import_btn = QPushButton("导入授权文件")
        import_btn.setStyleSheet(BTN_SUCCESS)
        import_btn.setMinimumWidth(120)
        import_btn.clicked.connect(self._license_import)

        check_btn = QPushButton("检查授权有效性")
        check_btn.setStyleSheet(BTN_PRIMARY)
        check_btn.setMinimumWidth(140)
        check_btn.clicked.connect(self._license_check)

        btn_layout.addWidget(export_btn)
        btn_layout.addWidget(import_btn)
        btn_layout.addWidget(check_btn)
        btn_layout.addStretch()
        layout.addLayout(btn_layout)

        layout.addStretch()
        page.setLayout(layout)

        QTimer.singleShot(400, self._refresh_license)
        self._lic_timer = QTimer()
        self._lic_timer.timeout.connect(self._refresh_license)
        self._lic_timer.start(30000)
        return page

    def _refresh_license(self):
        """刷新授权信息"""

        stdout, _, _ = run_bash('license_get_version')
        if stdout:
            info = {}
            for line in stdout.split('\n'):
                if '=' in line:
                    k, v = line.split('=', 1)
                    info[k.strip()] = v.strip()

            version_map = {
                "trial": "试用版 (Trial)",
                "standard": "标准版 (Standard)",
                "enterprise": "企业版 (Enterprise)",
                "batch": "批量版 (Batch)",
                "none": "未激活",
            }
            ver = info.get("VERSION", "none")
            self.lbl_lic_ver_detail.setText(version_map.get(ver, ver))

            expiry = info.get("EXPIRY", "N/A")
            if expiry == "lifetime":
                self.lbl_lic_expiry_detail.setText("终身授权")
            else:
                self.lbl_lic_expiry_detail.setText(expiry)
                # 计算剩余天数
                try:
                    exp_date = datetime.strptime(expiry, "%Y-%m-%d")
                    remaining = (exp_date - datetime.now()).days
                    if remaining > 0:
                        self.lbl_lic_expiry_detail.setText(f"{expiry} (剩余 {remaining} 天)")
                    else:
                        self.lbl_lic_expiry_detail.setText(f"{expiry} (已过期 {abs(remaining)} 天)")
                except ValueError:
                    pass

            vm_limit = info.get("VM_LIMIT", "-1")
            if vm_limit in ("-1", "0", ""):
                self.lbl_lic_vm_limit.setText("无限制")
            else:
                self.lbl_lic_vm_limit.setText(vm_limit)

            app_limit = info.get("APP_LIMIT", "0")
            if app_limit in ("unlimited", "-1"):
                self.lbl_lic_app_limit.setText("无限制")
            else:
                self.lbl_lic_app_limit.setText(app_limit)

            status = info.get("STATUS", "unactivated")
            if status == "valid":
                self.lbl_lic_status_detail.setText("有效")
                self.lbl_lic_status_detail.setStyleSheet(
                    f"color: {COLOR_ACTIVE}; font-weight: bold; font-size: 14px;"
                )
            elif status == "expired":
                self.lbl_lic_status_detail.setText("已过期")
                self.lbl_lic_status_detail.setStyleSheet(
                    f"color: {COLOR_INACTIVE}; font-weight: bold; font-size: 14px;"
                )
            else:
                self.lbl_lic_status_detail.setText("未激活")
                self.lbl_lic_status_detail.setStyleSheet(
                    f"color: {COLOR_WARNING}; font-weight: bold; font-size: 14px;"
                )
        else:
            self.lbl_lic_ver_detail.setText("未激活")
            self.lbl_lic_expiry_detail.setText("N/A")
            self.lbl_lic_vm_limit.setText("N/A")
            self.lbl_lic_app_limit.setText("N/A")
            self.lbl_lic_status_detail.setText("未激活")
            self.lbl_lic_status_detail.setStyleSheet(
                f"color: {COLOR_WARNING}; font-weight: bold; font-size: 14px;"
            )

    def _license_export_fingerprint(self):
        """导出设备指纹"""
        log_info("license", "导出设备指纹")
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        default_name = f"wave-fingerprint-{timestamp}.txt"
        desktop = os.path.expanduser("~/桌面")
        if not os.path.isdir(desktop):
            desktop = os.path.expanduser("~/Desktop")
        save_path, _ = QFileDialog.getSaveFileName(
            self, "导出设备指纹",
            os.path.join(desktop, default_name),
            "文本文件 (*.txt);;所有文件 (*.*)"
        )
        if not save_path:
            return

        self.status_bar.showMessage("正在导出设备指纹...")
        stdout, stderr, rc = run_bash(f'license_export_fingerprint "{save_path}"')

        if rc == 0:
            QMessageBox.information(
                self, "导出成功",
                f"设备指纹已导出到:\n{save_path}\n\n请将此文件发送给供应商以获取授权文件。"
            )
        else:
            QMessageBox.warning(
                self, "导出失败",
                f"设备指纹导出失败:\n{stderr[-400:] or stdout[-400:]}"
            )
        self.status_bar.showMessage("就绪")

    def _license_import(self):
        """导入授权文件"""
        log_info("license", "导入授权文件")
        file_path, _ = QFileDialog.getOpenFileName(
            self, "选择授权文件",
            os.path.expanduser("~"),
            "授权文件 (*.key *.lic);;所有文件 (*.*)"
        )
        if not file_path:
            return

        self.status_bar.showMessage("正在导入授权文件...")
        stdout, stderr, rc = run_bash(f'license_import "{file_path}"')

        if rc == 0:
            # 修复 license 目录权限，让普通用户可读
            real_user = self._get_real_user()
            if real_user and real_user != "root":
                run_bash_simple(f'chmod 755 "{LICENSE_DIR}" 2>/dev/null')
                run_bash_simple(f'chmod 644 "{LICENSE_DIR}/license.key" 2>/dev/null')
                run_bash_simple(f'chown {real_user}:{real_user} "{LICENSE_DIR}" "{LICENSE_DIR}/license.key" 2>/dev/null')
            QMessageBox.information(self, "导入成功", f"授权文件导入成功\n\n{stdout[-300:]}")
            self._refresh_license()
        else:
            QMessageBox.warning(
                self, "导入失败",
                f"授权文件导入失败:\n{stderr[-400:] or stdout[-400:]}"
            )
        self.status_bar.showMessage("就绪")

    def _license_check(self):
        """检查授权有效性"""
        log_info("license", "检查授权有效性")
        self.status_bar.showMessage("正在检查授权有效性...")
        stdout, stderr, rc = run_bash('license_check')

        if rc == 0:
            QMessageBox.information(self, "授权有效", "当前授权验证通过，License 有效。")
        else:
            QMessageBox.warning(
                self, "授权无效",
                f"授权验证失败:\n{stdout[-400:] or stderr[-400:]}"
            )
        self.status_bar.showMessage("就绪")

    # ========================================================================
    # Tab 5: 日志
    # ========================================================================

    def _create_log_tab(self):
        """创建日志选项卡"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(8)

        # 工具栏
        toolbar = QHBoxLayout()

        toolbar.addWidget(QLabel("级别:"))
        self.log_category_combo = QComboBox()
        self.log_category_combo.addItems(LOG_CATEGORIES)
        self.log_category_combo.currentTextChanged.connect(self._load_log)
        toolbar.addWidget(self.log_category_combo)

        toolbar.addWidget(QLabel("行数:"))
        self.log_lines_combo = QComboBox()
        self.log_lines_combo.addItems(["50", "100", "200", "500", "1000"])
        self.log_lines_combo.setCurrentIndex(1)
        self.log_lines_combo.currentTextChanged.connect(self._load_log)
        toolbar.addWidget(self.log_lines_combo)

        toolbar.addStretch()

        export_log_btn = QPushButton("导出日志")
        export_log_btn.setStyleSheet(BTN_INFO)
        export_log_btn.setMinimumWidth(100)
        export_log_btn.clicked.connect(self._export_log)
        toolbar.addWidget(export_log_btn)

        layout.addLayout(toolbar)

        # 日志内容
        self.log_text = QTextEdit()
        self.log_text.setReadOnly(True)
        self.log_text.setPlaceholderText("暂无日志")
        self.log_text.setLineWrapMode(QTextEdit.NoWrap)
        layout.addWidget(self.log_text)

        page.setLayout(layout)

        QTimer.singleShot(500, self._load_log)
        self._log_refresh_timer = QTimer(self)
        self._log_refresh_timer.timeout.connect(self._load_log)
        self._log_refresh_timer.start(5000)
        return page

    def _load_log(self):
        """加载日志"""
        category = self.log_category_combo.currentText()
        lines = self.log_lines_combo.currentText()

        # 记录刷新前滚动位置
        sb = self.log_text.verticalScrollBar()
        old_pos = sb.value()
        old_max = sb.maximum()
        was_at_bottom = old_max > 0 and old_pos >= old_max - 5

        if not os.path.isfile(LOG_FILE):
            self.log_text.setText("暂无日志")
            return

        try:
            n = int(lines)
            result = subprocess.run(
                ['tail', '-n', str(n * 2), LOG_FILE],
                capture_output=True, text=True, timeout=10
            )
            content = result.stdout
        except Exception as e:
            self.log_text.setText(f"读取日志失败: {e}")
            return

        if category != "全部":
            filtered = []
            for line in content.split('\n'):
                if f"[{category}]" in line:
                    filtered.append(line)
            content = '\n'.join(filtered[-n:])
        else:
            all_lines = content.split('\n')
            content = '\n'.join(all_lines[-n:])

        self.log_text.setText(content if content.strip() else "暂无匹配日志")

        # 恢复滚动位置
        if was_at_bottom:
            self.log_text.verticalScrollBar().setValue(self.log_text.verticalScrollBar().maximum())
        else:
            self.log_text.verticalScrollBar().setValue(old_pos)

    def _export_log(self):
        """导出日志文件"""
        log_info("log", "导出日志文件")
        if not os.path.isfile(LOG_FILE):
            QMessageBox.information(self, "提示", "暂无日志可导出")
            return

        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        desktop = os.path.expanduser("~/桌面")
        if not os.path.isdir(desktop):
            desktop = os.path.expanduser("~/Desktop")
        default_name = f"wave-console-{timestamp}.log"
        save_path, _ = QFileDialog.getSaveFileName(
            self, "导出日志",
            os.path.join(desktop, default_name),
            "日志文件 (*.log);;所有文件 (*.*)"
        )
        if save_path:
            shutil.copy2(LOG_FILE, save_path)
            log_info("log", f"日志已导出到: {save_path}")
            QMessageBox.information(self, "导出成功", f"日志已导出到:\n{save_path}")



# ============================================================================
# QInputDialog 辅助函数（避免额外导入）
# ============================================================================

def QInputDialog_getText(parent, title, label, echo=True):
    """弹出一个简单的文本输入对话框"""
    dialog = QDialog(parent)
    dialog.setWindowTitle(title)
    dialog.setMinimumWidth(350)
    layout = QVBoxLayout(dialog)

    layout.addWidget(QLabel(label))

    from PyQt5.QtWidgets import QInputDialog as QID
    # 使用 Qt 内置的输入对话框
    result = QID.getText(parent, title, label)
    return result


def QInputDialog_getItem(parent, title, label, items, current, editable):
    """弹出一个下拉选择对话框"""
    from PyQt5.QtWidgets import QInputDialog as QID
    return QID.getItem(parent, title, label, items, current, editable)


# ============================================================================
# 设备选择对话框
# ============================================================================

class USBDeviceDialog(QDialog):
    def __init__(self, usb_devices, parent=None):
        super().__init__(parent)
        self.setWindowTitle("选择 USB 设备")
        self.resize(500, 400)
        self.usb_devices = usb_devices
        self.selected_devices = []

        layout = QVBoxLayout(self)
        self.device_list_widget = QListWidget()
        for i, dev in enumerate(usb_devices, 1):
            self.device_list_widget.addItem(f"{i}. {dev}")
        self.device_list_widget.setSelectionMode(QListWidget.MultiSelection)
        self.device_list_widget.itemSelectionChanged.connect(self._on_changed)
        self.device_list_widget.itemDoubleClicked.connect(self._on_double_clicked)
        layout.addWidget(self.device_list_widget)

        btn_layout = QHBoxLayout()
        ok_btn = QPushButton("确定")
        ok_btn.clicked.connect(self.accept)
        cancel_btn = QPushButton("取消")
        cancel_btn.clicked.connect(self.reject)
        btn_layout.addWidget(ok_btn)
        btn_layout.addWidget(cancel_btn)
        btn_layout.addStretch()
        layout.addLayout(btn_layout)

    def _on_changed(self):
        self.selected_devices = []
        for item in self.device_list_widget.selectedItems():
            text = item.text().split(". ", 1)[1] if ". " in item.text() else item.text()
            if "ID " in text:
                id_part = text.split("ID ")[1].split()[0]
                self.selected_devices.append(id_part)

    def _on_double_clicked(self, item):
        text = item.text().split(". ", 1)[1] if ". " in item.text() else item.text()
        if "ID " in text:
            id_part = text.split("ID ")[1].split()[0]
            self.selected_devices = [id_part]
        self.accept()

    def get_selected_devices(self):
        return self.selected_devices


class PCIDeviceDialog(QDialog):
    def __init__(self, pci_devices, parent=None):
        super().__init__(parent)
        self.setWindowTitle("选择 PCI 设备")
        self.resize(600, 400)
        self.pci_devices = pci_devices
        self.selected_devices = []

        layout = QVBoxLayout(self)
        self.device_list_widget = QListWidget()
        for i, dev in enumerate(pci_devices, 1):
            self.device_list_widget.addItem(f"{i}. {dev}")
        self.device_list_widget.setSelectionMode(QListWidget.MultiSelection)
        self.device_list_widget.itemSelectionChanged.connect(self._on_changed)
        self.device_list_widget.itemDoubleClicked.connect(self._on_double_clicked)
        layout.addWidget(self.device_list_widget)

        btn_layout = QHBoxLayout()
        ok_btn = QPushButton("确定")
        ok_btn.clicked.connect(self.accept)
        cancel_btn = QPushButton("取消")
        cancel_btn.clicked.connect(self.reject)
        btn_layout.addWidget(ok_btn)
        btn_layout.addWidget(cancel_btn)
        btn_layout.addStretch()
        layout.addLayout(btn_layout)

    def _on_changed(self):
        self.selected_devices = []
        for item in self.device_list_widget.selectedItems():
            text = item.text()
            text = text.split(". ", 1)[1] if ". " in text else text
            address = text.strip()
            if ':' in address:
                self.selected_devices.append(address)

    def _on_double_clicked(self, item):
        text = item.text().split(". ", 1)[1] if ". " in item.text() else item.text()
        address = text.strip()
        if ':' in address:
            self.selected_devices = [address]
        self.accept()

    def get_selected_devices(self):
        return self.selected_devices


# ============================================================================
# 主入口
# ============================================================================

def _detect_display():
    """自动检测并设置 DISPLAY 和 XAUTHORITY 环境变量"""
    import glob as _glob

    if os.environ.get('DISPLAY') or os.environ.get('WAYLAND_DISPLAY'):
        return

    # 从 /tmp/.X11-unix/ 检测可用的 X display
    x_sockets = sorted(_glob.glob('/tmp/.X11-unix/X*'))
    if not x_sockets:
        return

    display_num = os.path.basename(x_sockets[0]).lstrip('X')
    display = f':{display_num}'
    os.environ['DISPLAY'] = display

    # 按优先级搜索 XAUTHORITY
    real_user = os.environ.get('SUDO_USER', '')
    real_uid = None
    if real_user:
        try:
            import pwd
            real_uid = pwd.getpwnam(real_user).pw_uid
        except Exception:
            pass

    auth_candidates = [
        f'/run/lightdm/root/{display}',
        f'/run/lightdm/{real_user}/{display}' if real_user else '',
        f'/run/user/{real_uid}/mutter-Xwaylandauth*' if real_uid else '',
        os.path.expanduser(f'~{real_user}/.Xauthority') if real_user else '',
        os.path.expanduser('~/.Xauthority'),
    ]

    for candidate in auth_candidates:
        if not candidate:
            continue
        if '*' in candidate:
            matches = _glob.glob(candidate)
            if matches:
                os.environ['XAUTHORITY'] = matches[0]
                break
        elif os.path.isfile(candidate):
            os.environ['XAUTHORITY'] = candidate
            break


def main():
    # 自动检测图形显示环境
    _detect_display()

    if not os.environ.get('DISPLAY') and not os.environ.get('WAYLAND_DISPLAY'):
        print("错误: 未在图形界面环境中运行")
        print("")
        print("解决方法:")
        print("1. 在本地桌面环境中运行")
        print("2. 使用 SSH X11 转发: ssh -X user@host")
        print("3. 设置 DISPLAY 环境变量: export DISPLAY=:0")
        return

    app = QApplication(sys.argv)
    app.setStyle('Fusion')
    app.setStyleSheet(STYLE_SHEET)

    window = WaveConsole()
    window.show()

    sys.exit(app.exec_())


if __name__ == '__main__':
    main()
