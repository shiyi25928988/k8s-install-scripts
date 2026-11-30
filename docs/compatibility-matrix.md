# Linux × Kubernetes 版本兼容矩阵

> 最近核查：2026-11-27。本文件是版本档的选型参考，不是实机认证结论。
> 怎么把选好的组合装起来，见 [使用手册](user-manual.md)。
> 补丁版本号（如 v1.36.6）为建档时上游最新补丁的示例值，以实际离线包或
> `https://pkgs.k8s.io/core:/stable:/v1.xx/rpm/` 中存在的版本为准。
> 上线前务必执行 `scripts/precheck.sh` 与 `install-*.sh --check`，并用
> `kubeadm config images list --kubernetes-version=<版本>` 复核镜像标签。

## 1. Linux 版本档

| OS 档位 | 适用系统 | 包管理 / 包体 | 建议 K8s | 关键点 |
|---|---|---|---|---|
| `kylin-v10` | 银河麒麟高级服务器 V10 / SP1 / SP2 | yum / el7 | 1.24 ~ 1.28 | 与参考脚本一致；必须导出 `KYLIN_SECURITY=0`；内核建议 4.19+ |
| `kylin-v10-sp3` | 银河麒麟 V10 SP3（el8 用户态） | dnf / el8 | 1.26 ~ 1.33 | 不能复用 el7 依赖 RPM；装 1.35+ 需重打 el8 deps 并验证内核 |
| `uos-20` | 统信 UOS 服务器版 20 | yum / el7 | 1.24 ~ 1.28 | 注意 exec 白名单与本地源 |
| `centos-7` | CentOS 7 | yum / el7 | 1.24 ~ 1.27 | 系统已 EOL；3.10 内核跑 1.28+ 风险高，建议先升级内核 |
| `rocky-8` | Rocky / AlmaLinux / Stream 8 | dnf / el8 | 1.26 ~ 1.33 | nftables 与 Calico iptables 规则需确认 |
| `rocky-9` | RHEL 9 系 | dnf / el9 | 1.28 ~ 1.37 | cgroup v2 默认开启，需 systemd cgroup driver；**新集群首选** |
| `openeuler-22.03` | openEuler 22.03 LTS | dnf / el8 | 1.26 ~ 1.33 | 部分镜像缺 container-selinux，用离线包补齐 |
| `ubuntu-20.04` | Ubuntu 20.04 (focal) | apt / deb | 1.24 ~ 1.28 | cgroup v1；系统本身已到标准支持末期 |
| `ubuntu-22.04` | Ubuntu 22.04 (jammy) | apt / deb | 1.26 ~ 1.35 | cgroup v2；containerd 必须 `SystemdCgroup=true` |
| `ubuntu-24.04` | Ubuntu 24.04 (noble) | apt / deb | 1.28 ~ 1.37 | 脚本强制 >= 1.28；apt key 用 signed-by keyring；建议 containerd >= 1.7 / 2.x |
| `debian-12` | Debian 11 / 12 | apt / deb | 1.26 ~ 1.36 | 默认无 firewalld，脚本会跳过 |

自动识别映射见 `lib/detect_os.sh`；未识别的发行版用 `--os <档位>` 显式指定。
el7 用户态（kylin-v10 / uos-20 / centos-7）装 1.32+ 时 `validate_matrix` 会告警，不建议用于生产新集群。

## 2. K8s 版本档（13 个）

| 档位 | 上游状态 | kubeadm API | pause（兜底） | etcd（兜底） | CoreDNS（兜底） | crictl | containerd 最低 | Calico |
|---|---|---|---|---|---|---|---|---|
| `v1.24.17` | 已 EOL | v1beta3 | 3.7 | 3.5.3-0 | v1.8.6 | v1.24.2 | 1.6.0 | v3.24.5 |
| `v1.25.16` | 已 EOL | v1beta3 | 3.8 | 3.5.5-0 | v1.9.3 | v1.25.0 | 1.6.0 | v3.25.0 |
| `v1.26.15` | 已 EOL | v1beta3 | 3.9 | 3.5.6-0 | v1.9.3 | v1.26.0 | 1.6.0 | v3.26.4 |
| `v1.27.16` | 已 EOL | v1beta3 | 3.9 | 3.5.7-0 | v1.10.1 | v1.27.0 | 1.6.0 | v3.26.4 |
| `v1.28.5` | 已 EOL | v1beta3 | 3.9 | 3.5.9-0 | v1.10.1 | v1.28.0 | 1.6.0 | v3.25.0（参考脚本） |
| `v1.29.15` | 已 EOL | v1beta3 | 3.9 | 3.5.10-0 | v1.11.1 | v1.29.0 | 1.6.0 | v3.27.3 |
| `v1.30.10` | 已 EOL（2025-06-28） | v1beta3 | 3.9 | 3.5.12-0 | v1.11.3 | v1.30.0 | 1.6.0 | v3.28.2 |
| `v1.31.6` | 已 EOL（2025-10-28） | **v1beta4** | 3.10 | 3.5.15-0 | v1.11.3 | v1.31.1 | 1.7.0 | v3.28.2 |
| `v1.32.13` | 已 EOL（2026-02-28） | v1beta4 | 3.10 | 3.5.24-0 | v1.11.3 | v1.32.0 | 1.7.0 | **v3.31.7** |
| `v1.33.13` | 已 EOL（2026-06-28） | v1beta4 | 3.10 | 3.5.24-0 | v1.12.0 | v1.33.0 | 1.7.0 | **v3.31.7** |
| `v1.35.10` | **活跃**（至 2027-02-28） | v1beta4 | 3.10 | 3.5.24-0 | v1.12.0 | v1.35.0 | 1.7.0（推荐 2.x） | **v3.32.2** |
| `v1.36.6` | **活跃**（至 2027-06-28） | v1beta4 | 3.10.1 | 3.5.24-0 | v1.12.0 | v1.36.0 | 1.7.0（推荐 2.3.x） | **v3.32.2** |
| `v1.37.2` | **最新**（至 2027-10-28） | v1beta4 | 3.10.1 | 3.5.24-0 | v1.12.0 | v1.37.0 | 1.7.0（推荐 2.3.x） | v3.32.2（未测试 1.37） |

补充事实：

- 1.34 已于 2026-10-27 EOL，故未建档；1.32 / 1.33 也只作存量复现用。
- **kubeadm v1beta3 自 1.31 弃用、1.37 彻底移除**。所有 1.32+ 新档统一 `v1beta4`；
  旧档若被硬改到 1.37+，`validate_matrix` 会直接报错。
- `config/cluster.env` 的 `K8S_ACTIVE_MINORS` 记录当前活跃分支，`precheck.sh` 会对 EOL 档位告警。
- 1.37 起 static Pod 不再允许引用 Secret / ConfigMap，控制面清单迁移时需注意。

标注「兜底」的标签只在取不到 kubeadm 时使用。正常运行路径是：

1. `lib/runtime.sh` 用 `kubeadm config images list --kubernetes-version=...` 解析 pause 镜像，写入 containerd `sandbox_image`；
2. `lib/images.sh` 用同一清单推导离线 tar 包文件名，并补齐 `registry.k8s.io` 别名；
3. `tools/gen-image-manifest.sh` 可按任意版本生成 MANIFEST，不依赖人工维护镜像表。

因此**同一个镜像导入逻辑覆盖所有 K8s 版本**，各版本只需更换离线镜像包；
但 etcd / CoreDNS 标签会随补丁版本变化，兜底值务必用目标补丁的 kubeadm 输出复核。

## 3. 组合选型建议

| 组合 | 结论 | 说明 |
|---|---|---|
| kylin-v10 + 1.28.5 | 存量复现 | 参考脚本原始组合，el7 RPM 与镜像包现成；已 EOL，不建议新建 |
| kylin-v10-sp3 + 1.30.10 | 存量复现 | 需重新打 el8 依赖包，注意 dnf 源 |
| openeuler-22.03 + 1.28.5 | 需验证 | 先确认 container-selinux、内核模块 |
| rocky-9 + 1.31.6 | 存量复现 | cgroup v2 + containerd 1.7.x + kubeadm v1beta4 |
| ubuntu-22.04 + 1.30.10 | 存量复现 | apt keyring + apt-mark hold |
| ubuntu-24.04 + 1.31.6 | 存量复现 | 仅 >= 1.28，脚本已做强制校验 |
| **rocky-9 + 1.36.6** | **推荐（新建）** | 活跃分支 + containerd 2.x + Calico 3.32.2 已测试 1.36 |
| **ubuntu-24.04 + 1.37.2** | 需验证（新建） | 最新分支，但 Calico 3.32 只测试到 1.36；建议先验证或改用 Cilium |
| ubuntu-22.04 + 1.35.10 | 推荐（新建） | 保守选择，Helm / Calico / metrics-server 生态均已覆盖 |
| centos-7 + 1.31.6 | 不支持 | 内核与用户态过旧，先升级 OS 或内核 |
| ubuntu-24.04 + 1.24.17 | 不支持 | `validate_matrix` 会直接报错退出 |
| cgroup v2 主机 + 1.23 及以下 | 不支持 | Kubernetes 1.24 起才完整支持 cgroup v2 |

## 4. 版本切换检查清单

1. `config/cluster.env`（或 `local.env`）中 `K8S_PROFILE`、`OS_PROFILE` 是否指向新档位。
2. `bundle/deps/<OS档>/` 的 RPM/DEB 是否对应 `PKG_DIST_TAG`（el7 / el8 / el9 / deb）。
3. `bundle/images/<K8S版本>/MANIFEST` 是否由**目标补丁版本**的 kubeadm 生成。
4. containerd 是否满足 `CONTAINERD_MIN_VERSION`；1.35+ 建议 2.x，
   2.x 配置必须是 `version = 3`（脚本用 `containerd config default` 生成，自动适配），
   且不再支持 CRI v1alpha2 与 Docker Schema 1 镜像。
5. `calico.yaml` 是否与 `CALICO_VERSION` 匹配，`POD_NETWORK_CIDR` 是否与 kubeadm 配置一致；
   升到 Calico 3.32 前注意 ANP/BANP 被移除、Gateway API CRD 需 >= v1.5.1。
6. `K8S_ACTIVE_MINORS` 是否随上游发布周期更新，避免误把 EOL 版本当默认。
7. 执行 `scripts/precheck.sh` 与 `tools/check-bundle.sh`，再 `install-*.sh --check` 预览。

## 5. 组件现状与替代方案（2026-11 核查）

仓库原来通过 `ADDON_YAMLS` 默认部署一批 YAML，其中**两个项目已经停止维护**。
`config/cluster.env` 的默认清单已改为只部署仍在维护的组件，存量集群若保留旧文件名，
`lib/addons.sh` 会在部署时打印告警。

| 组件 | 仓库引用 | 现状 | 建议替代 / 目标版本 | 优先级 |
|---|---|---|---|---|
| **Ingress NGINX** | `deploy.yaml` | **2026-03 退役**，不再有版本、bugfix、安全补丁，GitHub 仓库转只读 | Gateway API 实现：Envoy Gateway / NGINX Gateway Fabric / Cilium Gateway API；若必须留 Ingress 模型则换 Traefik、HAProxy Ingress | **P0（安全风险）** |
| **Kubernetes Dashboard** | `recommended.yaml`、`dashboard-user.yaml` | **2026-01 归档**（`kubernetes-retired/dashboard`，最后 chart 7.14.0），官方 Helm repo 已 404 | **Headlamp**（`kubernetes-sigs/headlamp`，v0.46.0，官方推荐，支持 OIDC / 多集群）；桌面场景可换 Freelens、Lens、k9s | **P0（安全风险）** |
| Calico | `calico.yaml` + `CALICO_VERSION` | 档位里的 3.24~3.28 **全部 EOL**；当前 3.32.2（2026-08）/ 3.31.7 活跃 | 升到 3.31.x（K8s 1.32~1.34）或 3.32.2（K8s 1.34~1.36）；也可整体换 **Cilium 1.20.2**（eBPF、Hubble 可观测、原生 Gateway API） | P1 |
| containerd | `lib/runtime.sh`、各档 `CONTAINERD_VERSION_DEFAULT` | 旧档 1.6 / 1.7；1.35+ 主流已切 **2.x**（2.1 / 2.3） | 升 containerd 2.x：`version = 3` 配置、`plugins.'io.containerd.cri.v1.runtime'` 路径；脚本用 `containerd config default` 生成，天然适配 | P1 |
| Helm | `helm-*.tar.gz` | Helm 3 已无新 minor（末版 3.22.1），当前 **Helm 4.3.2**（2026-11） | 直接换 Helm 4 离线包：包名 `helm-v4.x.y-linux-<arch>.tar.gz`、解压结构不变，`lib/addons.sh` 无需改动；注意插件兼容性与 chart v3 实验特性 | P2 |
| metrics-server | `components.yaml` | 活跃，最新 **v0.9.1**（2026-10-29） | 无需替代，升级清单即可 | P2 |
| MetalLB | `metallb.yaml`、`layer2-config.yaml` | 活跃但较旧；当前 **v0.16.1** | 升 0.16.x：配置必须用 CRD（`IPAddressPool` / `L2Advertisement`），旧 ConfigMap 早已移除；BGP 用 FRR-K8s 后端（FRR 模式已弃用），`BGPPeer` 用 v1beta2。也可用 Cilium LB IPAM + BGP 控制面整体替代 | P2 |
| crictl / etcd / CoreDNS / pause | 离线包 + 兜底标签 | 标准组件，无替代品 | 随 K8s 小版本走；镜像标签由 kubeadm 动态解析，不要手工写死 | — |

### 落地方式（脚本侧无需大改）

`lib/addons.sh` 的 `deploy_extra_addons()` 只是按文件名 `kubectl apply`，
所以替换组件 = 把新清单放进 `bundle/yaml/`，再改 `ADDON_YAMLS`：

```bash
# 例：Gateway API 实现 + Headlamp 替代退役组件
ADDON_YAMLS="components.yaml namespace.yaml metallb.yaml layer2-config.yaml \
             gateway-api-crds.yaml envoy-gateway.yaml headlamp.yaml"
```

- Gateway API 需先装标准 CRD，再装控制器；Ingress 资源可并行运行，用 DNS 切流实现零停机迁移。
- Headlamp 建议用 Helm 4 安装并接 OIDC，不要复用 Dashboard 的宽泛 ClusterRoleBinding。
- Cilium 替换 Calico 时，把 `CALICO_YAML` 指向 Cilium 清单，并确认 Pod 网段已写在清单里
  （脚本的网段改写只识别 `CALICO_IPV4POOL_CIDR`），同时把 `CALICO_VERSION` 语义改成 Cilium 版本。

### 核查来源

- Kubernetes 发行/补丁版本与生命周期：`https://kubernetes.io/releases/`、`https://kubernetes.io/releases/patch-releases`
- Ingress NGINX 退役公告：`https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/`
- Kubernetes Dashboard 归档说明与 Headlamp 推荐：`https://kubernetes.io/docs/tasks/access-application-cluster/web-ui-dashboard/`
- containerd 2.x CRI 配置：`https://containerd.io/docs/2.1/cri/config/`、`https://containerd.io/docs/2.1/containerd-2.0`
- Helm 4 changelog：`https://helm.sh/docs/changelog`
- Calico / Cilium / MetalLB / metrics-server：各项目 release notes 与官方兼容性文档
