FROM ghcr.io/linuxserver/baseimage-kasmvnc:debianbookworm

ARG AGY_DOWNLOAD_URL=""
ARG SKIP_AGY_INSTALL="false"

ENV TITLE="Antigravity 2.0" \
    TZ="Asia/Shanghai" \
    LANG="zh_CN.UTF-8" \
    LC_ALL="zh_CN.UTF-8" \
    DEBIAN_FRONTEND="noninteractive"

# 安装官方 Antigravity 2.0 (Electron) 运行所需的 Linux 基础库、中文字体与原生 Chromium（用于 Google OAuth 登录）
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      dbus-x11 \
      fonts-liberation \
      fonts-noto-cjk \
      fonts-noto-color-emoji \
      git \
      jq \
      libasound2 \
      libatk-bridge2.0-0 \
      libatk1.0-0 \
      libcups2 \
      libdrm2 \
      libgbm1 \
      libgtk-3-0 \
      libnspr4 \
      libnss3 \
      libsecret-1-0 \
      libxcomposite1 \
      libxdamage1 \
      libxfixes3 \
      libxkbcommon0 \
      libxrandr2 \
      libxshmfence1 \
      libxss1 \
      libxtst6 \
      locales \
      openssh-client \
      python3 \
      xdg-utils \
      xterm \
      chromium && \
    sed -i 's/# zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/' /etc/locale.gen && \
    locale-gen zh_CN.UTF-8 && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# 让 Debian 原生 Chromium 在容器内可直接弹出（承接 AGY 的 Google 登录回调，无需魔改官方包）
RUN mkdir -p /etc/chromium.d && \
    printf '%s\n' \
      'export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --no-sandbox --disable-dev-shm-usage --password-store=basic"' \
      'if [ -n "${PROXY_URL:-}" ]; then export CHROMIUM_FLAGS="$CHROMIUM_FLAGS --proxy-server=${PROXY_URL} --proxy-bypass-list=localhost;127.0.0.1;[::1];<-loopback>"; fi' \
      > /etc/chromium.d/99-docker-sandbox

# 复用的官方 AGY 2.0 安装脚本（同时供构建期安装与容器内更新使用）
COPY scripts/install-agy.sh /usr/local/bin/install-agy.sh
RUN chmod +x /usr/local/bin/install-agy.sh

# 拷贝可选本地离线包（如 offline/ 目录中有官方 .tar.gz，可通过构建上下文或手动挂载使用）
# 构建期默认自动下载并原样解压最新官方 AGY 2.0 至 /opt/antigravity（不改动官方包内任何文件）
RUN if [ "$SKIP_AGY_INSTALL" != "true" ]; then \
      AGY_DOWNLOAD_URL="$AGY_DOWNLOAD_URL" /usr/local/bin/install-agy.sh --target /opt/antigravity; \
    else \
      echo "[Dockerfile] SKIP_AGY_INSTALL=true，将在容器首次启动并配置代理后自动下载官方 AGY 2.0"; \
    fi

# 拷贝容器桌面自启与极简启动入口
COPY docker/root/ /
RUN chmod +x /usr/local/bin/launch-agy /defaults/autostart && \
    mkdir -p /workspace && chown 1000:1000 /workspace

WORKDIR /workspace

# 3000: HTTP 可视化窗口（内网测试 / FN Connect / 反向代理）
# 3001: HTTPS 可视化窗口（后续 IPv6 DDNS 或内网加密直连）
EXPOSE 3000 3001
