# VLESS + REALITY Deployer

一键把 `Xray-core + VLESS + REALITY + XTLS Vision` 部署到 Debian 服务器，并生成：

- `Mihomo / Clash.Meta` 可直接导入的 YAML 节点
- `vless://` 分享链接
- `Shadowrocket` 可扫码的 `vless://` 二维码
- `Mihomo` 单节点分享二维码
- 一份部署摘要和可选的回环测试结果

## 功能

- 支持两种模式：
  - 本机模式：直接在目标服务器上运行
  - 远程模式：在你自己的电脑上通过 SSH 部署
- 使用 Xray 官方安装脚本安装稳定版
- 自动生成：
  - 用户 `UUID`
  - REALITY `privateKey / publicKey`
  - `shortId`
- 自动写入 `Xray` 配置并启动 `xray.service`
- 自动把服务进程切换为专用 `xray` 系统用户
- 本地保存客户端配置，默认输出到 `artifacts/<host>/`
- 优先在本地生成二维码图片，不把节点发到第三方在线二维码服务
- 默认执行一次远程回环测试，确认节点不只是“启动成功”，而是真能出站

## 要求

- 本地环境：`bash`、`ssh`
- 如需自动生成二维码图片，建议本地有 `qrencode`，或者 `python3 + pip`
- 远程环境：Debian/Ubuntu 系 Linux，支持 `systemd`
- 远程账户建议使用 `root`

## 快速开始

### 方式 1：直接在服务器上跑

登录到服务器后，直接执行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/varTommy/vless-reality-deployer/main/deploy-vless-reality.sh)
```

如果自动识别公网 IP 不准，手动指定：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/varTommy/vless-reality-deployer/main/deploy-vless-reality.sh) \
  --server-address 你的公网IP
```

这种模式下，不需要 `--host`。

### 方式 2：在本地电脑上远程部署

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
- 默认会尝试生成二维码图片

## 常见用法

```bash
./deploy-vless-reality.sh \
  --host 64.186.234.20 \
  --client-name MyReality \
  --sni www.microsoft.com \
  --dest www.microsoft.com:443
```

如果你直接在服务器里跑，并且想自定义节点名称：

```bash
./deploy-vless-reality.sh --client-name MyReality
```

如果你只想部署、不做回环测试：

```bash
./deploy-vless-reality.sh --host 64.186.234.20 --skip-loopback-test
```

如果你不想在本地生成二维码文件：

```bash
./deploy-vless-reality.sh --host 64.186.234.20 --skip-qr-assets
```

如果节点对外地址和 SSH 地址不同：

```bash
./deploy-vless-reality.sh \
  --host 10.0.0.10 \
  --server-address 64.186.234.20
```

## 输出文件

脚本执行完成后会在 `artifacts/<server-address>/` 生成：

- `mihomo-vless-reality.yaml`
- `vless-reality.txt`
- `shadowrocket-vless.txt`
- `shadowrocket-vless-qr.png`
- `shadowrocket-vless-qr.svg`
- `mihomo-vless-share.txt`
- `mihomo-vless-share-qr.png`
- `mihomo-vless-share-qr.svg`
- `import-guide.txt`
- `deployment-summary.txt`
- `loopback-test.txt`（未使用 `--skip-loopback-test` 时）

## 导入说明

- `Shadowrocket`
  - 最直接的方式是扫描 `shadowrocket-vless-qr.png`
  - 或者手动导入 `shadowrocket-vless.txt` 里的 `vless://` 链接
- `Mihomo / Clash.Meta`
  - 最稳的方式是导入 `mihomo-vless-reality.yaml`
  - 部分客户端也支持扫描 `mihomo-vless-share-qr.png` 导入单节点分享链接

注意：

- `Shadowrocket` 二维码和 `Mihomo` 分享二维码，本质上都是同一个 `vless://` 链接。
- 并不是所有 `Clash` 系客户端都支持扫描单个 `vless://` 节点，所以 `YAML` 仍然是最兼容的导入方式。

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
- 本机模式下，脚本必须以 `root` 运行。
- 如云厂商安全组未放行 `443/tcp`，客户端仍然会连不上。
- 客户端需要使用支持 `REALITY` 的 `Mihomo / Clash.Meta` 内核。
