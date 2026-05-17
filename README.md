# Wave

海光平台 openEuler KVM+RDP 商业化解决方案 — 在 Linux 桌面无缝运行 Windows 应用。

## 一键安装

```bash
sudo dnf install wave-*.rpm
```

安装后重启即可使用。RPM 自动完成全部系统配置：

- DDE 桌面环境 + 图形界面自启动
- 虚拟机注册 (WaveVM) + 开机自启动
- 防火墙放行 (RDP/VNC)
- IOMMU、SELinux、用户权限
- 内嵌 RDP 客户端 (wave-rdp)

## 功能

| 组件 | 说明 |
|------|------|
| **wave-launcher** | 应用启动器 — 管理虚拟机生命周期，启动 Windows 应用 |
| **wave-connect** | 远程桌面连接 — 交互式连接到虚拟机 |
| **wave-config** | 图形化配置 — CPU/内存/磁盘/设备透传 |
| **wave-app** | 应用管理 — 添加、删除、列出 Windows 应用 |
| **wave-console** | 管理控制台 — 统一 GUI 管理界面 |
| **wave-rdp** | RDP 客户端 — 内嵌，无需单独安装 |

## 编译 & 打包

```bash
# 1. 编译（自动构建 FreeRDP3 并提取到构建目录）
./compile.sh

# 2. 打包（生成单个 RPM）
./package-rpm.sh
```

## 使用

```bash
# 启动 Windows 应用
wave-launcher <应用名>

# 连接远程桌面
wave-connect remote

# 图形化配置虚拟机
sudo wave-config

# 管理应用
wave-app add              # 添加应用
wave-app list             # 列出应用
wave-app remove <名称>     # 删除应用

# 管理控制台
sudo wave-console
```

## 配置

编辑 `/opt/wave/wave.conf`：

```bash
VM_NAME="WaveVM"
WAVE_IP="192.168.122.28"
WAVE_USER="sclead"
WAVE_PASS="sclead"
```
