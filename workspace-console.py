#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
海光 Workspace 管理控制台
Unified Management Console GUI

统一管理虚拟机、应用、授权、日志和系统配置
"""

import sys
import os
import subprocess
import glob
from datetime import datetime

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
        QProgressBar, QFrame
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

WORKSPACE_DIR = os.environ.get("WORKSPACE_DIR", "/opt/workspace")
LIB_DIR = os.path.join(WORKSPACE_DIR, "lib")
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
LOCAL_LIB_DIR = os.path.join(SCRIPT_DIR, "lib")
LOG_DIR = os.path.join(WORKSPACE_DIR, "logs")
APPS_DIR = os.path.join(WORKSPACE_DIR, "apps")
LICENSE_DIR = os.path.join(WORKSPACE_DIR, ".license")
USERS_CONF = os.path.join(WORKSPACE_DIR, "etc", "users.conf")

# 使用本地 lib 目录优先，回退到安装路径
ACTIVE_LIB_DIR = LOCAL_LIB_DIR if os.path.isdir(LOCAL_LIB_DIR) else LIB_DIR

# 产品版本
PRODUCT_VERSION = "2.0.0"

# 日志类别
LOG_CATEGORIES = ["hardware", "vm", "app", "license", "error"]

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
BTN_PRIMARY = "background-color: #1565C0; color: white; font-weight: bold;"
BTN_SUCCESS = "background-color: #2E7D32; color: white; font-weight: bold;"
BTN_DANGER = "background-color: #C62828; color: white; font-weight: bold;"
BTN_WARNING = "background-color: #E65100; color: white; font-weight: bold;"
BTN_INFO = "background-color: #0277BD; color: white; font-weight: bold;"
BTN_DEFAULT = "background-color: #EEEEEE; color: #333333;"

# 状态颜色
COLOR_ACTIVE = "#2E7D32"
COLOR_INACTIVE = "#C62828"
COLOR_WARNING = "#E65100"
COLOR_INFO = "#1565C0"
COLOR_MUTED = "#757575"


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


def create_status_indicator(active=True, text=""):
    """创建带颜色圆点的状态标签"""
    color = COLOR_ACTIVE if active else COLOR_INACTIVE
    label = QLabel(text)
    label.setStyleSheet(f"color: {color}; font-weight: bold; font-size: 14px;")
    return label


# ============================================================================
# 主窗口
# ============================================================================

class WorkspaceConsole(QMainWindow):
    """海光 Workspace 统一管理控制台"""

    def __init__(self):
        super().__init__()
        self.setWindowTitle("海光 Workspace 管理控制台")
        self.setMinimumSize(900, 680)
        self.resize(1000, 720)
        self._init_ui()

    def _init_ui(self):
        """初始化界面"""
        # 头部区域
        header = self._create_header()

        # 选项卡
        self.tabs = QTabWidget()
        self.tabs.addTab(self._create_overview_tab(), "概览")
        self.tabs.addTab(self._create_vm_tab(), "虚拟机")
        self.tabs.addTab(self._create_app_tab(), "应用管理")
        self.tabs.addTab(self._create_license_tab(), "授权管理")
        self.tabs.addTab(self._create_log_tab(), "日志")
        self.tabs.addTab(self._create_system_tab(), "系统")

        # 中央布局
        central = QWidget()
        layout = QVBoxLayout()
        layout.setContentsMargins(8, 8, 8, 4)
        layout.addWidget(header)
        layout.addWidget(self.tabs, 1)

        # 状态栏
        self.status_bar = QStatusBar()
        self.setStatusBar(self.status_bar)
        self.status_bar.showMessage("就绪")

        central.setLayout(layout)
        self.setCentralWidget(central)

    def _create_header(self):
        """创建顶部标题栏"""
        header = QFrame()
        header.setStyleSheet(
            "background-color: #1565C0; border-radius: 6px; padding: 8px;"
        )
        layout = QHBoxLayout()
        layout.setContentsMargins(12, 6, 12, 6)

        title = QLabel("海光 Workspace 管理控制台")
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
        hw_form.setSpacing(6)

        self.lbl_cpu_model = QLabel("--")
        self.lbl_cpu_cores = QLabel("--")
        self.lbl_cpu_gen = QLabel("--")

        hw_form.addRow("CPU 型号:", self.lbl_cpu_model)
        hw_form.addRow("CPU 核心:", self.lbl_cpu_cores)
        hw_form.addRow("海光代数:", self.lbl_cpu_gen)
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

        # 刷新按钮
        btn_layout = QHBoxLayout()
        refresh_btn = QPushButton("刷新概览")
        refresh_btn.setStyleSheet(BTN_INFO)
        refresh_btn.clicked.connect(self._refresh_overview)
        btn_layout.addStretch()
        btn_layout.addWidget(refresh_btn)
        layout.addLayout(btn_layout)

        layout.addStretch()
        page.setLayout(layout)

        # 首次加载
        QTimer.singleShot(100, self._refresh_overview)
        return page

    def _refresh_overview(self):
        """刷新概览信息"""
        self.status_bar.showMessage("正在刷新概览信息...")

        # 系统信息
        stdout, _, _ = run_bash_simple('hostname')
        self.lbl_hostname.setText(stdout if stdout else "未知")

        stdout, _, _ = run_bash_simple(
            'grep "^PRETTY_NAME=" /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d \\"\''
        )
        self.lbl_os_version.setText(stdout if stdout else "未知")

        stdout, _, _ = run_bash_simple(
            'uptime -p 2>/dev/null || uptime | sed "s/.*up/up/"'
        )
        self.lbl_uptime.setText(stdout if stdout else "未知")

        # 硬件信息
        stdout, _, _ = run_bash('hw_detect_cpu && echo "$HW_CPU_MODEL"')
        self.lbl_cpu_model.setText(stdout if stdout else "检测失败")

        stdout, _, _ = run_bash('hw_detect_cpu 2>/dev/null; echo "${HW_CPU_CORES:-未知}"')
        self.lbl_cpu_cores.setText(stdout if stdout else "未知")

        stdout, _, _ = run_bash('hw_detect_cpu 2>/dev/null; echo "${HW_CPU_GEN:-未知}"')
        gen = stdout.strip()
        gen_display = f"第 {gen} 代" if gen and gen != "unknown" else "未知"
        self.lbl_cpu_gen.setText(gen_display)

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
        stdout, _, rc = run_bash_simple(
            'virsh domstate WorkspaceVM 2>/dev/null || echo "NOT_FOUND"'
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
    # Tab 2: 虚拟机
    # ========================================================================

    def _create_vm_tab(self):
        """创建虚拟机选项卡"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(10)

        # VM 配置信息
        config_group = QGroupBox("虚拟机配置")
        config_form = QFormLayout()
        config_form.setSpacing(6)

        self.lbl_vm_cpu = QLabel("--")
        self.lbl_vm_memory = QLabel("--")
        self.lbl_vm_name = QLabel("--")

        config_form.addRow("名称:", self.lbl_vm_name)
        config_form.addRow("CPU 核心数:", self.lbl_vm_cpu)
        config_form.addRow("内存 (MB):", self.lbl_vm_memory)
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

        # 网络模式
        net_group = QGroupBox("网络配置")
        net_form = QFormLayout()
        net_form.setSpacing(6)

        self.lbl_net_mode = QLabel("检测中...")
        self.lbl_net_mode.setStyleSheet(f"color: {COLOR_MUTED};")
        net_form.addRow("网络模式:", self.lbl_net_mode)

        auto_net_btn = QPushButton("自动配置网络")
        auto_net_btn.setStyleSheet(BTN_PRIMARY)
        auto_net_btn.setMaximumWidth(180)
        auto_net_btn.clicked.connect(self._auto_configure_network)
        net_form.addRow("", auto_net_btn)

        net_group.setLayout(net_form)
        layout.addWidget(net_group)

        # 控制按钮
        btn_layout = QHBoxLayout()

        start_btn = QPushButton("启动虚拟机")
        start_btn.setStyleSheet(BTN_SUCCESS)
        start_btn.clicked.connect(self._vm_start)

        stop_btn = QPushButton("关闭虚拟机")
        stop_btn.setStyleSheet(BTN_DANGER)
        stop_btn.clicked.connect(self._vm_stop)

        refresh_vm_btn = QPushButton("刷新状态")
        refresh_vm_btn.setStyleSheet(BTN_DEFAULT)
        refresh_vm_btn.clicked.connect(self._refresh_vm_tab)

        btn_layout.addWidget(start_btn)
        btn_layout.addWidget(stop_btn)
        btn_layout.addStretch()
        btn_layout.addWidget(refresh_vm_btn)
        layout.addLayout(btn_layout)

        layout.addStretch()
        page.setLayout(layout)

        QTimer.singleShot(200, self._refresh_vm_tab)
        return page

    def _refresh_vm_tab(self):
        """刷新虚拟机选项卡"""
        self.status_bar.showMessage("正在刷新虚拟机信息...")

        # VM 名称
        stdout, _, _ = run_bash_simple(
            'grep "^VM_NAME=" /opt/workspace/workspace.conf 2>/dev/null | cut -d= -f2 | tr -d \\"\''
            ' || echo "WorkspaceVM"'
        )
        self.lbl_vm_name.setText(stdout if stdout else "WorkspaceVM")

        # CPU / 内存 从 XML 配置读取
        stdout, _, _ = run_bash_simple(
            'xmllint --xpath "string(//vcpu)" /etc/libvirt/qemu/WorkspaceVM.xml 2>/dev/null'
        )
        self.lbl_vm_cpu.setText(stdout if stdout else "未知")

        stdout, _, _ = run_bash_simple(
            'xmllint --xpath "string(//memory)" /etc/libvirt/qemu/WorkspaceVM.xml 2>/dev/null'
            ' | awk \'{print int($1/1024)}\''
        )
        self.lbl_vm_memory.setText(stdout if stdout else "未知")

        # VM 运行状态
        stdout, _, _ = run_bash_simple(
            'virsh domstate WorkspaceVM 2>/dev/null || echo "NOT_FOUND"'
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

        # 网络模式
        stdout, _, _ = run_bash('net_detect_mode 2>/dev/null')
        lines = [l.strip() for l in stdout.split('\n') if l.strip() in ('bridge', 'nat')]
        if lines:
            mode = lines[-1].upper()
            self.lbl_net_mode.setText(mode)
            self.lbl_net_mode.setStyleSheet(f"color: {COLOR_INFO}; font-weight: bold;")
        else:
            self.lbl_net_mode.setText("未配置")
            self.lbl_net_mode.setStyleSheet(f"color: {COLOR_MUTED};")

        self.status_bar.showMessage("虚拟机信息已刷新")

    def _vm_start(self):
        """启动虚拟机"""
        self.status_bar.showMessage("正在启动虚拟机...")
        stdout, stderr, rc = run_bash_simple(
            'virsh start WorkspaceVM 2>&1'
        )
        if rc == 0:
            QMessageBox.information(self, "成功", "虚拟机已启动")
        else:
            QMessageBox.warning(self, "启动失败", f"虚拟机启动失败:\n{stderr or stdout}")
        self._refresh_vm_tab()

    def _vm_stop(self):
        """关闭虚拟机"""
        reply = QMessageBox.question(
            self, "确认关闭",
            "确定要关闭虚拟机吗？\n未保存的工作可能会丢失。",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No
        )
        if reply != QMessageBox.Yes:
            return

        self.status_bar.showMessage("正在关闭虚拟机...")
        stdout, stderr, rc = run_bash_simple(
            'virsh shutdown WorkspaceVM 2>&1'
        )
        if rc == 0:
            QMessageBox.information(self, "成功", "已发送关机指令")
        else:
            QMessageBox.warning(self, "关机失败", f"虚拟机关机失败:\n{stderr or stdout}")
        self._refresh_vm_tab()

    def _auto_configure_network(self):
        """自动配置网络"""
        self.status_bar.showMessage("正在自动配置网络...")
        stdout, stderr, rc = run_bash('net_auto_configure')
        if rc == 0:
            QMessageBox.information(self, "成功", f"网络自动配置完成\n\n{stdout[-400:]}")
        else:
            QMessageBox.warning(self, "配置失败", f"网络配置失败:\n{stderr[-400:] or stdout[-400:]}")
        self._refresh_vm_tab()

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
        """获取 workspace-app.sh 路径"""
        local = os.path.join(SCRIPT_DIR, "workspace-app.sh")
        if os.path.isfile(local):
            return local
        return os.path.join(WORKSPACE_DIR, "workspace-app.sh")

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
        layout.setSpacing(10)

        # 当前授权状态
        status_group = QGroupBox("授权状态")
        status_form = QFormLayout()
        status_form.setSpacing(6)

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
        action_group = QGroupBox("授权操作")
        action_layout = QVBoxLayout()

        btn_row1 = QHBoxLayout()
        export_btn = QPushButton("导出设备指纹")
        export_btn.setStyleSheet(BTN_INFO)
        export_btn.clicked.connect(self._license_export_fingerprint)

        import_btn = QPushButton("导入授权文件")
        import_btn.setStyleSheet(BTN_SUCCESS)
        import_btn.clicked.connect(self._license_import)

        btn_row1.addWidget(export_btn)
        btn_row1.addWidget(import_btn)
        btn_row1.addStretch()
        action_layout.addLayout(btn_row1)

        btn_row2 = QHBoxLayout()
        check_btn = QPushButton("检查授权有效性")
        check_btn.setStyleSheet(BTN_PRIMARY)
        check_btn.clicked.connect(self._license_check)

        refresh_lic_btn = QPushButton("刷新状态")
        refresh_lic_btn.setStyleSheet(BTN_DEFAULT)
        refresh_lic_btn.clicked.connect(self._refresh_license)

        btn_row2.addWidget(check_btn)
        btn_row2.addStretch()
        btn_row2.addWidget(refresh_lic_btn)
        action_layout.addLayout(btn_row2)

        action_group.setLayout(action_layout)
        layout.addWidget(action_group)

        # 授权信息文本框
        self.lic_detail_text = QTextEdit()
        self.lic_detail_text.setReadOnly(True)
        self.lic_detail_text.setMaximumHeight(200)
        self.lic_detail_text.setPlaceholderText("授权详细信息将显示在这里...")
        layout.addWidget(self.lic_detail_text)

        page.setLayout(layout)

        QTimer.singleShot(400, self._refresh_license)
        return page

    def _refresh_license(self):
        """刷新授权信息"""
        self.status_bar.showMessage("正在刷新授权信息...")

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

        # 详细状态文本
        stdout, _, _ = run_bash('license_show_status')
        self.lic_detail_text.setText(stdout if stdout else "无法获取授权详细信息")

        self.status_bar.showMessage("授权信息已刷新")

    def _license_export_fingerprint(self):
        """导出设备指纹"""
        save_path, _ = QFileDialog.getSaveFileName(
            self, "导出设备指纹",
            os.path.expanduser("~/workspace-fingerprint.txt"),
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
        layout.setSpacing(10)

        # 日志选择栏
        select_layout = QHBoxLayout()

        select_layout.addWidget(QLabel("日志类别:"))
        self.log_category_combo = QComboBox()
        self.log_category_combo.addItems(LOG_CATEGORIES)
        self.log_category_combo.currentTextChanged.connect(self._load_log)
        select_layout.addWidget(self.log_category_combo)

        select_layout.addWidget(QLabel("显示行数:"))
        self.log_lines_combo = QComboBox()
        self.log_lines_combo.addItems(["50", "100", "200", "500", "1000"])
        self.log_lines_combo.setCurrentIndex(1)
        self.log_lines_combo.currentTextChanged.connect(self._load_log)
        select_layout.addWidget(self.log_lines_combo)

        select_layout.addStretch()

        refresh_log_btn = QPushButton("刷新")
        refresh_log_btn.setStyleSheet(BTN_DEFAULT)
        refresh_log_btn.clicked.connect(self._load_log)
        select_layout.addWidget(refresh_log_btn)

        export_log_btn = QPushButton("导出日志")
        export_log_btn.setStyleSheet(BTN_INFO)
        export_log_btn.clicked.connect(self._export_log)
        select_layout.addWidget(export_log_btn)

        layout.addLayout(select_layout)

        # 日志内容
        self.log_text = QTextEdit()
        self.log_text.setReadOnly(True)
        self.log_text.setPlaceholderText("选择日志类别后显示日志内容...")
        self.log_text.setLineWrapMode(QTextEdit.NoWrap)
        layout.addWidget(self.log_text)

        page.setLayout(layout)

        QTimer.singleShot(500, self._load_log)
        return page

    def _load_log(self):
        """加载选中类别的日志"""
        category = self.log_category_combo.currentText()
        lines = self.log_lines_combo.currentText()

        # 查找日志文件
        local_log_dir = os.path.join(SCRIPT_DIR, "logs")
        active_log_dir = local_log_dir if os.path.isdir(local_log_dir) else LOG_DIR

        log_subdir = os.path.join(active_log_dir, category)
        if not os.path.isdir(log_subdir):
            self.log_text.setText(f"日志目录不存在: {log_subdir}")
            return

        # 找到最新的日志文件
        log_files = sorted(
            glob.glob(os.path.join(log_subdir, "*.log")),
            key=os.path.getmtime,
            reverse=True
        )

        if not log_files:
            self.log_text.setText(f"暂无 {category} 类别日志")
            return

        # 读取最后 N 行
        target_file = log_files[0]
        try:
            n = int(lines)
            result = subprocess.run(
                ['tail', '-n', str(n), target_file],
                capture_output=True, text=True, timeout=10
            )
            content = result.stdout
        except Exception as e:
            content = f"读取日志失败: {e}"

        header = f"=== {os.path.basename(target_file)} (最后 {lines} 行) ===\n\n"
        self.log_text.setText(header + content)

    def _export_log(self):
        """导出所有日志"""
        self.status_bar.showMessage("正在导出日志...")
        stdout, stderr, rc = run_bash('log_export')

        if rc == 0:
            # 尝试从输出中提取文件路径
            export_path = ""
            for line in stdout.split('\n'):
                if '/tmp/workspace-logs-' in line:
                    # 提取文件路径
                    import re
                    match = re.search(r'/tmp/workspace-logs-\S+\.tar\.gz', line)
                    if match:
                        export_path = match.group(0)
                        break

            if export_path and os.path.isfile(export_path):
                # 询问保存位置
                save_path, _ = QFileDialog.getSaveFileName(
                    self, "保存导出日志",
                    os.path.expanduser(f"~/{os.path.basename(export_path)}"),
                    "tar.gz 压缩包 (*.tar.gz);;所有文件 (*.*)"
                )
                if save_path:
                    import shutil
                    shutil.copy2(export_path, save_path)
                    QMessageBox.information(self, "导出成功", f"日志已导出到:\n{save_path}")
                else:
                    QMessageBox.information(self, "导出成功", f"日志临时文件:\n{export_path}")
            else:
                QMessageBox.information(self, "导出完成", stdout[-500:])
        else:
            QMessageBox.warning(self, "导出失败", f"日志导出失败:\n{stderr[-400:] or stdout[-400:]}")
        self.status_bar.showMessage("就绪")

    # ========================================================================
    # Tab 6: 系统
    # ========================================================================

    def _create_system_tab(self):
        """创建系统选项卡"""
        page = QWidget()
        layout = QVBoxLayout()
        layout.setSpacing(10)

        # 硬件信息
        hw_group = QGroupBox("硬件详细信息")
        hw_layout = QVBoxLayout()

        self.hw_detail_text = QTextEdit()
        self.hw_detail_text.setReadOnly(True)
        self.hw_detail_text.setMaximumHeight(220)
        hw_layout.addWidget(self.hw_detail_text)

        hw_btn_layout = QHBoxLayout()
        refresh_hw_btn = QPushButton("刷新硬件信息")
        refresh_hw_btn.setStyleSheet(BTN_DEFAULT)
        refresh_hw_btn.clicked.connect(self._refresh_hardware)
        hw_btn_layout.addStretch()
        hw_btn_layout.addWidget(refresh_hw_btn)
        hw_layout.addLayout(hw_btn_layout)

        hw_group.setLayout(hw_layout)
        layout.addWidget(hw_group)

        # 权限管理
        perm_group = QGroupBox("用户权限管理")
        perm_layout = QVBoxLayout()

        self.user_table = QTableWidget()
        self.user_table.setColumnCount(2)
        self.user_table.setHorizontalHeaderLabels(["用户名", "角色"])
        self.user_table.horizontalHeader().setStretchLastSection(True)
        self.user_table.horizontalHeader().setSectionResizeMode(0, QHeaderView.Stretch)
        self.user_table.setSelectionBehavior(QAbstractItemView.SelectRows)
        self.user_table.setEditTriggers(QAbstractItemView.NoEditTriggers)
        self.user_table.setMaximumHeight(160)
        perm_layout.addWidget(self.user_table)

        perm_btn_layout = QHBoxLayout()

        add_user_btn = QPushButton("添加用户")
        add_user_btn.setStyleSheet(BTN_SUCCESS)
        add_user_btn.clicked.connect(self._add_user)

        remove_user_btn = QPushButton("移除用户")
        remove_user_btn.setStyleSheet(BTN_DANGER)
        remove_user_btn.clicked.connect(self._remove_user)

        refresh_user_btn = QPushButton("刷新用户列表")
        refresh_user_btn.setStyleSheet(BTN_DEFAULT)
        refresh_user_btn.clicked.connect(self._refresh_users)

        perm_btn_layout.addWidget(add_user_btn)
        perm_btn_layout.addWidget(remove_user_btn)
        perm_btn_layout.addStretch()
        perm_btn_layout.addWidget(refresh_user_btn)
        perm_layout.addLayout(perm_btn_layout)

        perm_group.setLayout(perm_layout)
        layout.addWidget(perm_group)

        # 关于
        about_group = QGroupBox("关于")
        about_layout = QVBoxLayout()

        about_text = QLabel(
            f"海光 Workspace 管理工具\n"
            f"版本: {PRODUCT_VERSION}\n"
            f"海光 (Hygon) C86 平台 Windows 应用无缝投射解决方案\n\n"
            f"基于 openEuler + KVM/libvirt + FreeRDP 构建"
        )
        about_text.setStyleSheet(f"color: {COLOR_MUTED};")
        about_layout.addWidget(about_text)

        about_btn_layout = QHBoxLayout()
        about_btn = QPushButton("关于")
        about_btn.setStyleSheet(BTN_DEFAULT)
        about_btn.clicked.connect(self._show_about)
        about_btn_layout.addStretch()
        about_btn_layout.addWidget(about_btn)
        about_layout.addLayout(about_btn_layout)

        about_group.setLayout(about_layout)
        layout.addWidget(about_group)

        page.setLayout(layout)

        QTimer.singleShot(600, self._refresh_hardware)
        QTimer.singleShot(650, self._refresh_users)
        return page

    def _refresh_hardware(self):
        """刷新硬件信息"""
        self.status_bar.showMessage("正在获取硬件信息...")
        stdout, _, _ = run_bash('hw_print_info')
        self.hw_detail_text.setText(stdout if stdout else "无法获取硬件信息")
        self.status_bar.showMessage("就绪")

    def _refresh_users(self):
        """刷新用户列表"""
        self.status_bar.showMessage("正在刷新用户列表...")

        stdout, _, _ = run_bash('perm_list_users')
        self.user_table.setRowCount(0)

        if not stdout:
            self.user_table.setRowCount(1)
            self.user_table.setItem(0, 0, QTableWidgetItem("无用户数据"))
            self.user_table.setItem(0, 1, QTableWidgetItem("--"))
            self.status_bar.showMessage("就绪")
            return

        # 解析用户列表: 跳过表头和分隔线
        users = []
        for line in stdout.split('\n'):
            stripped = line.strip()
            if not stripped:
                continue
            # 跳过信息行、表头行、分隔线
            if (stripped.startswith('[') or stripped.startswith('用户名')
                    or stripped.startswith('---') or stripped.startswith('已注册')):
                continue
            # 有效行: "username  角色"
            parts = stripped.split()
            if len(parts) >= 2:
                users.append((parts[0], parts[1]))

        self.user_table.setRowCount(len(users))
        for i, (uname, role) in enumerate(users):
            self.user_table.setItem(i, 0, QTableWidgetItem(uname))
            self.user_table.setItem(i, 1, QTableWidgetItem(role))

        self.status_bar.showMessage(f"已加载 {len(users)} 个用户")

    def _add_user(self):
        """添加用户"""
        name, ok = QInputDialog_getText(self, "添加用户", "请输入新用户名:")
        if not ok or not name.strip():
            return
        name = name.strip()

        password, ok = QInputDialog_getText(self, "添加用户", "请输入密码:", echo=False)
        if not ok or not password:
            return

        role, ok = QInputDialog_getItem(
            self, "添加用户", "请选择角色:",
            ["admin (运维管理员)", "user (普通用户)"], 0, False
        )
        if not ok:
            return

        role_name = "admin" if "admin" in role else "user"

        self.status_bar.showMessage(f"正在添加用户: {name}...")
        cmd = f'perm_create_user "{name}" "{password}" "{role_name}"'
        stdout, stderr, rc = run_bash(cmd)

        if rc == 0:
            QMessageBox.information(self, "成功", f"用户 '{name}' 创建成功")
            self._refresh_users()
        else:
            QMessageBox.warning(
                self, "创建失败",
                f"用户创建失败:\n{stdout[-400:] or stderr[-400:]}"
            )
        self.status_bar.showMessage("就绪")

    def _remove_user(self):
        """移除用户"""
        row = self.user_table.currentRow()
        if row < 0:
            QMessageBox.warning(self, "提示", "请先选择要移除的用户")
            return

        username = self.user_table.item(row, 0).text()
        reply = QMessageBox.question(
            self, "确认移除",
            f"确定要移除用户 '{username}' 吗？",
            QMessageBox.Yes | QMessageBox.No, QMessageBox.No
        )
        if reply != QMessageBox.Yes:
            return

        self.status_bar.showMessage(f"正在移除用户: {username}...")
        cmd = f'perm_remove_user "{username}"'
        stdout, stderr, rc = run_bash(cmd)

        if rc == 0:
            QMessageBox.information(self, "成功", f"用户 '{username}' 已移除")
            self._refresh_users()
        else:
            QMessageBox.warning(
                self, "移除失败",
                f"用户移除失败:\n{stdout[-400:] or stderr[-400:]}"
            )
        self.status_bar.showMessage("就绪")

    def _show_about(self):
        """显示关于对话框"""
        QMessageBox.about(
            self,
            "关于 - 海光 Workspace",
            f"<h3>海光 Workspace 管理控制台</h3>"
            f"<p>版本 {PRODUCT_VERSION}</p>"
            f"<hr>"
            f"<p>海光 (Hygon) C86 平台</p>"
            f"<p>Windows 应用无缝投射商业化解方案</p>"
            f"<p>基于 openEuler + KVM/libvirt + FreeRDP</p>"
            f"<hr>"
            f"<p style='color: #757575; font-size: 11px;'>"
            f"© 2026 海光信息技术有限公司"
            f"</p>"
        )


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

    window = WorkspaceConsole()
    window.show()

    sys.exit(app.exec_())


if __name__ == '__main__':
    main()
