%{!?install_dir: %global install_dir /opt/wave}
%{!?bin_dir: %global bin_dir %{install_dir}/bin}
%{!?apps_dir: %global apps_dir %{install_dir}/apps}
%{!?etc_dir: %global etc_dir %{install_dir}/etc}
%{!?freerdp3_dir: %global freerdp3_dir %{install_dir}/freerdp3}

# 禁用调试包和调试信息
%global debug_package %{nil}
%global __strip /bin/true
# 不自动扫描内嵌 freerdp3 库的依赖
%global __requires_exclude_from ^%{freerdp3_dir}/
%global __provides_exclude_from ^%{freerdp3_dir}/

Name:           wave
Version:        %{wave_version:1.0.0}
Release:        %{wave_release:1}%{?dist}
Summary:        工作区工具集 - 海光平台 KVM+RDP 商业化解决方案

License:        Proprietary
URL:            https://github.com/wave/wave
Source0:        %{name}-%{version}.tar.gz

# ========== 全部运行依赖 ==========
# 桌面 & 基础
Requires:       bash
Requires:       openssh-server
Requires:       dde
# 虚拟化
Requires:       qemu-kvm
Requires:       libvirt
Requires:       libvirt-client
Requires:       virt-install
# 硬件 & 工具
Requires:       dmidecode
Requires:       lshw
Requires:       patchelf
# GUI
Requires:       python3
Requires:       python3-qt5
Requires:       zenity

# systemd
Requires(post): systemd
Requires(preun): systemd
Requires(postun): systemd

%description
Wave — 海光平台 openEuler KVM+RDP 商业化解决方案

一键安装，重启即用。
安装包自动完成: 桌面环境、虚拟机注册、防火墙、用户权限等全部配置。

%prep
%setup -q

%build
# 所有二进制已在编译阶段生成

%install
rm -rf %{buildroot}

# 创建目标目录
mkdir -p %{buildroot}%{bin_dir}
mkdir -p %{buildroot}%{apps_dir}
mkdir -p %{buildroot}%{etc_dir}
mkdir -p %{buildroot}%{_bindir}
mkdir -p %{buildroot}/usr/lib/systemd/system

# 复制编译后的二进制文件
if [ -d "bin" ]; then
    install -m 755 bin/wave-launcher bin/wave-app bin/wave-connect \
                     bin/wave-license bin/wave-installer \
                     bin/wave-config bin-wave-console \
                     %{buildroot}%{bin_dir}/ 2>/dev/null || true
fi
for binary in wave-launcher wave-app wave-connect \
              wave-license wave-installer \
              wave-config wave-console; do
    if [ -f "$binary" ] && [ ! -f "%{buildroot}%{bin_dir}/$binary" ]; then
        install -m 755 "$binary" %{buildroot}%{bin_dir}/
    fi
done

# 复制 apps
if [ -d "apps" ] && [ "$(ls -A apps 2>/dev/null)" ]; then
    cp -r apps/* %{buildroot}%{apps_dir}/ 2>/dev/null || true
fi

# 复制 etc
if [ -d "etc" ]; then
    cp -r etc/* %{buildroot}%{etc_dir}/
fi

# 复制配置文件
if [ -f "wave.conf" ]; then
    install -m 644 wave.conf %{buildroot}%{install_dir}/
fi

# 复制虚拟机配置
if [ -f "WaveVM.xml" ]; then
    install -m 644 WaveVM.xml %{buildroot}%{install_dir}/
fi

# systemd 服务
if [ -f "etc/wave-license.service" ]; then
    install -m 644 etc/wave-license.service \
       %{buildroot}/usr/lib/systemd/system/wave-license.service
elif [ -f "%{buildroot}%{etc_dir}/wave-license.service" ]; then
    cp %{buildroot}%{etc_dir}/wave-license.service \
       %{buildroot}/usr/lib/systemd/system/wave-license.service
fi

# 内嵌 FreeRDP3
if [ -d "freerdp3" ]; then
    mkdir -p %{buildroot}%{freerdp3_dir}
    cp -a freerdp3/* %{buildroot}%{freerdp3_dir}/
    if [ -f "%{buildroot}%{freerdp3_dir}/bin/wave-rdp" ]; then
        ln -sf %{freerdp3_dir}/bin/wave-rdp %{buildroot}%{bin_dir}/wave-rdp
    fi
fi

# /usr/local/bin 符号链接
for binary in wave-launcher wave-app wave-connect \
              wave-license wave-installer \
              wave-config wave-console; do
    if [ -f "%{buildroot}%{bin_dir}/$binary" ]; then
        ln -sf %{install_dir}/bin/$binary %{buildroot}%{_bindir}/$binary
    fi
done

# 权限
find %{buildroot}%{bin_dir} -type f -exec chmod 755 {} \;
if [ -d "%{buildroot}%{freerdp3_dir}" ]; then
    find %{buildroot}%{freerdp3_dir}/bin -type f -exec chmod 755 {} \;
    find %{buildroot}%{freerdp3_dir}/lib -type f -name "*.so*" -exec chmod 755 {} \;
fi
if [ -d "%{buildroot}%{apps_dir}" ]; then
    find %{buildroot}%{apps_dir} -type f -exec chmod 644 {} \;
    find %{buildroot}%{apps_dir} -type d -exec chmod 755 {} \;
fi

cat > %{buildroot}%{install_dir}/.rpm-info << EOF
Package: %{name}
Version: %{version}-%{release}
Install Date: $(date)
Install Dir: %{install_dir}
EOF

%clean
rm -rf %{buildroot}

%post
# ================================================================
# 以下操作在 RPM 安装时自动执行，完成全部系统配置
# ================================================================

# ----- 1. 权限 -----
chown -R root:root %{install_dir}
find %{bin_dir} -type f -exec chmod 755 {} \;
mkdir -p %{install_dir}/.license && chmod 700 %{install_dir}/.license
mkdir -p %{install_dir}/logs
find %{apps_dir} -type d -exec chmod 777 {} \; 2>/dev/null || true

# ----- 2. 图形界面自启动 -----
systemctl set-default graphical.target 2>/dev/null || true

# ----- 3. 启动基础服务 -----
systemctl enable --now sshd 2>/dev/null || true
systemctl enable --now libvirtd 2>/dev/null || true

# ----- 4. 创建用户 -----
_WAVE_USER="sclead"
if ! id "$_WAVE_USER" &>/dev/null; then
    useradd -m "$_WAVE_USER"
    echo "${_WAVE_USER}:${_WAVE_USER}" | chpasswd
    usermod -aG wheel "$_WAVE_USER"
fi
usermod -a -G kvm "$_WAVE_USER" 2>/dev/null || true
usermod -a -G libvirt "$_WAVE_USER" 2>/dev/null || true

# 创建镜像目录
mkdir -p /home/${_WAVE_USER}/Images
mkdir -p /home/${_WAVE_USER}/images
chown -R ${_WAVE_USER}:${_WAVE_USER} /home/${_WAVE_USER}/Images
chown -R ${_WAVE_USER}:${_WAVE_USER} /home/${_WAVE_USER}/images

# ----- 5. IOMMU -----
if [ -f /etc/default/grub ] && ! grep -q 'amd_iommu=on' /etc/default/grub; then
    sed -i 's/GRUB_CMDLINE_LINUX="/GRUB_CMDLINE_LINUX="amd_iommu=on iommu=pt /' /etc/default/grub
    if [ -d /sys/firmware/efi ]; then
        grub2-mkconfig -o /boot/efi/EFI/openeuler/grub.cfg 2>/dev/null || true
    else
        grub2-mkconfig -o /boot/grub2/grub.cfg 2>/dev/null || true
    fi
fi

# ----- 6. 关闭 SELinux -----
if [ -f /etc/selinux/config ]; then
    sed -i 's/^SELINUX=.*/SELINUX=disabled/' /etc/selinux/config
fi

# ----- 7. 注册虚拟机 -----
if [ -f "%{install_dir}/WaveVM.xml" ]; then
    if ! virsh dominfo WaveVM &>/dev/null; then
        virsh define %{install_dir}/WaveVM.xml >/dev/null 2>&1 || true
    fi
    virsh autostart WaveVM >/dev/null 2>&1 || true
fi

# ----- 8. 创建数据盘 -----
if [ ! -f /var/lib/libvirt/images/data.qcow2 ]; then
    mkdir -p /var/lib/libvirt/images
    qemu-img create -f qcow2 /var/lib/libvirt/images/data.qcow2 10G >/dev/null 2>&1 || true
fi

# ----- 9. 防火墙 -----
if command -v firewall-cmd &>/dev/null; then
    firewall-cmd --add-port=3389/tcp --permanent 2>/dev/null || true
    firewall-cmd --add-port=5900/tcp --permanent 2>/dev/null || true
    firewall-cmd --add-service=libvirt --permanent 2>/dev/null || true
    firewall-cmd --reload 2>/dev/null || true
fi

# ----- 10. License 服务 -----
systemctl daemon-reload 2>/dev/null || true
systemctl enable wave-license 2>/dev/null || true

# 刷新路径
hash -r 2>/dev/null || true

echo ""
echo "========================================="
echo "  Wave 安装完成！"
echo "========================================="
echo ""
echo "  虚拟机: WaveVM (已注册，开机自启动)"
echo "  RDP 客户端: wave-rdp (已内嵌)"
echo "  管理控制台: wave-console"
echo ""
echo "  重启系统后即可使用。"
echo ""

# 图形化安装向导
if [ -f "%{bin_dir}/wave-installer" ]; then
    if [ -n "${DISPLAY:-}" ] && command -v zenity &>/dev/null; then
        nohup %{bin_dir}/wave-installer >> %{install_dir}/logs/installer.log 2>&1 &
    fi
fi

%preun
if [ "$1" = 0 ]; then
    # 停止服务
    systemctl stop wave-license 2>/dev/null || true
    systemctl disable wave-license 2>/dev/null || true
    rm -f /usr/lib/systemd/system/wave-license.service
    systemctl daemon-reload 2>/dev/null || true

    # 删除桌面快捷方式
    rm -f /usr/share/applications/wave-console.desktop 2>/dev/null || true
    update-desktop-database /usr/share/applications/ 2>/dev/null || true

    # 删除符号链接
    for binary in wave-launcher wave-app wave-connect \
                  wave-license wave-installer \
                  wave-config wave-console; do
        rm -f "%{_bindir}/$binary" 2>/dev/null || true
    done
fi

%postun
if [ "$1" = 0 ]; then
    hash -r 2>/dev/null || true
fi

%files
%defattr(-,root,root,-)
%dir %{install_dir}
%config(noreplace) %{install_dir}/wave.conf
%{install_dir}/WaveVM.xml
%{install_dir}/.rpm-info
%dir %{bin_dir}
%{bin_dir}/*
%dir %{apps_dir}
%{apps_dir}/*/*
%dir %{etc_dir}
%{etc_dir}/*
%dir %{freerdp3_dir}
%{freerdp3_dir}/*
/usr/lib/systemd/system/wave-license.service
%{_bindir}/*

%changelog
* Sun May 17 2026 Wave Tools Maintainer <maintainer@wave.com> - 1.0.0-3
- 一键安装: 桌面、IOMMU、SELinux、防火墙、VM 全部自动配置
- 内嵌 FreeRDP3 (wave-rdp)，无需单独安装
- 安装完重启即用
