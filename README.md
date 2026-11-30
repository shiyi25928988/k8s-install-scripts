# Kubernetes 多发行版 / 多版本安装脚本

参考 `install_master.sh`、`install_worker.sh`（银河麒麟 V10 + K8s v1.28.5 离线安装）重构而来。
原脚本把「操作系统、包管理、依赖包、镜像标签、pause 版本、Calico 版本」全部写死，换一个发行版或 K8s 版本就要复制一整份脚本；
本仓库改成 **版本档 + 公共库 + 组合入口**：

| 维度 | 位置 | 作用 |
|---|---|---|
| Linux 版本档 | `config/os/*.env` | 包管理器、el7/el8/el9/deb 包名、冲突包、SELinux/防火墙、麒麟安全开关、内核模块 |
| K8s 版本档 | `config/k8s/*.env` | kubeadm 配置 API、pause/etcd/coredns 兜底标签、containerd/crictl 最低版本、Calico 版本 |
| 公共库 | `lib/*.sh` | 系统初始化、在线/离线安装、containerd/crictl、镜像导入、kubeadm、组件部署 |
| 通用入口 | `scripts/*.sh` | 自动识别系统或由 `--os` / `--k8s` 指定 |
| 组合入口 | `matrix/<OS档>/k8s-<版本>/install-*.sh` | 每个「Linux 版本 × K8s 版本」都有独立、可直接分发的脚本 |

## 目录结构

```
config/
  cluster.env              节点信息、网段、安装源、行为开关（安装前修改）
  os/*.env                 11 个 Linux 版本档
  k8s/*.env                13 个 K8s 版本档（1.24 ~ 1.37）
lib/                       公共库（common / detect_os / profile / cli / system /
                           packages / runtime / images / kubeadm / addons）
scripts/
  install-master.sh        Master 通用入口
  install-worker.sh        Worker 通用入口
  precheck.sh              只读预检（识别结果 + 兼容性 + 离线物料）
  reset-node.sh            节点重置（危险，需确认）
matrix/                    预生成的组合入口（8 组 × master/worker）
tools/
  make-entry.sh            生成任意 OS × K8s 组合入口
  gen-image-manifest.sh    按 K8s 版本生成离线镜像清单
  check-bundle.sh          离线物料自检
bundle/                    离线物料目录（默认，内容不入库）
docs/
  user-manual.md           使用手册（完整操作流程 / 配置 / 排错）
  compatibility-matrix.md  兼容矩阵 + 组件替代方案
  pre-deploy-checklist.md  实机验证清单（拿到环境后按序执行）
```

## 快速开始

> 完整操作步骤、配置说明与故障排查见 [docs/user-manual.md](docs/user-manual.md)；
> 本节只给最短路径。

```bash
# 0) 修改节点配置（建议复制为 config/local.env，避免把 IP / token 提交入库）
cp config/cluster.env config/local.env
vi config/local.env          # HOST_NAME / NODE_IP / MASTER_IP / POD_NETWORK_CIDR ...

# 1) 只读预检：确认识别到的系统、版本档、离线物料是否齐全
sudo ./scripts/precheck.sh --config config/local.env --k8s v1.28.5 --offline

# 2) 预览安装计划（不做任何变更）
sudo ./matrix/kylin-v10/k8s-v1.28.5/install-master.sh --config config/local.env --check

# 3) 正式安装 Master
sudo ./matrix/kylin-v10/k8s-v1.28.5/install-master.sh --config config/local.env --yes

# 4) 在 Master 上取 join 命令（脚本结束也会打印，并存到 /etc/kubernetes/join-command.txt）
sudo kubeadm token create --print-join-command --ttl 0

# 5) 安装 Worker（换成对应系统的组合入口，或让脚本自动识别）
sudo ./scripts/install-worker.sh --config config/worker.env --k8s v1.28.5 --offline \
     --join-cmd "kubeadm join 10.113.16.243:6443 --token xxx --discovery-token-ca-cert-hash sha256:yyy" --yes
```

上例是**存量环境复现**（参考脚本的 1.28.5）。**新建集群建议用活跃版本**，
例如 `--k8s v1.36.6` 并搭配 `rocky-9` / `ubuntu-24.04`，物料按目标版本重新准备。

拿到真实 Linux 环境后，按 [docs/pre-deploy-checklist.md](docs/pre-deploy-checklist.md)
逐项验证（物料复核 → `--check` 预览 → 安装 → 网络/组件验证 → 留痕）。本仓库目前只做过静态与 mock 验证，
尚未在真实主机跑通完整安装。

自动识别模式（不指定 `--os` 时读取 `/etc/os-release`）：

```bash
sudo ./scripts/install-master.sh --k8s v1.36.6 --online --yes
```

新增一个组合入口：

```bash
./tools/make-entry.sh ubuntu-22.04 v1.35.10 both
# -> matrix/ubuntu-22.04/k8s-v1.35.10/install-master.sh
# -> matrix/ubuntu-22.04/k8s-v1.35.10/install-worker.sh
```

常用参数：`--check`（只读预览）、`--offline/--online`、`--bundle-dir`、`--skip-system`、`--skip-images`、
`--skip-addons`、`--only-addons`（仅重部署组件）、`--force-reset`、`--yes`。完整列表见 `install-master.sh --help`。

## 支持的版本档

| 类型 | 档位 |
|---|---|
| Linux | `kylin-v10`、`kylin-v10-sp3`、`uos-20`、`centos-7`、`rocky-8`、`rocky-9`、`openeuler-22.03`、`ubuntu-20.04`、`ubuntu-22.04`、`ubuntu-24.04`、`debian-12` |
| K8s（存量复现，均已 EOL） | `v1.24.17` ~ `v1.31.6`（8 个）、`v1.32.13`、`v1.33.13` |
| K8s（上游活跃，新建推荐） | `v1.35.10`、`v1.36.6`、`v1.37.2` |

生命周期说明（核查于 2026-11-27）：上游只维护最近三个小版本 1.35 / 1.36 / 1.37；
1.32、1.33、1.34 已分别于 2026-02、2026-06、2026-10 结束支持，1.34 因已 EOL 未建档。
`config/cluster.env` 的 `K8S_ACTIVE_MINORS` 记录活跃分支，`precheck.sh` 会对 EOL 档位告警。
另外 **kubeadm v1beta3 在 1.37 被彻底移除**，1.32+ 新档统一使用 `v1beta4`。

组合限制、镜像标签对照、**组件替代方案**见 [docs/compatibility-matrix.md](docs/compatibility-matrix.md)。

## 组件现状与替代（重要）

原 `ADDON_YAMLS` 默认包含的两个组件已停止维护，新集群默认清单已移除它们：

- **Ingress NGINX**（`deploy.yaml`）：2026-03 退役、不再有安全补丁 → 迁到 Gateway API 实现（Envoy Gateway / NGINX Gateway Fabric / Cilium Gateway API）。
- **Kubernetes Dashboard**（`recommended.yaml`、`dashboard-user.yaml`）：2026-01 归档 → 官方推荐 **Headlamp**。

其余建议：Calico 升 3.31.x / 3.32.2（或换 Cilium 1.20+）、containerd 升 2.x、Helm 升 4.x、
metrics-server 升 0.9.1、MetalLB 升 0.16.x 并改用 CRD。完整对照与迁移步骤见兼容矩阵第 5 节。
脚本的 `deploy_extra_addons()` 只是按文件名 `kubectl apply`，替换组件只需换 `bundle/yaml/` 里的清单并改 `ADDON_YAMLS`。

## 离线物料

```
bundle/
  deps/<OS档>/        *.rpm 或 *.deb、crictl-vX-linux-amd64.tar.gz、helm-*.tar.gz
  images/<K8S版本>/    *.tar.gz 镜像包 + MANIFEST
  yaml/                calico.yaml 及 components.yaml / metallb.yaml 等
```

- `MANIFEST` 格式：`<tar包文件名> <主镜像名> [额外标签...]`，示例见 `bundle/images/MANIFEST.example`。
  用 `./tools/gen-image-manifest.sh --k8s v1.36.6 --output bundle/images/v1.36.6/MANIFEST` 生成。
- 没有 MANIFEST 时，脚本会扫描目录内所有 `*.tar.gz` 导入，再依据 `kubeadm config images list` 自动补齐 `registry.k8s.io` 别名。
- **兼容原脚本**：物料直接放在 `/tmp` 也能识别；也可在 `cluster.env` 设置 `DEPENDENCY_ZIP_URL`，脚本会自动下载并解压依赖 zip。
- 执行 `./tools/check-bundle.sh --os kylin-v10 --k8s v1.28.5 --offline` 检查物料是否齐全。

## 版本差异落在哪里

**Linux 版本**：`OS_FAMILY` / `PKG_MANAGER` / `PKG_DIST_TAG` 决定用 yum、dnf 还是 apt，以及离线包目录；
`CONFLICT_PKGS` 只有 el7 兼容档才执行（对应参考脚本里那一长串 `yum erase`）；
`FIREWALL_UNIT` 区分 firewalld / ufw；`SELINUX_CONFIG` 决定要不要改 SELinux；
`EXTRA_ENV` 处理银河麒麟的 `KYLIN_SECURITY=0`、`KYLIN_CMD_INTERCEPT_DISABLE=1`；
deb 系还会用 `apt-cache madison` 自动探测 `1.28.5-1.1` 这类带修订号的包版本。

**K8s 版本**：`KUBEADM_CONFIG_API` 决定生成的 `kubeadm-init.yaml` 用 `v1beta3` 还是 `v1beta4`（1.31+；1.37 起只能用 v1beta4）；
`PAUSE_IMAGE` **不再写死 3.9**，优先用 `kubeadm config images list --kubernetes-version` 动态解析并写入 containerd 的 `sandbox_image`；
`CRICTL_VERSION` / `CONTAINERD_MIN_VERSION` / `CALICO_VERSION` 随版本变化；
镜像标签与 tarball 命名按版本清单自动推导，不需要为每个版本改脚本。
1.35+ 档位默认指向 containerd 2.x，`lib/runtime.sh` 用 `containerd config default` 生成配置，自动适配 1.x 的 `version = 2` 与 2.x 的 `version = 3`。

## 相对参考脚本的改进

- `/etc/hosts`、`/etc/fstab`、`/etc/profile` 幂等写入，不再重复追加；覆盖配置前自动备份。
- 不无条件 `crictl rmi $(crictl images -q)`（需显式 `PURGE_IMAGES=1`）；
  不无条件 `kubeadm reset -f`（检测到旧集群直接报错，需 `--force-reset`）。
- `set -euo pipefail` + 明确的失败提示；`--check` 只读预览；`precheck.sh` 可提前批量分发。
- 支持在线安装（阿里云镜像 / pkgs.k8s.io）、deb 系发行版、arm64 物料目录。
- join token 不入库（`.gitignore`），保存到文件时权限 600。
- kubeadm 改用 `--config` 文件（网段、SAN、cgroupDriver 集中管理），而不是一长串命令行参数。
- EOL 版本档主动告警；退役组件不再默认部署，存量清单部署时给出告警。

## 新增一个 K8s / Linux 版本

1. 复制 `config/k8s/v1.36.6.env` → `config/k8s/v1.XX.Y.env`，按 `kubeadm config images list --kubernetes-version=v1.XX.Y` 修正兜底标签、Calico、crictl 版本。
   或复制 `config/os/rocky-9.env` → 新 OS 档，调整包管理器、dist tag、冲突包。
2. 更新 `config/cluster.env` 的 `K8S_ACTIVE_MINORS`（若上游活跃分支变化）。
3. `./tools/gen-image-manifest.sh --k8s v1.XX.Y --output bundle/images/v1.XX.Y/MANIFEST`
4. `./tools/make-entry.sh <os档> v1.XX.Y both`
5. `./scripts/precheck.sh --os <os档> --k8s v1.XX.Y --offline` 验证（预检本身即为只读，无需 `--check`）。

> 注意：版本档里的补丁版本号是示例值，请以实际离线包 / 软件源中存在的版本为准；
> 生产环境建议把 `DISABLE_FIREWALL=0` 并改用端口白名单，而不是直接关闭防火墙。
