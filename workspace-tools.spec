%{!?install_dir: %global install_dir /opt/workspace}
%{!?bin_dir: %global bin_dir %{install_dir}/bin}
%{!?apps_dir: %global apps_dir %{install_dir}/apps}
%{!?lib_dir: %global lib_dir %{install_dir}/lib}
%{!?etc_dir: %global etc_dir %{install_dir}/etc}

# 禁用调试包和调试信息
%global debug_package %{nil}
%global __strip /bin/true

Name:           workspace-tools
Version:        %{workspace_version:1.0.0}
Release:        %{workspace_release:1}%{?dist}
Summary:        工作区工具集 - 海光平台 KVM+RDP 商业化解决方案

License:        Proprietary
URL:            https://github.com/workspace-tools/workspace-tools
Source0:        %{name}-%{version}.tar.gz

# DP-002: 核心运行依赖
Requires:       bash
Requires:       python3
Requires:       qemu-kvm
Requires:       libvirt
Requires:       libvirt-client
Requires:       virt-install
Requires:       dmidecode
Requires:       lshw
Requires:       freerdp
Requires:       python3-qt5
Requires:       zenity

# systemd 服务安装需要
Requires(post): systemd
Requires(preun): systemd
Requires(postun): systemd

%description
工作区工具集 — 海光平台 openEuler KVM+RDP 商业化解决方案

功能:
  - KVM 虚拟机管理 (创建/启动/停止/删除)
  - RDP/RemoteApp 远程应用投射
  - 海光 CPU 硬件兼容性检测
  - License 授权管理 (硬件绑定/离线激活)
  - 两级权限管理 (admin/user)
  - 网络自动配置 (桥接/NAT)
  - 结构化日志与一键导出

默认安装路径: %{install_dir}

U盘安装介质制作:
  1. 将 RPM 包复制到 U盘根目录
  2. 在目标 openEuler 机器上挂载 U盘
  3. sudo dnf install /mnt/usb/workspace-tools-*.rpm
  4. 安装完成后自动运行图形化安装向导

%prep
%setup -q

%build
# 所有二进制已在编译阶段生成，无需构建

%install
rm -rf %{buildroot}

# 创建目标目录
mkdir -p %{buildroot}%{bin_dir}
mkdir -p %{buildroot}%{apps_dir}
mkdir -p %{buildroot}%{lib_dir}
mkdir -p %{buildroot}%{etc_dir}
mkdir -p %{buildroot}%{_bindir}
mkdir -p %{buildroot}%{_unitdir}

# 复制二进制文件到 bin 目录
if [ -d "bin" ]; then
    find bin -type f -executable -exec cp -p {} %{buildroot}%{bin_dir}/ \;
fi

# 复制 apps 目录（如果存在且非空）
if [ -d "apps" ] && [ "$(ls -A apps 2>/dev/null)" ]; then
    cp -r apps/* %{buildroot}%{apps_dir}/ 2>/dev/null || true
fi

# 复制 lib 共享库
if [ -d "lib" ]; then
    cp -r lib/*.sh %{buildroot}%{lib_dir}/
fi

# 复制 etc 配置文件
if [ -d "etc" ]; then
    cp -r etc/* %{buildroot}%{etc_dir}/
fi

# 复制配置文件（如果存在）
if [ -f "workspace.conf" ]; then
    install -m 644 workspace.conf %{buildroot}%{install_dir}/
fi

# 复制主脚本到安装根目录
for script in workspace-launcher.sh workspace-connect.sh workspace-app.sh \
              workspace-license.sh workspace-installer.sh; do
    if [ -f "$script" ]; then
        install -m 755 "$script" %{buildroot}%{install_dir}/
    fi
done

# 复制 Python 配置工具
if [ -f "workspace-config.py" ]; then
    install -m 755 workspace-config.py %{buildroot}%{install_dir}/
fi

# 安装 systemd 服务文件 (从 etc 目录)
if [ -f "%{buildroot}%{etc_dir}/workspace-license.service" ]; then
    cp %{buildroot}%{etc_dir}/workspace-license.service \
       %{buildroot}%{_unitdir}/workspace-license.service
fi

# 创建到 /usr/local/bin 的符号链接（如果存在二进制文件）
if [ -d "%{buildroot}%{bin_dir}" ]; then
    for binary in %{buildroot}%{bin_dir}/*; do
        if [ -f "$binary" ] && [ -x "$binary" ]; then
            name=$(basename "$binary")
            ln -sf ../../../opt/workspace/bin/$name %{buildroot}%{_bindir}/$name
        fi
    done
fi

# 创建主脚本符号链接
for script in workspace-launcher workspace-connect workspace-app workspace-config; do
    src="%{buildroot}%{install_dir}/${script}.sh"
    if [ ! -f "$src" ]; then
        src="%{buildroot}%{install_dir}/${script}.py"
    fi
    if [ -f "$src" ]; then
        ln -sf %{install_dir}/${script}.* %{buildroot}%{_bindir}/${script} 2>/dev/null || true
    fi
done

# 设置权限
find %{buildroot}%{bin_dir} -type f -exec chmod 755 {} \;
find %{buildroot}%{lib_dir} -type f -exec chmod 755 {} \;
if [ -d "%{buildroot}%{apps_dir}" ]; then
    find %{buildroot}%{apps_dir} -type f -exec chmod 644 {} \;
    find %{buildroot}%{apps_dir} -type d -exec chmod 755 {} \;
fi

# 创建安装信息文件
cat > %{buildroot}%{install_dir}/.rpm-info << EOF
Package: %{name}
Version: %{version}-%{release}
Install Date: $(date)
Install Dir: %{install_dir}
EOF

%clean
rm -rf %{buildroot}

%post
# 设置正确的权限
if [ -d "%{bin_dir}" ]; then
    chown -R root:root %{bin_dir}
    find %{bin_dir} -type f -exec chmod 755 {} \;
fi

if [ -d "%{apps_dir}" ]; then
    chown -R root:root %{apps_dir}
    find %{apps_dir} -type d -exec chmod 777 {} \;
fi

# 设置 lib 和 etc 目录权限
if [ -d "%{lib_dir}" ]; then
    chown -R root:root %{lib_dir}
    find %{lib_dir} -type f -exec chmod 755 {} \;
fi

if [ -d "%{etc_dir}" ]; then
    chown -R root:root %{etc_dir}
fi

# 设置主脚本权限
for script in workspace-launcher.sh workspace-connect.sh workspace-app.sh \
              workspace-license.sh workspace-installer.sh; do
    if [ -f "%{install_dir}/$script" ]; then
        chmod 755 "%{install_dir}/$script"
    fi
done

if [ -f "%{install_dir}/workspace-config.py" ]; then
    chmod 755 "%{install_dir}/workspace-config.py"
fi

# 创建运行时目录
mkdir -p %{install_dir}/.license
chmod 700 %{install_dir}/.license
mkdir -p %{install_dir}/logs

# 刷新系统路径
if [ -x /usr/bin/hash ]; then
    /usr/bin/hash -r
fi

echo "工作区工具已安装到: %{install_dir}"
echo "工具路径: %{bin_dir}"
echo "符号链接: %{_bindir}"

# DP-001: 运行图形化安装向导
# 在有显示器的环境下自动启动 zenity 向导
# 在无显示器环境 (如 SSH) 下使用 --text 模式
if [ -f "%{install_dir}/workspace-installer.sh" ]; then
    if [ -n "${DISPLAY:-}" ] && command -v zenity &>/dev/null; then
        nohup %{install_dir}/workspace-installer.sh >> %{install_dir}/logs/installer.log 2>&1 &
    else
        echo ""
        echo "================================================"
        echo "  请运行安装向导完成初始配置:"
        echo "  sudo %{install_dir}/workspace-installer.sh"
        echo "  或 (文本模式):"
        echo "  sudo %{install_dir}/workspace-installer.sh --text"
        echo "================================================"
        echo ""
    fi
fi

%preun
if [ "$1" = 0 ]; then
    echo "正在卸载工作区工具..."

    # 停止并禁用 License 服务
    if systemctl is-active --quiet workspace-license 2>/dev/null; then
        systemctl stop workspace-license 2>/dev/null || true
    fi
    systemctl disable workspace-license 2>/dev/null || true

    # 删除 systemd 服务文件
    rm -f %{_unitdir}/workspace-license.service 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null || true

    # 删除桌面快捷方式
    rm -f /usr/share/applications/workspace-console.desktop 2>/dev/null || true
    update-desktop-database /usr/share/applications/ 2>/dev/null || true

    # 删除符号链接
    if [ -d "%{bin_dir}" ]; then
        for binary in %{bin_dir}/*; do
            if [ -f "$binary" ] && [ -x "$binary" ]; then
                name=$(basename "$binary")
                rm -f "%{_bindir}/$name" 2>/dev/null || true
            fi
        done
    fi

    # 删除主脚本符号链接
    for script in workspace-launcher workspace-connect workspace-app workspace-config; do
        rm -f "%{_bindir}/${script}" 2>/dev/null || true
    done
fi

%postun
if [ "$1" = 0 ]; then
    echo "工作区工具已卸载"
    # 刷新系统路径
    if [ -x /usr/bin/hash ]; then
        /usr/bin/hash -r
    fi
fi

%files
%defattr(-,root,root,-)
%dir %{install_dir}
%config(noreplace) %{install_dir}/workspace.conf
%{install_dir}/.rpm-info
%dir %{bin_dir}
%{bin_dir}/*
%dir %{apps_dir}
%dir %{lib_dir}
%{lib_dir}/*.sh
%dir %{etc_dir}
%{etc_dir}/*
%{install_dir}/workspace-launcher.sh
%{install_dir}/workspace-connect.sh
%{install_dir}/workspace-app.sh
%{install_dir}/workspace-license.sh
%{install_dir}/workspace-installer.sh
%{install_dir}/workspace-config.py
%{_unitdir}/workspace-license.service
%{_bindir}/*

%changelog
* Sun Apr 26 2026 Workspace Tools Maintainer <maintainer@workspace-tools.com> - 1.0.0-1
- 初始版本
- 支持自定义安装路径
* Sat May 16 2026 Workspace Tools Maintainer <maintainer@workspace-tools.com> - 1.0.0-2
- DP-001: 图形化安装向导 (zenity)
- DP-002: 一键依赖部署 (qemu-kvm, libvirt, FreeRDP, PyQt5)
- DP-003: 硬件兼容性自动检测
- DP-004: U盘安装介质支持
- 添加 lib/ 共享库和 etc/ 配置文件打包
- 添加 systemd 服务文件安装
- 添加管理控制台桌面快捷方式
