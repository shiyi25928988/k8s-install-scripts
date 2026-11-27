# Linux × Kubernetes 版本兼容矩阵

> 说明：本文件是版本档的选型参考，不是实机认证结论。补丁版本号（如 v1.29.15）为示例，
> 以实际离线包或 `https://pkgs.k8s.io/core:/stable:/v1.xx/rpm/` 中存在的版本为准。
> 上线前务必执行 `scripts/precheck.sh` 与 `install-*.sh --check`，并用
> `kubeadm config images list --kubernetes-version=<版本>` 复核镜像标签。

## 1. Linux 版本档

| OS 档位 | 适用系统 | 包管理 / 包体 | 建议 K8s | 关键点 |
|---|---|---|---|---|
| `kylin-v10` | 银河麒麟高级服务器 V10 / SP1 / SP2 | yum / el7 | 1.24 ~ 1.28 | 与参考脚本一致；必须导出 `KYLIN_SECURITY=0`；内核建议 4.19+ |
| `kylin-v10-sp3` | 银河麒麟 V10 SP3（el8 用户态） | dnf / el8 | 1.26 ~ 1.31 | 不能复用 el7 依赖 RPM；需重新打包 deps |
| `uos-20` | 统信 UOS 服务器版 20 | yum / el7 | 1.24 ~ 1.28 | 注意 exec 白名单与本地源 |
| `centos-7` | CentOS 7 | yum / el7 | 1.24 ~ 1.27 | 系统已 EOL；3.10 内核跑 1.28+ 风险高，建议先升级内核 |
| `rocky-8` | Rocky / AlmaLinux / Stream 8 | dnf / el8 | 1.26 ~ 1.31 | nftables 与 Calico iptables 规则需确认 |
| `rocky-9` | RHEL 9 系 | dnf / el9 | 1.28 ~ 1.31 | cgroup v2 默认开启，需 systemd cgroup driver |
| `openeuler-22.03` | openEuler 22.03 LTS | dnf / el8 | 1.26 ~ 1.30 | 部分镜像缺 container-selinux，用离线包补齐 |
| `ubuntu-20.04` | Ubuntu 20.04 (focal) | apt / deb | 1.24 ~ 1.28 | cgroup v1；apt 包版本带 `-1.1` 修订号，脚本自动探测 |
| `ubuntu-22.04` | Ubuntu 22.04 (jammy) | apt / deb | 1.26 ~ 1.31 | cgroup v2；containerd 必须 `SystemdCgroup=true` |
| `ubuntu-24.04` | Ubuntu 24.04 (noble) | apt / deb | 1.28 ~ 1.31 | 脚本强制 >= 1.28；apt key 用 signed-by keyring；建议 containerd >= 1.7 |
| `debian-12` | Debian 11 / 12 | apt / deb | 1.26 ~ 1.31 | 默认无 firewalld，脚本会跳过 |

自动识别映射见 `lib/detect_os.sh`；未识别的发行版用 `--os <档位>` 显式指定。

## 2. K8s 版本档

| 档位 | kubeadm API | pause（兜底） | etcd（兜底） | CoreDNS（兜底） | crictl | containerd 最低 | Calico |
|---|---|---|---|---|---|---|---|
| `v1.24.17` | v1beta3 | 3.7 | 3.5.3-0 | v1.8.6 | v1.24.2 | 1.6.0 | v3.24.5 |
| `v1.25.16` | v1beta3 | 3.8 | 3.5.5-0 | v1.9.3 | v1.25.0 | 1.6.0 | v3.25.0 |
| `v1.26.15` | v1beta3 | 3.9 | 3.5.6-0 | v1.9.3 | v1.26.0 | 1.6.0 | v3.26.4 |
| `v1.27.16` | v1beta3 | 3.9 | 3.5.7-0 | v1.10.1 | v1.27.0 | 1.6.0 | v3.26.4 |
| `v1.28.5` | v1beta3 | 3.9 | 3.5.9-0 | v1.10.1 | v1.28.0 | 1.6.0 | v3.25.0（参考脚本） |
| `v1.29.15` | v1beta3 | 3.9 | 3.5.10-0 | v1.11.1 | v1.29.0 | 1.6.0 | v3.27.3 |
| `v1.30.10` | v1beta3 | 3.9 | 3.5.12-0 | v1.11.3 | v1.30.0 | 1.6.0 | v3.28.2 |
| `v1.31.6` | **v1beta4** | 3.10 | 3.5.15-0 | v1.11.3 | v1.31.1 | **1.7.0** | v3.28.2 |

标注「兜底」的标签只在取不到 kubeadm 时使用。正常运行路径是：

1. `lib/runtime.sh` 用 `kubeadm config images list --kubernetes-version=...` 解析 pause 镜像，写入 containerd `sandbox_image`；
2. `lib/images.sh` 用同一清单推导离线 tar 包文件名，并补齐 `registry.k8s.io` 别名；
3. `tools/gen-image-manifest.sh` 可按任意版本生成 MANIFEST，不依赖人工维护镜像表。

因此**同一个镜像导入逻辑覆盖所有 K8s 版本**，各版本只需更换离线镜像包。

## 3. 组合选型建议

| 组合 | 结论 | 说明 |
|---|---|---|
| kylin-v10 + 1.28.5 | 推荐 | 参考脚本原始组合，el7 RPM 与镜像包现成 |
| kylin-v10-sp3 + 1.30.10 | 推荐 | 需重新打 el8 依赖包，注意 dnf 源 |
| openeuler-22.03 + 1.28.5 | 需验证 | 先确认 container-selinux、内核模块 |
| rocky-9 + 1.31.6 | 推荐 | cgroup v2 + containerd 1.7.x + kubeadm v1beta4 |
| ubuntu-22.04 + 1.30.10 | 推荐 | apt keyring + apt-mark hold |
| ubuntu-24.04 + 1.31.6 | 推荐 | 仅 >= 1.28，脚本已做强制校验 |
| centos-7 + 1.31.6 | 不支持 | 内核与用户态过旧，先升级 OS 或内核 |
| ubuntu-24.04 + 1.24.17 | 不支持 | `validate_matrix` 会直接报错退出 |
| cgroup v2 主机 + 1.23 及以下 | 不支持 | Kubernetes 1.24 起才完整支持 cgroup v2 |

## 4. 版本切换检查清单

1. `config/cluster.env`（或 `local.env`）中 `K8S_PROFILE`、`OS_PROFILE` 是否指向新档位。
2. `bundle/deps/<OS档>/` 的 RPM/DEB 是否对应 `PKG_DIST_TAG`（el7 / el8 / el9 / deb）。
3. `bundle/images/<K8S版本>/MANIFEST` 是否由目标版本的 kubeadm 生成。
4. containerd 是否满足 `CONTAINERD_MIN_VERSION`（1.31+ 建议 1.7.x）；`crictl` 是否与版本档一致。
5. `calico.yaml` 是否与 `CALICO_VERSION` 匹配，`POD_NETWORK_CIDR` 是否与 kubeadm 配置一致。
6. 执行 `scripts/precheck.sh` 与 `tools/check-bundle.sh`，再 `install-*.sh --check` 预览。
