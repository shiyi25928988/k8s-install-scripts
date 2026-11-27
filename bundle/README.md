# 离线物料目录说明

本目录内容默认不入库（见根目录 `.gitignore`），按实际环境分发到目标机器。
根目录由 `config/cluster.env` 的 `BUNDLE_DIR` 指定，默认是仓库下的 `bundle/`。

```
bundle/
├── deps/
│   ├── kylin-v10/                 # 该 OS 档的 el7 RPM
│   │   ├── containerd.io-*.el7.x86_64.rpm
│   │   ├── kubelet-1.28.5-0.x86_64.rpm
│   │   ├── kubeadm-1.28.5-0.x86_64.rpm
│   │   ├── kubectl-1.28.5-0.x86_64.rpm
│   │   ├── kubernetes-cni-*.rpm
│   │   ├── cri-tools-*.rpm
│   │   ├── crictl-v1.28.0-linux-amd64.tar.gz
│   │   └── helm-v4.3.2-linux-amd64.tar.gz
│   ├── kylin-v10-sp3/             # el8 RPM
│   ├── rocky-9/                   # el9 RPM（1.35+ 建议放 containerd 2.x 包）
│   └── ubuntu-22.04/              # *.deb
├── images/
│   ├── v1.28.5/                   # 存量复现：Calico 3.25 镜像
│   │   ├── MANIFEST               # 镜像清单（格式见下）
│   │   ├── pause_3_9.tar.gz
│   │   ├── kube-apiserver_v1_28_5.tar.gz
│   │   ├── ...
│   │   ├── cni_v3_25_0.tar.gz
│   │   └── node_v3_25_0.tar.gz
│   ├── v1.36.6/                   # 新建集群：pause 3.10.1 / Calico 3.32.2 镜像
│   └── MANIFEST.example           # 参考脚本 v1.28.5 的清单样例
└── yaml/
    ├── calico.yaml                # 建议 3.31.x / 3.32.2；也可换成 Cilium 清单
    ├── components.yaml            # metrics-server 0.9.x
    ├── metallb.yaml                # MetalLB 0.16.x（IPAddressPool / L2Advertisement CRD）
    ├── layer2-config.yaml
    ├── namespace.yaml
    └── ...
```

**已退役的清单不要再放进新建集群的物料**：`deploy.yaml`（Ingress NGINX，2026-03 退役）、
`recommended.yaml` / `dashboard-user.yaml`（Kubernetes Dashboard，2026-01 归档）。
替代方案与迁移步骤见 `docs/compatibility-matrix.md` 第 5 节；脚本检测到这些文件名会打印告警。

## 从参考脚本迁移

原 `install_master.sh` / `install_worker.sh` 把依赖 zip 解压后 `cp` 到 `/tmp`，镜像也放在 `/tmp`。
本仓库有两条兼容路径：

1. **保持 `/tmp` 不变**：脚本的 `resolve_file` 会自动回退到 `/tmp` 查找依赖、镜像、YAML；
   直接运行即可，无需搬文件。
2. **规范化到 bundle**（推荐，便于多版本共存）：

```bash
mkdir -p bundle/deps/kylin-v10 bundle/images/v1.28.5 bundle/yaml
cp /tmp/*.rpm /tmp/crictl-*.tar.gz /tmp/helm-*.tar.gz bundle/deps/kylin-v10/
cp /tmp/*.tar.gz bundle/images/v1.28.5/     # 镜像包
cp /tmp/calico.yaml /tmp/*.yaml bundle/yaml/
./tools/gen-image-manifest.sh --k8s v1.28.5 --output bundle/images/v1.28.5/MANIFEST
./tools/check-bundle.sh --os kylin-v10 --k8s v1.28.5 --offline
```

换到新版本档时把路径里的 `v1.28.5` 换成 `v1.36.6`，并用**目标补丁版本的 kubeadm** 重新生成 MANIFEST：

```bash
./tools/gen-image-manifest.sh --k8s v1.36.6 --output bundle/images/v1.36.6/MANIFEST
./tools/check-bundle.sh --os rocky-9 --k8s v1.36.6 --offline
```

也可以在 `cluster.env` 设置 `DEPENDENCY_ZIP_URL`（例如原脚本的 MinIO 地址），
`lib/packages.sh` 会自动下载 zip、解压并把嵌套目录中的文件摊平到 `deps/<OS档>/`。

## MANIFEST 格式

```
# <tar包文件名>  <主镜像名>  [额外标签...]
pause_3_9.tar.gz  registry.aliyuncs.com/google_containers/pause:3.9  registry.k8s.io/pause:3.9
kube-proxy_v1_28_5.tar.gz  registry.aliyuncs.com/google_containers/kube-proxy:v1.28.5  registry.k8s.io/kube-proxy:v1.28.5
cni_v3_25_0.tar.gz  quay.io/calico/cni:v3.25.0  docker.io/calico/cni:v3.25.0
```

- 一行一个镜像包，`#` 开头为注释；文件名可以是绝对路径，或相对 MANIFEST 所在目录。
- 脚本导入 tar 包后，会把导入得到的镜像**补打**为主镜像名 + 额外标签，
  因此 `docker save` 导出的原始名称与集群 YAML 使用的名称不一致也能正常工作。
- 没有 MANIFEST 时，脚本扫描目录内所有 `*.tar.gz` / `*.tar` 导入，
  再依据 `kubeadm config images list` 自动补齐 `registry.k8s.io` 别名；
  但 Calico 等组件的额外标签建议还是写进 MANIFEST。
- 生成新版本清单：`./tools/gen-image-manifest.sh --k8s v1.36.6 --output bundle/images/v1.36.6/MANIFEST`

## 目录优先级

`lib/profile.sh` 的 `build_search_dirs()` 按以下顺序查找，越靠前优先级越高：

- 依赖包：`deps/<OS档>/<架构>` → `deps/<OS档>` → `deps/<dist-tag>` → `deps` → `bundle` → `/tmp`
- 镜像：`images/<K8S_VERSION>` → `images/<K8S_MINOR>` → `images` → `bundle` → `/tmp`
- YAML：`yaml` → `bundle` → `/tmp`

多架构场景把 amd64 / arm64 的包分别放到 `deps/<OS档>/amd64/`、`.../arm64/` 即可。
