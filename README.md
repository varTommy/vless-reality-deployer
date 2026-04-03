# VLESS + REALITY Deployer

一键把 `Xray-core + VLESS + REALITY + XTLS Vision` 部署到 Debian 服务器，并在本地生成：

- `Mihomo / Clash.Meta` 可直接导入的 YAML 节点
- `vless://` 分享链接
- 一份部署摘要和可选的回环测试结果

## 功能

- 通过 SSH 登录远程服务器执行安装和配置
- 使用 Xray 官方安装脚本安装稳定版
- 自动生成：
  - 用户 `UUID`
  - REALITY `privateKey / publicKey`
  - `shortId`
- 自动写入 `Xray` 配置并启动 `xray.service`
- 自动把服务进程切换为专用 `xray` 系统用户
- 本地保存客户端配置，默认输出到 `artifacts/<host>/`
- 默认执行一次远程回环测试，确认节点不只是“启动成功”，而是真能出站

## 要求

- 本地环境：`bash`、`ssh`
- 远程环境：Debian/Ubuntu 系 Linux，支持 `systemd`
- 远程账户建议使用 `root`

## 快速开始

```bash
chmod +x ./deploy-vless-reality.sh
./deploy-vless-reality.sh --host 64.186.234.20
```

默认值：

- `--user root`
- `--ssh-port 22`
- `--sni www.microsoft.com`
- `--dest www.microsoft.com:443`
- `--client-name QJ-Reality`
- `--output-dir ./artifacts`

## 常见用法

```bash
./deploy-vless-reality.sh \
  --host 64.186.234.20 \
  --client-name MyReality \
  --sni www.microsoft.com \
  --dest www.microsoft.com:443
```

如果你只想部署、不做回环测试：

```bash
./deploy-vless-reality.sh --host 64.186.234.20 --skip-loopback-test
```

如果节点对外地址和 SSH 地址不同：

```bash
./deploy-vless-reality.sh \
  --host 10.0.0.10 \
  --server-address 64.186.234.20
```

## 输出文件

脚本执行完成后会在 `artifacts/<host>/` 生成：

- `mihomo-vless-reality.yaml`
- `vless-reality.txt`
- `deployment-summary.txt`
- `loopback-test.txt`（未使用 `--skip-loopback-test` 时）

## GitHub 推送

初始化仓库并推送到你的 GitHub：

```bash
git init
git add .
git commit -m "Add VLESS REALITY deploy script"
git remote add origin git@github.com:<your-user>/<your-repo>.git
git branch -M main
git push -u origin main
```

## 注意

- 这个脚本会覆盖远程服务器的 `/usr/local/etc/xray/config.json`，但会自动保留一个时间戳备份。
- 如云厂商安全组未放行 `443/tcp`，客户端仍然会连不上。
- 客户端需要使用支持 `REALITY` 的 `Mihomo / Clash.Meta` 内核。
