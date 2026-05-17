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
    from PyQt5.QtCore import Qt, QTimer, QThread, pyqtSignal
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

def _log(level, module, message):
    """写入日志到统一日志文件"""
    try:
        os.makedirs(LOG_DIR, exist_ok=True)
        ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        entry = f"[{ts}] [{level}] [{module}] {message}\n"
        with open(LOG_FILE, "a", encoding="utf-8") as f:
            f.write(entry)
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
    """构建 source 所有库的 bash 命令前缀"""
    libs = ["logger.sh", "hardware.sh", "license.sh", "permission.sh", "network.sh"]
    parts = []
    for lib in libs:
        path = os.path.join(ACTIVE_LIB_DIR, lib)
        parts.append(f'source "{path}" 2>/dev/null')
    return "; ".join(parts)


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

        # VM 配置状态
        self.vm_root_element = None
        self.vm_config = {}
        self.vm_disks = []
        self.vm_devices = []
        self.vm_disk_widgets = []

        self._init_ui()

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
        log_info("overview", "刷新概览信息")
        self.status_bar.showMessage("正在刷新概览信息...")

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
        ctrl_layout.addWidget(start_btn)
        ctrl_layout.addWidget(stop_btn)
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
                        name = os.path.basename(source)
                        # 获取磁盘容量
                        cap_stdout, _, cap_rc = run_bash_simple(
                            f'LANG=C {VIRSH_CMD} domblkinfo {vm_name} {target} 2>/dev/null | grep "^Capacity" | awk \'{{print $2}}\''
                        )
                        if cap_rc == 0 and cap_stdout:
                            gb = int(cap_stdout) / 1024 / 1024 / 1024
                            disk_info.append(f"{name} ({gb:.0f}GB)")
                        else:
                            disk_info.append(name)
        if not disk_info:
            for d in self.vm_disks:
                name = os.path.basename(d.get('path', ''))
                disk_info.append(name)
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
        log_info("vm", f"启动虚拟机 {vm_name}")
        stdout, _, rc = run_bash_simple(f'LANG=C {VIRSH_CMD} domstate {vm_name} 2>&1')
        state = stdout.strip().lower() if rc == 0 else ""
        if state == "running":
            self.status_bar.showMessage("虚拟机已在运行中")
        elif state in ("shut off", "saved", "paused"):
            run_bash_simple(f'{VIRSH_CMD} start {vm_name} 2>&1')
            self.status_bar.showMessage("虚拟机已启动")
        else:
            run_bash_simple(f'{VIRSH_CMD} start {vm_name} 2>&1')
            self.status_bar.showMessage("虚拟机已启动")
        self._refresh_vm_tab()

    def _vm_stop(self):
        """关闭虚拟机"""
        vm_name = _get_vm_name()
        reply = QMessageBox.question(
            self, "确认关闭", "确定要关闭虚拟机吗？\n未保存的工作可能会丢失。",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No
        )
        if reply != QMessageBox.Yes:
            return
        self.status_bar.showMessage("正在关闭虚拟机...")
        log_info("vm", f"关闭虚拟机 {vm_name}")
        run_bash_simple(f'{VIRSH_CMD} shutdown {vm_name} 2>&1')
        self.status_bar.showMessage("已发送关机指令")
        self._refresh_vm_tab()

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
            frame.setLayout(fl)
            self.vm_disk_config_layout.addWidget(frame)
            self.vm_disk_widgets.append({'frame': frame, 'path': path_edit, 'index': i})

        self.vm_disk_config_layout.addStretch()

    def _add_disk(self):
        """添加磁盘"""
        filename, _ = QFileDialog.getOpenFileName(
            self, "选择磁盘镜像", "/var/lib/libvirt/images",
            "QCOW2 磁盘镜像 (*.qcow2);;所有文件 (*.*)"
        )
        if filename:
            self.vm_disks.append({"path": filename, "device": "disk", "bus": "virtio"})
            self._update_disk_widgets()
            self.status_bar.showMessage(f"已添加磁盘: {filename}")

    def _remove_disk(self):
        """删除磁盘"""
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
                self.status_bar.showMessage(f"已添加 {len(dialog.get_selected_devices())} 个 PCI 设备")
        except Exception as e:
            QMessageBox.critical(self, "错误", f"扫描 PCI 设备失败: {e}")

    def _remove_device(self):
        """删除选中的直通设备"""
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
        log_info("vm", f"应用虚拟机配置: CPU={self.vm_cpus_spin.value()}, 内存={self.vm_memory_spin.value()}MB, 磁盘={len(self.vm_disks)}, 设备={len(self.vm_devices)}")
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

        self.app_list = QListWidget()
        self.app_list.setSelectionMode(QAbstractItemView.SingleSelection)
        list_layout.addWidget(self.app_list)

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

        batch_btn = QPushButton("批量快捷方式")
        batch_btn.setStyleSheet(BTN_INFO)
        batch_btn.clicked.connect(self._app_batch)

        pin_btn = QPushButton("固定到任务栏")
        pin_btn.setStyleSheet(BTN_PRIMARY)
        pin_btn.clicked.connect(self._app_pin)

        refresh_btn = QPushButton("刷新列表")
        refresh_btn.setStyleSheet(BTN_DEFAULT)
        refresh_btn.clicked.connect(self._refresh_app_list)

        btn_grid.addWidget(add_btn)
        btn_grid.addWidget(remove_btn)
        btn_grid.addWidget(batch_btn)
        btn_grid.addWidget(pin_btn)
        btn_grid.addStretch()
        btn_grid.addWidget(refresh_btn)
        layout.addLayout(btn_grid)

        page.setLayout(layout)

        QTimer.singleShot(300, self._refresh_app_list)
        return page

    def _refresh_app_list(self):
        """刷新应用列表"""
        self.app_list.clear()
        apps_path = os.path.join(SCRIPT_DIR, "apps")
        if not os.path.isdir(apps_path):
            apps_path = APPS_DIR

        if not os.path.isdir(apps_path):
            item = QListWidgetItem("应用目录不存在")
            item.setFlags(item.flags() & ~Qt.ItemIsEnabled)
            self.app_list.addItem(item)
            return

        found = False
        for entry in sorted(os.listdir(apps_path)):
            app_dir = os.path.join(apps_path, entry)
            info_file = os.path.join(app_dir, "info")
            if not os.path.isfile(info_file):
                continue

            found = True
            # 读取应用路径
            exe_path = ""
            try:
                with open(info_file, 'r') as f:
                    for line in f:
                        if line.startswith("WIN_EXECUTABLE="):
                            exe_path = line.split("=", 1)[1].strip().strip('"\'')
                            break
            except Exception:
                pass

            display = f"{entry}"
            if exe_path:
                display += f"  ({exe_path})"
            self.app_list.addItem(display)

        if not found:
            item = QListWidgetItem("暂无已注册应用")
            item.setFlags(item.flags() & ~Qt.ItemIsEnabled)
            self.app_list.addItem(item)

    def _get_app_script(self):
        """获取 wave-app.sh 路径"""
        local = os.path.join(SCRIPT_DIR, "wave-app.sh")
        if os.path.isfile(local):
            return local
        return os.path.join(WAVE_DIR, "wave-app.sh")

    def _app_add(self):
        """添加应用"""
        app_script = self._get_app_script()
        if not os.path.isfile(app_script):
            QMessageBox.warning(self, "错误", f"应用管理脚本不存在:\n{app_script}")
            return

        # 简单输入对话框
        name, ok = QInputDialog_getText(self, "添加应用", "请输入应用名称:")
        if not ok or not name.strip():
            return

        name = name.strip()
        path, ok = QInputDialog_getText(
            self, "添加应用",
            f"请输入 Windows 应用路径\n(例如: C:\\App\\program.exe):"
        )
        if not ok or not path.strip():
            return

        self.status_bar.showMessage(f"正在添加应用: {name}...")
        cmd = f'sudo bash "{app_script}" add --name "{name}" --path "{path.strip()}"'
        stdout, stderr, rc = run_bash_simple(cmd, timeout=30)

        if rc == 0:
            QMessageBox.information(self, "成功", f"应用 '{name}' 添加成功")
            self._refresh_app_list()
        else:
            QMessageBox.warning(self, "添加失败", f"添加应用失败:\n{stderr[-400:] or stdout[-400:]}")
        self.status_bar.showMessage("就绪")

    def _app_remove(self):
        """移除应用"""
        current = self.app_list.currentItem()
        if not current:
            QMessageBox.warning(self, "提示", "请先选择要移除的应用")
            return

        app_name = current.text().split("  ")[0].strip()
        reply = QMessageBox.question(
            self, "确认移除",
            f"确定要移除应用 '{app_name}' 吗？",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No
        )
        if reply != QMessageBox.Yes:
            return

        app_script = self._get_app_script()
        self.status_bar.showMessage(f"正在移除应用: {app_name}...")
        cmd = f'sudo bash "{app_script}" remove "{app_name}"'
        stdout, stderr, rc = run_bash_simple(cmd, timeout=30)

        if rc == 0:
            QMessageBox.information(self, "成功", f"应用 '{app_name}' 已移除")
            self._refresh_app_list()
        else:
            QMessageBox.warning(self, "移除失败", f"移除应用失败:\n{stderr[-400:] or stdout[-400:]}")
        self.status_bar.showMessage("就绪")

    def _app_batch(self):
        """批量创建快捷方式"""
        app_script = self._get_app_script()
        if not os.path.isfile(app_script):
            QMessageBox.warning(self, "错误", f"应用管理脚本不存在:\n{app_script}")
            return

        self.status_bar.showMessage("正在批量创建快捷方式...")
        cmd = f'bash "{app_script}" batch'
        stdout, stderr, rc = run_bash_simple(cmd, timeout=60)

        if rc == 0:
            QMessageBox.information(self, "成功", f"批量快捷方式创建完成\n\n{stdout[-500:]}")
        else:
            QMessageBox.warning(self, "失败", f"批量快捷方式创建失败:\n{stderr[-400:] or stdout[-400:]}")
        self.status_bar.showMessage("就绪")

    def _app_pin(self):
        """固定到任务栏"""
        current = self.app_list.currentItem()
        if not current:
            QMessageBox.warning(self, "提示", "请先选择要固定的应用")
            return

        app_name = current.text().split("  ")[0].strip()
        app_script = self._get_app_script()

        self.status_bar.showMessage(f"正在固定应用到任务栏: {app_name}...")
        cmd = f'bash "{app_script}" pin "{app_name}"'
        stdout, stderr, rc = run_bash_simple(cmd, timeout=30)

        if rc == 0:
            QMessageBox.information(self, "成功", f"应用 '{app_name}' 已固定到任务栏")
        else:
            QMessageBox.warning(self, "失败", f"固定到任务栏失败:\n{stderr[-400:] or stdout[-400:]}")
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

            vm_limit = info.get("VM_LIMIT", "0")
            self.lbl_lic_vm_limit.setText(vm_limit if vm_limit != "0" else "无限制")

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
        save_path, _ = QFileDialog.getSaveFileName(
            self, "导出设备指纹",
            os.path.expanduser("~/wave-fingerprint.txt"),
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

        refresh_log_btn = QPushButton("刷新")
        refresh_log_btn.setStyleSheet(BTN_DEFAULT)
        refresh_log_btn.setMinimumWidth(80)
        refresh_log_btn.clicked.connect(self._load_log)
        toolbar.addWidget(refresh_log_btn)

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
        return page

    def _load_log(self):
        """加载日志"""
        category = self.log_category_combo.currentText()
        lines = self.log_lines_combo.currentText()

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

    def _export_log(self):
        """导出日志文件"""
        if not os.path.isfile(LOG_FILE):
            QMessageBox.information(self, "提示", "暂无日志可导出")
            return

        save_path, _ = QFileDialog.getSaveFileName(
            self, "导出日志",
            os.path.expanduser("~/wave-console.log"),
            "日志文件 (*.log);;所有文件 (*.*)"
        )
        if save_path:
            shutil.copy2(LOG_FILE, save_path)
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

def main():
    # 检查图形界面环境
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
