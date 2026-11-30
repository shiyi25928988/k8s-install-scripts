# 实机验证清单（拿到 Linux 环境后按序执行）

> 本仓库脚本目前只在 Windows / Git Bash 下做过 `bash -n` 静态检查与 mock 验证，
> **未在真实 Linux 主机跑通完整安装**。本清单用于拿到环境后逐项验证与留痕。
> 所有 `--check` / `precheck.sh` 均为只读，正式安装前建议先跑一遍。
> 完整操作流程与参数说明见 [使用手册](user-manual.md)。

## 0. 先记录环境基线

| 项 | 命令 | 实测值 |
|---|---|---|
| 发行版 / 内核 | `cat /etc/os-release; uname -r` | |
| 架构 | `uname -m` | |
| cgroup 版本 | `stat -fc %T /sys/fs/cgroup` | |
| 包管理器 | `command -v dnf yum apt-get` | |
| 目标组合 | OS 档 / K8s 档 | |
| 安装方式 | 离线 / 在线、软件源 | |
| 物料来源 | 离线包构建机与实际补丁版本 | |

## 1. 主机前置检查（人工确认）

```bash
getenforce 2>/dev/null; swapon --show
systemctl is-active firewalld ufw 2>/dev/null
timedatectl; chronyc sources 2>/dev/null || ntpq -p
lsmod | grep -E 'br_netfilter|overlay'
ip route; cat /etc/hosts
cat /sys/class/dmi/id/product_uuid
```

重点：swap 已关、时间同步正常、节点间 `6443 / 10250 / 2379-2380 / VXLAN 8472 或 BGP 179` 可达、
`/etc/hosts` 能解析主机名、各节点 `product_uuid` 与 MAC 不重复、cgroup v2 主机需 K8s >= 1.24。
生产环境建议把 `DISABLE_FIREWALL=0` 改成端口白名单，而不是直接关防火墙。

## 2. 物料与脚本自检

```bash
# 行尾：从 Windows 拷贝过来的脚本不能带 CRLF
grep -rl $'\r' --include='*.sh' --include='*.env' . || echo "LF ok"
# 语法全量检查
for f in $(find . -name '*.sh' -type f); do bash -n "$f" || echo "ERR $f"; done
# 生成目标补丁版本的镜像清单（务必用目标版本的 kubeadm 在联网机上复核标签）
kubeadm config images list --kubernetes-version=v1.36.6
./tools/gen-image-manifest.sh --k8s v1.36.6 --output bundle/images/v1.36.6/MANIFEST
./tools/check-bundle.sh --os rocky-9 --k8s v1.36.6 --offline
```

- **版本档里的补丁号是示例值**：离线 RPM/DEB、镜像包、`MANIFEST` 必须与目标补丁完全一致，
  否则会出现「包装上但镜像拉不到」。`etcd` / `CoreDNS` / `pause` 兜底标签尤其要复核。
- clone 到 Linux 后确认入口脚本可执行位：`git ls-files -s 'matrix/*/*/install-*.sh'` 应为 `100755`。
- 在线模式先确认软件源存在对应 minor：`https://pkgs.k8s.io/core:/stable:/v1.36/rpm/`
  或阿里云镜像 `https://mirrors.aliyun.com/kubernetes-new/core/stable/v1.36/rpm/`。

## 3. 三步走（Master）

```bash
cp config/cluster.env config/local.env     # 填 HOST_NAME / NODE_IP / MASTER_IP
sudo ./scripts/precheck.sh --config config/local.env --os rocky-9 --k8s v1.36.6 --offline
sudo ./matrix/rocky-9/k8s-v1.36.6/install-master.sh --config config/local.env --check
sudo ./matrix/rocky-9/k8s-v1.36.6/install-master.sh --config config/local.env --yes
```

`--check` 输出里逐项核对：OS 档识别、`KUBEADM_CONFIG_API`（1.32+ 必须 `v1beta4`）、
`PAUSE_IMAGE`、`CONTAINERD_VERSION`、镜像仓库前缀、`POD_NETWORK_CIDR`、离线物料搜索路径、
是否命中 EOL 告警。任何一项与预期不符先停，不要直接装。

## 4. Master 安装后验证

```bash
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl -n kube-system get cm kubeadm-config -o yaml
sudo kubeadm config images list --kubernetes-version=v1.36.6
ctr -n k8s.io images ls | grep -E 'pause|etcd|coredns|kube-apiserver'
sudo crictl images
grep -E '^version|sandbox_image|SystemdCgroup' /etc/containerd/config.toml
journalctl -u kubelet -n 100 --no-pager
journalctl -u containerd -n 100 --no-pager
```

必须确认的四个点：

1. `sandbox_image` 与 `kubeadm config images list` 输出的 pause 标签一致；
2. `SystemdCgroup = true`；
3. containerd 2.x 时配置为 `version = 3`，且 `sandbox_image` 落在
   `io.containerd.cri.v1.images` 插件下（1.x 是 `version = 2` + `io.containerd.grpc.v1.cri`）；
4. `/etc/kubernetes/manifests/` 下控制面静态 Pod 全部 Running，kubelet 日志无 CRI / cgroup 报错。

## 5. Worker 加入

```bash
sudo kubeadm token create --print-join-command --ttl 0
sudo ./matrix/rocky-9/k8s-v1.36.6/install-worker.sh --config config/worker.env \
     --join-cmd "kubeadm join <IP>:6443 --token xxx --discovery-token-ca-cert-hash sha256:yyy" --yes
kubectl get nodes -o wide    # 所有节点 Ready
```

`config/worker.env` 由 `cluster.env` 复制并填写本机 `NODE_IP` / `MASTER_IP`；
join 命令含 token，不要提交进仓库（`.gitignore` 已排除 `join-command*`）。

## 6. 网络与组件验证

```bash
kubectl -n kube-system get pods -l k8s-app=calico-node -o wide   # 或 cilium
kubectl get daemonset -A
kubectl top nodes                                             # metrics-server
kubectl run nettest --image=busybox:1.36 --rm -it -- ping <另一节点 Pod IP>
kubectl get ipaddresspool -A 2>/dev/null || true                # MetalLB 0.16 CRD
```

- CNI Pod 全 Ready 后再测跨节点 Pod 互通与 DNS 解析。
- MetalLB 升到 0.16.x 后配置必须改用 CRD（`IPAddressPool` / `L2Advertisement`），
  旧的 `layer2-config.yaml`（ConfigMap 写法）会失效，需替换清单内容。
- **不要再部署** `deploy.yaml`（Ingress NGINX，2026-03 退役）与
  `recommended.yaml` / `dashboard-user.yaml`（Dashboard，2026-01 归档）；
  用 Gateway API 实现 + Headlamp 替代，详见 [compatibility-matrix.md](compatibility-matrix.md) 第 5 节。
- 若只调整组件清单，可用 `--only-addons` 重跑，不必重装节点。

## 7. 重点风险与观察项

| 风险 | 触发条件 | 验证动作 |
|---|---|---|
| 补丁号 / 镜像标签不匹配 | 离线包与版本档不一致 | 用目标 kubeadm 输出重生成 MANIFEST，跑 `check-bundle.sh` |
| kubeadm v1beta3 被移除 | K8s >= 1.37 却用了旧 API | `validate_matrix` 会拦截；确认档位为 `v1beta4` |
| containerd 2.x 配置格式 | 1.35+ 档位 / 在线装到 2.x | 检查 `version = 3` 与 `sandbox_image` 改写是否命中 |
| Calico 3.32 兼容范围 | Ubuntu 24.04 + 1.37.2 | 官方只测到 1.36，建议先验证或换 Cilium 1.20.2 |
| el7 用户态装新版 | kylin-v10 / uos-20 / centos-7 + 1.32+ | 仅告警不拦截，内核 3.10 风险高，不建议生产 |
| EOL 版本 | 1.24 ~ 1.33 档位 | `precheck` 会告警；新建集群用 1.35 / 1.36 / 1.37 |
| 在线源缺版本 | `K8S_REPO_MIRROR` 无对应 minor | `curl -I` 软件源地址确认后切换 aliyun / official |
| 覆盖已有集群 | `/etc/kubernetes/admin.conf` 已存在 | 脚本默认报错退出，需 `--force-reset` 或先重置 |

## 8. 失败回滚

```bash
sudo ./scripts/reset-node.sh --os rocky-9 --k8s v1.36.6 --yes
# 需要彻底清理时追加 --purge-data（删除 /var/lib/etcd、/var/lib/kubelet）或
# --remove-packages（卸载 kubelet/kubeadm/kubectl）；两者均不可逆，执行前先确认。
```

脚本覆盖配置前会自动生成 `*.bak.<时间戳>` 备份；重装前建议单独留存
`/etc/kubernetes`、`/var/lib/etcd`、`/etc/containerd/config.toml`。

## 9. 验证结果留痕

| 日期 | OS 档 + K8s 档 | 离线/在线 | 结果 | 问题与处理 | 结论 |
|---|---|---|---|---|---|
| | | | | | |

建议每个组合至少跑一次「全新机器 → master → worker → 跨节点网络 → 组件」全流程，
把实际补丁版本、镜像标签、containerd 版本回填到对应版本档后再推广。
