# Kubernetes 多版本安装脚本 · 使用手册

> 适用：当前 `main` 分支（2026-11-30），11 个 Linux 版本档 × 13 个 K8s 版本档。
> 读者：负责在客户环境实施 / 运维集群的工程师。
> 正式安装需要 **root**；`precheck.sh`、`--check`、`check-bundle.sh` 均为只读，可放心先跑。

## 先看这一页：文档怎么分工

| 我想…… | 看哪份 |
|---|---|
| 快速上手、了解仓库结构 | [README](../README.md) |
| **完整照着做一遍安装**（本手册） | `docs/user-manual.md` |
| 选哪个 OS × K8s 版本、组件替代方案 | [兼容矩阵](compatibility-matrix.md) |
| 拿到真实环境后逐项验证、留痕 | [实机验证清单](pre-deploy-checklist.md) |
| 离线物料目录怎么摆、MANIFEST 怎么写 | [bundle/README](../bundle/README.md) |

---

## 1. 五分钟理解这套脚本

### 1.1 三层结构

| 层 | 位置 | 作用 |
|---|---|---|
| 版本档 | `config/os/*.env`、`config/k8s/*.env` | 把「发行版差异」和「K8s 版本差异」写成配置：包管理器、dist tag、kubeadm API、镜像标签兜底、containerd / Calico 版本 |
| 公共库 | `lib/*.sh` | 系统初始化、rpm/deb 在线与离线安装、containerd、镜像导入、kubeadm、组件部署。所有入口共用，**换版本不改代码** |
| 入口 | `scripts/*.sh`、`matrix/*/*/install-*.sh` | 通用入口按 `--os` / `--k8s` 选档；组合入口是固定好两个档位的薄封装，可直接分发给现场 |

### 1.2 配置优先级（从低到高）

```
config/cluster.env  →  --config FILE  →  K8s 版本档  →  OS 版本档  →  命令行参数
```

后加载的同名变量覆盖先加载的；`apply_cli_overrides` 最后执行，所以 `--host`、`--master-ip`、`--pod-cidr` 等**始终最高**。
版本档只定义版本相关字段，节点信息一律写在 `cluster.env` / `local.env` 里。

> `--config` 的路径按**当前工作目录**解析。建议 `cd` 到仓库根目录执行，或传绝对路径。

### 1.3 一次安装会做什么

| Master（`install-master.sh`，7 步） | Worker（`install-worker.sh`，6 步） |
|---|---|
| 1 系统初始化 → 2 装包 → 3 配置 containerd/crictl/kubelet → 4 导入镜像 → 5 `kubeadm init` → 6 部署 Calico 及附加组件 → 7 校验 + 输出 join 命令 | 1 系统初始化 → 2 装包 → 3 配置运行时 → 4 导入镜像 → 5 `kubeadm join` → 6 校验 |

系统初始化包含：主机名与 `/etc/hosts`、关闭防火墙 / SELinux / Swap、内核模块与 sysctl。
所有写入都是**幂等**的（重复执行不会重复追加），覆盖 `/etc/hosts`、`/etc/fstab`、`/etc/profile`、SELinux 配置前会自动生成 `*.bak.<时间戳>` 备份。

### 1.4 四道安全网

- `--check`：只打印识别结果与安装计划，**不改动系统**。
- `precheck.sh`：只读预检，可提前批量分发到所有节点。
- 检测到 `/etc/kubernetes/*.conf` 已存在时**直接报错**，不静默 `kubeadm reset`；确需覆盖用 `--force-reset`。
- 默认不清空已有镜像（需 `PURGE_IMAGES=1`）、不无条件 reset、join token 落盘权限 600 且不入库。

---

## 2. 准备

### 2.1 主机要求

- root 权限；`x86_64` 或 `arm64`；内存 ≥ 2 G、CPU ≥ 2 核（控制面建议更多）。
- 内核 ≥ 4.19（el7 / 麒麟 V10 跑新版本尤其建议升级内核）；cgroup v2 主机需 K8s ≥ 1.24。
- swap 关闭、时间同步、节点间 `6443 / 10250 / 2379-2380` 及 CNI 所需端口（VXLAN 8472 / BGP 179 等）互通。
- 各节点 `product_uuid`、MAC、主机名唯一且可解析。
- 在线模式需能访问 `K8S_REPO_MIRROR`（默认 aliyun）或 `pkgs.k8s.io`；离线模式需备齐物料。

### 2.2 拿到仓库

```bash
git clone https://github.com/shiyi25928988/k8s-install-scripts.git
cd k8s-install-scripts
# Windows 拷贝过来的必须确认两件事：
grep -rl $'\r' --include='*.sh' --include='*.env' . || echo "LF ok"
ls -l scripts/install-master.sh      # 应为 -rwxr-xr-x；否则 chmod +x scripts/*.sh tools/*.sh matrix/*/*/install-*.sh
```

仓库已用 `.gitattributes` 锁定 `*.sh` / `*.env` 为 LF，入口脚本执行位为 `100755`。
若从 zip 包分发且出现 `^M: bad interpreter`，用 `dos2unix` 或 `sed -i 's/\r$//' <file>` 处理。

### 2.3 选版本组合

查 [兼容矩阵](compatibility-matrix.md) 第 1~3 节。当前建议：

- **新建集群**：`rocky-9 + v1.36.6`（已生成组合入口，上游活跃、Calico 3.32.2 已测 1.36）；保守选择 `ubuntu-22.04 + v1.35.10`。
- **存量复现**：`kylin-v10 + v1.28.5`（参考脚本原始组合），或已有物料对应的档位。
- `v1.24.17` ~ `v1.33.13` 均已 EOL，`precheck` 会告警；1.34 已 EOL 未建档。

### 2.4 准备物料（离线）

目录结构与 MANIFEST 格式见 [bundle/README](../bundle/README.md)。最小可用集：

```
bundle/
├── deps/<OS档>/     kubelet/kubeadm/kubectl/containerd/cri-tools 的 *.rpm 或 *.deb、
│                    crictl-v<版本>-linux-<arch>.tar.gz、helm-*.tar.gz（可选）
├── images/<K8S版本>/ 各组件 *.tar.gz + MANIFEST
└── yaml/            calico.yaml + ADDON_YAMLS 里列出的清单
```

```bash
# 用目标补丁版本的 kubeadm 生成清单（本机没有 kubeadm 时用版本档兜底标签，上线前须复核）
./tools/gen-image-manifest.sh --k8s v1.36.6 --output bundle/images/v1.36.6/MANIFEST
./tools/check-bundle.sh --os rocky-9 --k8s v1.36.6 --offline
```

物料查找顺序见 `lib/profile.sh` 的 `build_search_dirs()`，路径越靠前优先级越高，最终都会回退到 `/tmp`（兼容参考脚本把物料直接放 `/tmp`）。
也可用 `DEPENDENCY_ZIP_URL` 让脚本自动下载并解压依赖 zip 到 `deps/<OS档>/`。

### 2.5 ⚠️ 一个必须知道的坑：`OFFLINE_MODE=auto`

`auto` 的判定规则是「`BUNDLE_DIR` 下存在 `images/` 或 `deps/` 目录即视为离线」。
**仓库本身就带 `bundle/images/`（内含 `MANIFEST.example`）**，所以默认 `auto` 大概率被判成离线（实测输出 `安装模式 yes`）。

因此：

| 目标 | 正确做法 |
|---|---|
| 离线安装 | `--offline`（或 `OFFLINE_MODE="yes"`）显式指定，并先跑 `check-bundle.sh` |
| **在线安装** | **必须显式 `--online`**，否则脚本会去找离线包并报「未找到 *.rpm / *.deb」 |
| 自定义物料目录 | `--bundle-dir /path/to/bundle` + `--offline` |

---

## 3. 配置说明

### 3.1 建立本机配置

```bash
cp config/cluster.env config/local.env
vi config/local.env
```

`config/local.env`、`config/worker.env` 等已在 `.gitignore` 中，不会入库。
所有变量也可用同名**环境变量**或**命令行参数**覆盖；非交互环境（CI、批量下发）务必加 `--yes`。

### 3.2 变量速查

| 分组 | 变量 | 默认 | 说明 |
|---|---|---|---|
| 节点 | `HOST_NAME` | 空 | 留空保持原主机名 |
| 节点 | `NODE_IP` | 自动探测 | 默认路由网卡地址；多网卡务必显式指定 |
| 节点 | `MASTER_IP` | 空 | **Master 必填**；Worker 用于写 `/etc/hosts`，可从 `--join-cmd` 推断 |
| 节点 | `CONTROL_PLANE_ENDPOINT` | `${MASTER_IP}:6443` | 高可用填 `LB:PORT` |
| 节点 | `JOIN_CMD` | 空 | Worker 的 join 命令；留空则装好基础环境但不 join |
| 网络 | `POD_NETWORK_CIDR` / `SERVICE_CIDR` / `DNS_DOMAIN` | `10.244.0.0/16` / `10.96.0.0/12` / `cluster.local` | 需与 CNI 清单一致 |
| 网络 | `IMAGE_REPO` | `registry.aliyuncs.com/google_containers` | 离线镜像包前缀；在线可改 `registry.k8s.io` |
| 版本 | `OS_PROFILE` | `auto` | 自动读 `/etc/os-release`；未识别时用 `--os` 指定 |
| 版本 | `K8S_PROFILE` | `v1.28.5` | 存量复现默认档；新建集群改用 `--k8s v1.36.6` |
| 版本 | `K8S_ACTIVE_MINORS` | `1.35 1.36 1.37` | 仅用于 EOL 告警，随上游发布周期手工更新 |
| 安装源 | `OFFLINE_MODE` | `auto` | 见 2.5，建议显式 `yes` / `no` |
| 安装源 | `BUNDLE_DIR` | `<仓库>/bundle` | 离线物料根目录 |
| 安装源 | `K8S_REPO_MIRROR` | `aliyun` | `aliyun` \| `official`（pkgs.k8s.io） |
| 安装源 | `DEPENDENCY_ZIP_URL` | 空 | 参考脚本的依赖 zip 地址 |
| 系统 | `SET_HOSTNAME` / `SET_HOSTS` / `DISABLE_FIREWALL` / `DISABLE_SELINUX` / `DISABLE_SWAP` / `CONFIG_SYSCTL` / `LOAD_KERNEL_MODULES` | `1` | 按需置 `0` 跳过；生产建议防火墙改白名单 |
| 运行时 | `CONTAINERD_ROOT` | `/var/lib/containerd` | 参考脚本用 `/usr/lib/containerd` |
| 运行时 | `CONTAINERD_VERSION` | 空 | 留空由版本档决定；在线实际版本由软件源决定 |
| 运行时 | `CGROUP_DRIVER` | `systemd` | cgroup v2 主机必须 systemd |
| 运行时 | `KUBELET_EXTRA_ARGS` / `KUBEADM_INIT_EXTRA_ARGS` / `KUBEADM_JOIN_EXTRA_ARGS` | 空 | 透传额外参数 |
| 组件 | `CALICO_YAML` | `calico.yaml` | 换 Cilium 时指向它的清单文件 |
| 组件 | `ADDON_YAMLS` | `components.yaml namespace.yaml metallb.yaml layer2-config.yaml` | 空格分隔，逐个 `kubectl apply` |
| 组件 | `CALICO_YAML_URL` | 空 | 仅在线模式下生效 |
| 组件 | `HELM_TARBALL` | 空 | 留空自动查找 `helm-*-linux-<arch>.tar.gz` |
| 行为 | `SKIP_IMAGES` / `SKIP_ADDONS` / `SKIP_SYSTEM` | `0` | 对应 `--skip-*` |
| 行为 | `WAIT_READY_SECONDS` | `0` | >0 时 Master 安装后等待节点 Ready |
| 行为 | `FORCE_RESET` / `PURGE_IMAGES` | `0` | **危险开关**，默认关闭 |
| 行为 | `PULL_IMAGES_ONLINE` | `0` | 在线时提前 `kubeadm config images pull` |
| 行为 | `KUBELET_NODE_IP` | `0` | 给 kubelet 追加 `--node-ip=<NODE_IP>` |
| 行为 | `PREFLIGHT_IGNORE` | `Swap,FileContent--proc-sys-net-bridge-bridge-nf-call-iptables` | 留空则严格预检 |
| 行为 | `ASSUME_YES` | `0` | 对应 `--yes` |

---

## 4. 标准流程 A：离线安装（存量复现 `kylin-v10 + v1.28.5`）

以下命令都在**仓库根目录**执行；Master 与 Worker 各准备一份配置（IP 不同）。

```bash
# Step 0 · 配置
cp config/cluster.env config/local.env
vi config/local.env     # HOST_NAME / NODE_IP / MASTER_IP / POD_NETWORK_CIDR

# Step 1 · 只读预检（可先分发到所有节点）
sudo -E ./scripts/precheck.sh --config config/local.env --os kylin-v10 --k8s v1.28.5 --offline

# Step 2 · 物料自检
./tools/check-bundle.sh --os kylin-v10 --k8s v1.28.5 --offline

# Step 3 · 预览安装计划（不做任何变更）
sudo -E ./matrix/kylin-v10/k8s-v1.28.5/install-master.sh --config config/local.env --check

# Step 4 · 正式安装 Master
sudo -E ./matrix/kylin-v10/k8s-v1.28.5/install-master.sh --config config/local.env --yes
```

核对 Step 3 输出里的：Linux / K8s 档、包管理（`yum / rpm / el7`）、安装模式 `yes`、Pod 网段、镜像仓库、containerd 与 Calico 版本。不一致先停。

```bash
# Step 5 · 取 join 命令（脚本结束会自动打印并存到 /etc/kubernetes/join-command.txt，权限 600）
sudo kubeadm token create --print-join-command --ttl 0

# Step 6 · 安装 Worker（在 Worker 节点上，用对应组合入口）
cp config/cluster.env config/worker.env      # 填本节点 NODE_IP、HOST_NAME、MASTER_IP
sudo -E ./matrix/kylin-v10/k8s-v1.28.5/install-worker.sh --config config/worker.env \
     --join-cmd "kubeadm join <MASTER_IP>:6443 --token xxx --discovery-token-ca-cert-hash sha256:yyy" --yes

# Step 7 · 回 Master 验收
kubectl get nodes -o wide
kubectl get pods -A
```

> Worker 若不传 `--join-cmd`（或不设 `JOIN_CMD`），脚本会把基础环境装好、**不加入集群**并返回成功，日志会提示手工执行 join。这是正常行为，不是失败。

---

## 5. 标准流程 B：在线安装（新建集群 `rocky-9 + v1.36.6`）

```bash
cp config/cluster.env config/local.env         # 建议把 K8S_PROFILE 改为 v1.36.6
sudo -E ./scripts/precheck.sh --config config/local.env --os rocky-9 --k8s v1.36.6 --online
sudo -E ./matrix/rocky-9/k8s-v1.36.6/install-master.sh --config config/local.env --online --check
sudo -E ./matrix/rocky-9/k8s-v1.36.6/install-master.sh --config config/local.env --online --yes
```

注意三点：

1. **`--online` 不能省**（见 2.5）。
2. 在线模式下 Calico 清单不会自动下载，除非在 `cluster.env` 里设置 `CALICO_YAML_URL`；否则会打印「未找到 calico.yaml，跳过网络插件部署」，**Pod 网络将不可用**。建议离线准备 `calico.yaml` 放到 `bundle/yaml/`。
3. 在线装到的 containerd 版本由软件源 `containerd.io` 决定，1.35+ 档位建议 2.x；装完按 [实机验证清单](pre-deploy-checklist.md) 第 4 节核对 `version = 3` 与 `sandbox_image`。

Worker 同流程 A，把入口换成 `matrix/rocky-9/k8s-v1.36.6/install-worker.sh` 并传 `--online --join-cmd`。

---

## 6. 命令行参数速查

所有 `scripts/install-*.sh`、`matrix/*/*/install-*.sh`、`precheck.sh`、`check-bundle.sh` 共用 `lib/cli.sh`：

| 类别 | 参数 | 说明 |
|---|---|---|
| 版本 | `--os PROFILE` / `--k8s PROFILE` | 版本档名，如 `rocky-9` / `v1.36.6`（`--k8s-version` 为别名） |
| 版本 | `--config FILE` | 用户配置文件，默认 `config/cluster.env` |
| 安装源 | `--offline` / `--online` / `--bundle-dir DIR` | 强制模式 / 指定物料目录 |
| 节点 | `--host` / `--node-ip` / `--master-ip` / `--pod-cidr` / `--image-repo` / `--join-cmd` | 覆盖配置 |
| 流程 | `--check` | 只读预览 |
| 流程 | `--only-addons` | **仅 Master**：只重跑组件部署（Calico + 附加 YAML + Helm） |
| 流程 | `--skip-system` / `--skip-images` / `--skip-addons` | 跳过对应阶段 |
| 流程 | `--force-reset` | 允许覆盖已有 kubeadm 配置（危险） |
| 流程 | `--yes` / `-y` | 非交互确认；**无 TTY 时必须加**，否则报「非交互环境请显式加 --yes 确认」 |
| 帮助 | `-h` / `--help` | 打印用法 |

> 组合入口本质上就是 `exec scripts/install-*.sh --os <档> --k8s <档> "$@"`，所以在组合入口后追加任何上表参数都会透传。

---

## 7. 组合入口与生成器

```bash
# 生成任意组合（8 组已预生成，其余按需生成）
./tools/make-entry.sh ubuntu-22.04 v1.35.10 both
# 只生成 Master
./tools/make-entry.sh debian-12 v1.36.6 master
# 不带参数执行会列出所有可用 OS / K8s 档位
./tools/make-entry.sh
```

生成结果在 `matrix/<OS档>/k8s-<版本>/install-{master,worker}.sh`，生成器会自动 `chmod +x`。
**提交到 Git 时注意**：Windows 下 `core.filemode=false` 会把新脚本记成 `100644`，需 `git update-index --chmod=+x <文件>` 修正，否则 clone 到 Linux 后不能直接执行。

| 场景 | 用哪个入口 |
|---|---|
| 现场分发、不希望实施人员选错版本 | 组合入口（固定档位，最稳妥） |
| 批量下发同一份脚本到异构机器 | 通用入口 + `OS_PROFILE=auto` |
| 临时验证某个未建档组合 | 通用入口 + `--os` / `--k8s` |

---

## 8. 常见场景

### 8.1 多网卡 / IP 探测不准

```bash
sudo -E ./scripts/install-master.sh --k8s v1.36.6 --online \
     --node-ip 10.0.0.10 --host master01 --yes
# 也可在 local.env 设 NODE_IP、KUBELET_NODE_IP=1（给 kubelet 追加 --node-ip）
```

### 8.2 高可用控制面 / LB

在 `local.env` 里设 `CONTROL_PLANE_ENDPOINT="lb.example.com:6443"`，脚本会写入 `kubeadm-init.yaml` 的 `controlPlaneEndpoint` 并生成相应 certSANs。
注意：若只用 `--master-ip` 覆盖，脚本只会在控制面地址仍为默认值时跟随更新；显式配置的 LB 地址会被保留。

### 8.3 自定义 Pod 网段

设 `POD_NETWORK_CIDR` 后，脚本会生成一份 `/tmp/k8s-calico-<K8S版本>.yaml` 工作副本，把 Calico 清单里的 `192.168.0.0/16` 替换掉并解开注释的 `CALICO_IPV4POOL_CIDR`，**不改动离线原件**。
换成 Cilium 时网段改写逻辑不识别，需清单自带正确网段。

### 8.4 只重部署组件（不重装节点）

```bash
sudo -E ./scripts/install-master.sh --config config/local.env --only-addons --yes
```

适合：补齐 `calico.yaml`、换 `ADDON_YAMLS`、升级 metrics-server / MetalLB 清单。Worker 不支持该参数（会直接报错）。

### 8.5 混合 OS 集群

Master 用 `rocky-9`，Worker 用 `ubuntu-22.04` 时，两个节点分别用**各自的 OS 档**（`--os` 或自动识别），但 `K8S_PROFILE` 必须一致，且 `deps/` 要分别准备 el9 RPM 与 deb 包。

### 8.6 把 CNI 换成 Cilium

把 Cilium 清单命名为 `calico.yaml` 放进 `bundle/yaml/`（或设 `CALICO_YAML` 指向它），设 `CALICO_YAML_URL=""`，确认清单里 Pod 网段与 `POD_NETWORK_CIDR` 一致；`CALICO_VERSION` 语义改为 Cilium 版本仅影响计划显示。详见兼容矩阵第 5 节。

### 8.7 退役组件 / 替代

`ADDON_YAMLS` 默认已移除 Ingress NGINX 与 Kubernetes Dashboard。存量清单若仍被列入，脚本会打印告警但仍会 `kubectl apply`。
替换组件 = 把新清单放进 `bundle/yaml/` + 改 `ADDON_YAMLS`，脚本无需改动。MetalLB ≥ 0.16 用 CRD（`IPAddressPool` / `L2Advertisement`），旧的 ConfigMap 写法要换掉。

### 8.8 重装 / 二次执行

系统初始化幂等；同一 tar 包在一次运行内不会重复导入，镜像已存在时跳过补标签；`kubeadm` 检测到已有 `/etc/kubernetes/*.conf` 会报错退出。
确需重装：先 `scripts/reset-node.sh`（见第 12 节），或加 `--force-reset`（会执行 `kubeadm reset -f`，需确认）。

### 8.9 新增一个版本档

见 [README](../README.md)「新增一个 K8s / Linux 版本」：复制档位文件 → 修正兜底标签 → 更新 `K8S_ACTIVE_MINORS` → 生成 MANIFEST → 生成组合入口 → `precheck` 验证。
**版本档里的补丁号是建档时的示例值**，务必与实际离线包 / 软件源一致。

---

## 9. 镜像与组件管理

- `MANIFEST` 格式：`<tar包文件名> <主镜像名> [额外标签...]`，`#` 开头为注释；文件名相对 MANIFEST 所在目录，也支持绝对路径。
- 导入流程：按 MANIFEST 逐个导入并补标签 → 扫描目录内其余 `*.tar.gz` → 依据 `kubeadm config images list --kubernetes-version` 自动补齐 `registry.k8s.io` 别名。
- 没有 MANIFEST 也能装（目录扫描 + 自动别名），但 Calico 等组件的额外标签建议写进清单。
- `pause` 镜像标签由 `kubeadm config images list` 动态解析并写入 containerd 的 `sandbox_image`，**不要手工写死 3.9**。
- `ADDON_YAMLS` 里的文件按 `bundle/yaml/` → `bundle/` → `/tmp` 顺序查找，找不到就跳过（不会报错中断）。

---

## 10. 验收

```bash
kubectl get nodes -o wide                       # 所有节点 Ready
kubectl get pods -A -o wide                     # kube-system 全 Running
kubectl -n kube-system get cm kubeadm-config -o yaml
sudo kubeadm config images list --kubernetes-version=v1.36.6
grep -E '^version|sandbox_image|SystemdCgroup' /etc/containerd/config.toml
kubectl top nodes                               # metrics-server
```

详细的安装后核对项、跨节点网络测试、风险表与留痕模板见 [实机验证清单](pre-deploy-checklist.md) 第 4~9 节。
**本仓库脚本目前只做过静态检查与 mock 验证，尚未在真实 Linux 主机跑通完整安装**，生产上线前请按该清单完整走一遍。

---

## 11. 故障排查

| 现象 / 报错 | 原因 | 处理 |
|---|---|---|
| `^M: bad interpreter` / 语法怪错 | 脚本是 CRLF | `sed -i 's/\r$//' <file>` 或 `dos2unix`；仓库 `.gitattributes` 已锁 LF，尽量用 `git clone` |
| `Permission denied` | 入口脚本没有执行位 | `chmod +x`；从 Git 来的检查 `git ls-files -s` 是否为 `100755` |
| `请使用 root 用户执行` | 非 root | `sudo -E` 或 `su - root`（`-E` 保留环境变量覆盖） |
| `非交互环境请显式加 --yes 确认` | 无 TTY 且未确认 | 追加 `--yes` |
| `未知 K8s 版本档 'xxx'` | 档位名写错 | `ls config/k8s/` 查看，文件名去掉 `.env` |
| `未识别的发行版 ... 请用 --os 指定` | `/etc/os-release` 的 ID 不在映射表 | 用 `--os` 显式指定最接近的档位，见 `lib/detect_os.sh` |
| `OFFLINE_MODE=auto` 却去找离线包 | 仓库自带 `bundle/images/`，auto 判成离线 | 在线安装显式 `--online` |
| `离线目录未找到 *.rpm / *.deb` | 物料缺失或 `dist tag` 不匹配 | 按 `bundle/deps/<OS档>/` 放对应 el7/el8/el9/deb 包；`check-bundle.sh` 核对 |
| `未找到 ctr（containerd 客户端）` | containerd 未装好 | 检查第 2 阶段日志与 `journalctl -u containerd -n 100` |
| `containerd X 低于 ... 最低版本` | 装到了旧版 containerd | 换离线包或软件源；1.35+ 建议 2.x |
| `containerd 配置中未找到 sandbox_image` | 2.x 配置结构不同 | 检查 `/etc/containerd/config.toml` 是否 `version = 3`，`sandbox_image` 在 `io.containerd.cri.v1.images` 下 |
| `本机已存在 /etc/kubernetes/*.conf` | 已有集群 | `scripts/reset-node.sh` 或 `--force-reset`（危险） |
| `kubeadm init 失败` | 预检 / 镜像 / 端口 / cgroup | 看上方输出与 `journalctl -u kubelet -n 100`；核对 `PREFLIGHT_IGNORE` 是否掩盖了真问题 |
| `kubeadm join 失败，请检查 token 是否过期、6443 端口是否可达` | token 过期或网络不通 | Master 重新 `kubeadm token create --print-join-command --ttl 0`；检查防火墙 / LB |
| `K8s >= 1.37 已移除 kubeadm v1beta3` | 旧档位被改到 1.37+ | 把版本档的 `KUBEADM_CONFIG_API` 改为 `kubeadm.k8s.io/v1beta4` |
| `Ubuntu 24.04 不支持 K8s ...` | 组合不兼容 | 选 ≥ 1.28 的档位 |
| `未找到 calico.yaml，跳过网络插件部署` | 缺 CNI 清单 | 放清单到 `bundle/yaml/`，再用 `--only-addons` 重跑；在线模式可设 `CALICO_YAML_URL` |
| 节点 `NotReady` / CoreDNS 起不来 | CNI 未部署或网段不一致 | 核对 `POD_NETWORK_CIDR`、Calico Pod、跨节点 UDP 8472 / BGP 179 |
| `K8s x.y.z 已不在上游活跃维护分支` | 选了 EOL 档 | 仅提醒不拦截；新建集群改用 1.35 / 1.36 / 1.37 |

日志前缀：`[INFO]` / `[WARN]` / `[ERROR]` / `[STEP]`，阶段标题形如 `========== [3/7] ... ==========`，定位故障时先看停在第几阶段。

---

## 12. 卸载与重置

```bash
sudo -E ./scripts/reset-node.sh --os rocky-9 --k8s v1.36.6 --yes
# 追加选项（均不可逆，执行前仔细阅读提示）：
#   --purge-data       删除 /var/lib/etcd、/var/lib/kubelet、/etc/kubernetes
#   --remove-packages  卸载 kubelet / kubeadm / kubectl / cri-tools 等
```

默认动作：`kubeadm reset -f` → 停 kubelet → 删 `/etc/cni/net.d` → 删 `cni0` / `flannel.1` / `cali0` 残留接口。
执行前会打印危险提示并要求确认；`--yes` 会跳过交互确认。
重置前建议单独留存 `/etc/kubernetes`、`/var/lib/etcd`、`/etc/containerd/config.toml` 以及脚本自动生成的 `*.bak.*` 备份。

---

## 13. 安全与交付注意

- **不要提交** `config/local.env`、`config/worker.env`、`/etc/kubernetes/join-command.txt` 或任何含 token 的文件（`.gitignore` 已排除）；join 命令落盘权限 600。
- 默认关闭防火墙，仅便于内网快速交付；生产建议 `DISABLE_FIREWALL=0` 并配置端口白名单。
- `PREFLIGHT_IGNORE` 默认值忽略了 Swap 与 bridge-nf-call-iptables 检查，严格环境可置空让 kubeadm 全量预检。
- 版本档补丁号、etcd / CoreDNS / pause 兜底标签均为建档示例值，上线前用目标补丁版本的 `kubeadm config images list` 复核。
- 1.35+ 与 containerd 2.x、Calico 3.32 与 K8s 1.37 的组合尚未实机认证，见 [兼容矩阵](compatibility-matrix.md) 第 3、5 节。

---

## 附录 A · 目录结构

```
config/cluster.env          通用配置（复制成 local.env 修改）
config/os/*.env             11 个 Linux 版本档
config/k8s/*.env            13 个 K8s 版本档
lib/*.sh                    10 个公共库
scripts/
  install-master.sh         Master 通用入口
  install-worker.sh         Worker 通用入口
  precheck.sh               只读预检
  reset-node.sh             节点重置
matrix/<OS档>/k8s-<版本>/   8 组预生成组合入口（各 master/worker）
tools/
  make-entry.sh             生成组合入口
  gen-image-manifest.sh     生成离线镜像 MANIFEST
  check-bundle.sh           离线物料自检
bundle/                     离线物料（内容不入库）
docs/                       兼容矩阵 / 使用手册 / 实机验证清单
```

## 附录 B · 版本档清单

- **Linux（11）**：`kylin-v10`、`kylin-v10-sp3`、`uos-20`、`centos-7`、`rocky-8`、`rocky-9`、`openeuler-22.03`、`ubuntu-20.04`、`ubuntu-22.04`、`ubuntu-24.04`、`debian-12`
- **K8s（13）**：`v1.24.17` ~ `v1.31.6`（8 个，均 EOL）、`v1.32.13`、`v1.33.13`（存量复现）、`v1.35.10`、`v1.36.6`、`v1.37.2`（上游活跃）
- **预生成组合（8 组）**：`kylin-v10/1.28.5`、`kylin-v10-sp3/1.30.10`、`openeuler-22.03/1.28.5`、`rocky-9/1.31.6`、`rocky-9/1.36.6`、`ubuntu-22.04/1.30.10`、`ubuntu-24.04/1.31.6`、`ubuntu-24.04/1.37.2`

## 附录 C · 相关文档

- [README](../README.md) —— 仓库概览与快速开始
- [兼容矩阵](compatibility-matrix.md) —— 版本选型、生命周期、组件替代方案
- [实机验证清单](pre-deploy-checklist.md) —— 拿到环境后的验证与留痕
- [离线物料说明](../bundle/README.md) —— 目录布局、MANIFEST 格式、从参考脚本迁移
