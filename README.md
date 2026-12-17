# Antigravity 2.0 (AGY 2.0) for 飞牛 fnOS

将 **Google Antigravity 2.0（Linux 官方原版）** 运行在一个轻量级“迷你 Linux 桌面容器”中，并在外层套一个标准的 **飞牛 fnOS `.fpk` 应用壳子**。

- **零魔改官方包**：容器内仅原样下载并解压官方 `.tar.gz` 到 `/opt/antigravity`，直接运行原版程序。
- **开箱可视化窗口**：基于 `linuxserver/baseimage-kasmvnc:debianbookworm`，在飞牛桌面点击图标即可在浏览器打开图形窗口。
- **内置 OAuth 登录浏览器**：自带 Debian 原生 Chromium，点击登录可正常弹出 Google 登录页并回调到本地。
- **内网测试零门槛**：默认不开启密码弹窗，方便内网直接验证；后续开放公网时可随时开启 Basic Auth 与 HTTPS。

---

## 整体结构（极简两层）

```text
├── Dockerfile                 # 里层：迷你 Linux 桌面容器（KasmVNC + 原生 Chromium + 原版 AGY 2.0）
├── docker-compose.yml         # 独立 Docker Compose 部署入口（支持本地构建或拉取 GHCR 镜像）
├── .env.example               # 环境变量示例
├── scripts/
│   ├── install-agy.sh         # 公共脚本：原样下载/解压官方 AGY 2.0 .tar.gz（构建与更新共用）
│   ├── build-fpk.sh           # 公共脚本：调用飞牛官方 fnpack 将 fnos-fpk/ 打包为 .fpk
│   └── generate-icons.mjs     # 零依赖脚本：生成 64x64 / 256x256 飞牛规范 PNG 图标
├── docker/root/
│   ├── defaults/autostart     # 桌面启动后自动拉起官方 AGY 2.0
│   └── usr/local/bin/launch-agy  # 代理环境注入 + 启动原版 AGY 2.0
├── fnos-fpk/                  # 外层：飞牛 fnOS .fpk 应用壳子
│   ├── manifest               # 应用名称、版本、端口与图标入口声明
│   ├── config/                # privilege & resource（声明 docker-project）
│   ├── wizard/install         # 安装向导（可视化窗口端口 + 可选代理地址）
│   ├── cmd/main               # 飞牛应用启停与状态检查脚本
│   └── app/                   # docker-compose.yaml 与桌面图标入口 app/ui/config
└── .github/workflows/release.yml  # GitHub Actions：自动构建推送镜像到 GHCR 并打包 .fpk
```

---

## 快速上手

### 方式一：通过 GitHub Actions 生成 `.fpk` 并安装到飞牛（推荐）

1. 将本仓库推送到你的 GitHub（确保仓库开启 Actions，并在 Package 设置中允许公开拉取或配置 GHCR 登录）。
2. 在 GitHub 仓库的 **Actions → Build Image and fnOS FPK** 页面触发构建（或推送标签 `git tag v0.1.0 && git push origin v0.1.0`）。
3. 构建完成后，在 Workflow 的 **Artifacts**（或 **Releases**）中下载生成的 `agy-fnos-<版本号>.fpk`。
4. 登录飞牛 fnOS，打开 **应用中心 → 设置 → 手动安装应用**，上传 `.fpk`：
   - **可视化窗口端口 (HTTP)**：默认 `3000`
   - **代理地址（选填）**：若飞牛需要代理访问 Google，填写如 `http://host.docker.internal:7890` 或 `socks5h://192.168.x.x:7891`
5. 安装完成后，直接点击飞牛桌面上的 **Antigravity 2.0** 图标，即可在新标签页打开可视化窗口。

### 方式二：在飞牛 NAS 上直接通过 Docker Compose 本地测试

```bash
cp .env.example .env
# 按需编辑 .env 中的 HTTP_PORT、PROXY_URL 等参数

# 1) 如果构建环境能直连/通过代理访问 Google：
docker compose up -d --build

# 2) 如果构建阶段不想走代理，只想在容器启动后再带代理拉取官方包：
# 在 .env 中设置 SKIP_AGY_INSTALL=true 并填写 PROXY_URL，然后运行：
docker compose up -d --build
```

启动后在局域网浏览器访问：`http://<你的飞牛IP>:3000` 即可直接看到 AGY 2.0 窗口。

> **离线安装包支持**：也可以手动从 `https://antigravity.google/download` 下载官方 Linux x64 `.tar.gz`，执行构建时传入 `--build-arg AGY_DOWNLOAD_URL=<你的内网文件链接>`，或将文件挂载进容器后运行 `/usr/local/bin/install-agy.sh --tarball /path/to/Antigravity.tar.gz --target /config/.local/opt/antigravity`。

---

## 代理配置与 Google 登录说明

- **访问飞牛宿主机上的代理**：容器已内置 `extra_hosts: ["host.docker.internal:host-gateway"]`，如果代理软件运行在飞牛宿主机（且允许局域网/Docker 网段连接），代理地址可直接填写 `http://host.docker.internal:<端口>`；如果代理在旁路由或局域网其他机器，填写 `http://<代理IP>:<端口>` 或 `socks5h://<代理IP>:<端口>`。
- **Google OAuth 登录**：在可视化窗口内点击 AGY 2.0 的登录按钮，容器会自动弹出内置的原生 Chromium 浏览器。由于 `launch-agy` 与 Chromium 配置已强制将 `localhost,127.0.0.1,::1` 纳入 `NO_PROXY` 与 `--proxy-bypass-list`，完成 Google 登录后会自动跳回本地端口并持久保存登录态到 `/config` 目录。

---

## 后续更新 AGY 2.0 版本

无需改动任何代码，任选以下两种方式之一即可更新到最新官方版本：

1. **重新打包发布**：在 GitHub Actions 重新运行工作流，自动拉取最新官方 `.tar.gz` 构建镜像与 `.fpk`。
2. **容器内一键热更新（立即生效且持久化保留）**：
   ```bash
   docker exec -it agy-fnos /usr/local/bin/install-agy.sh --target /config/.local/opt/antigravity
   docker restart agy-fnos
   ```

---

## 后续扩展：开启外网访问（FN Connect / IPv6 DDNS）

内网测试跑通后，如需开放外网访问，建议按以下步骤加固：

1. **开启登录认证（重要）**：在 `docker-compose.yml`（或 `fnos-fpk/app/docker/docker-compose.yaml`）中取消 `CUSTOM_USER` 与 `PASSWORD` 的注释并设置强密码。
2. **FN Connect 访问**：飞牛 FN Connect 要求后端为纯 HTTP 端口，本应用默认 `3000` 端口已原生兼容，登录 FN Connect 域名后直接点击桌面图标即可。
3. **IPv6 DDNS 访问**：
   - 方式 A：取消 `3001:3001` 端口注释，直接通过容器自带 HTTPS 端口访问 `https://<你的DDNS域名>:3001`。
   - 方式 B（推荐）：使用飞牛反代 / Nginx / Caddy 为你的 IPv6 DDNS 域名配置正式 TLS 证书，反代到 `http://127.0.0.1:3000`（注意开启 WebSocket 透传头 `Upgrade` 与 `Connection: upgrade`）。

---

## 本地打包 `.fpk`（Linux / WSL）

```bash
chmod +x scripts/build-fpk.sh
./scripts/build-fpk.sh --image agy-fnos:local --version 0.1.0 --nosign
```

产物会输出到 `dist/agy-fnos-0.1.0.fpk`。
