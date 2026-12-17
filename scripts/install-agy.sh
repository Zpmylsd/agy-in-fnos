#!/usr/bin/env bash
set -euo pipefail

# 公共脚本：原样下载并解压官方 Google Antigravity 2.0 Linux .tar.gz（不改动官方包内任何文件）
# 可用于 Docker 构建期预装，也可在容器内运行以更新到最新版本。

TARGET_DIR="/opt/antigravity"
DOWNLOAD_URL="${AGY_DOWNLOAD_URL:-}"
LOCAL_TARBALL=""
ARCH_OVERRIDE=""
TMP_DIR=""

cleanup() {
  if [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: install-agy.sh [options]
  --target <dir>      安装目录（默认: /opt/antigravity）
  --url <url>         指定官方 .tar.gz 下载地址（默认自动解析 antigravity.google 最新版）
  --tarball <file>    使用本地已下载的官方 .tar.gz 离线包
  --arch <x64|arm64>  指定架构（默认自动探测）
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      TARGET_DIR="$2"
      shift 2
      ;;
    --url)
      DOWNLOAD_URL="$2"
      shift 2
      ;;
    --tarball)
      LOCAL_TARBALL="$2"
      shift 2
      ;;
    --arch)
      ARCH_OVERRIDE="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[install-agy] Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

detect_arch() {
  if [[ -n "$ARCH_OVERRIDE" ]]; then
    echo "$ARCH_OVERRIDE"
    return
  fi
  case "$(uname -m)" in
    x86_64|amd64) echo "x64" ;;
    aarch64|arm64) echo "arm64" ;;
    *)
      echo "[install-agy] Unsupported architecture: $(uname -m)" >&2
      exit 1
      ;;
  esac
}

is_trusted_url() {
  local url="$1"
  [[ "$url" =~ ^https://(antigravity\.google|edgedl\.me\.gvt1\.com|redirector\.gvt1\.com|dl\.google\.com|storage\.googleapis\.com)/ ]]
}

discover_official_url() {
  local arch="$1"
  local arch_regex="x64|amd64|x86_64"
  if [[ "$arch" == "arm64" ]]; then
    arch_regex="arm64|aarch64"
  fi

  local urls=""
  local page=""
  for endpoint in "https://antigravity.google/api/releases.json" "https://antigravity.google/download"; do
    if page="$(curl -fsSL --connect-timeout 15 --max-time 45 "$endpoint" 2>/dev/null)"; then
      urls+=$'\n'"$(printf '%s' "$page" | grep -Eo 'https://[^"'\''<>[:space:]]+\.tar\.gz' || true)"
    fi
  done

  urls="$(printf '%s\n' "$urls" | awk 'NF && !seen[$0]++')"
  if [[ -z "$urls" ]]; then
    return 1
  fi

  # 优先匹配官方域名 + 目标架构 + Linux 桌面应用包（排除 -reh 远程服务端与纯 cli）
  local candidate=""
  candidate="$(printf '%s\n' "$urls" \
    | grep -Ei 'linux' \
    | grep -Ei "$arch_regex" \
    | grep -Eiv '(reh|server|cli)' \
    | head -n 1 || true)"

  if [[ -z "$candidate" ]]; then
    candidate="$(printf '%s\n' "$urls" \
      | grep -Ei "$arch_regex" \
      | grep -Eiv '(reh|server|cli)' \
      | head -n 1 || true)"
  fi

  if [[ -n "$candidate" ]] && is_trusted_url "$candidate"; then
    echo "$candidate"
    return 0
  fi
  return 1
}

find_binary_in_dir() {
  local root="$1"
  local bin=""
  for name in "Antigravity" "antigravity"; do
    bin="$(find "$root" -maxdepth 3 -type f -name "$name" -perm -u+x 2>/dev/null | head -n 1 || true)"
    if [[ -n "$bin" ]]; then
      echo "$bin"
      return 0
    fi
  done
  return 1
}

main() {
  local arch
  arch="$(detect_arch)"

  # 若存在离线目录中的安装包，优先使用
  if [[ -z "$LOCAL_TARBALL" && -d "/tmp/agy-offline" ]]; then
    LOCAL_TARBALL="$(find /tmp/agy-offline -maxdepth 1 -type f -name '*.tar.gz' | head -n 1 || true)"
  fi

  TMP_DIR="$(mktemp -d)"

  local archive_path="$TMP_DIR/antigravity.tar.gz"

  if [[ -n "$LOCAL_TARBALL" ]]; then
    echo "[install-agy] 使用本地离线安装包: $LOCAL_TARBALL"
    cp "$LOCAL_TARBALL" "$archive_path"
  else
    if [[ -z "$DOWNLOAD_URL" ]]; then
      echo "[install-agy] 正在从官方页面解析最新 AGY 2.0 Linux (${arch}) 下载地址..."
      if ! DOWNLOAD_URL="$(discover_official_url "$arch")"; then
        cat >&2 <<'EOF'
[install-agy] 自动解析官方下载链接失败。请检查网络/代理连通性，或通过以下任一方式安装：
  1) 指定官方直链: AGY_DOWNLOAD_URL="https://..." 或 --url "https://..."
  2) 使用本地离线包: 将官方 Antigravity Linux .tar.gz 放入 offline/ 目录后重新构建
  3) 若构建环境无代理: 设置 SKIP_AGY_INSTALL=true 构建镜像，容器启动配置代理后会自动下载
EOF
        exit 1
      fi
    fi

    echo "[install-agy] 正在下载官方安装包: $DOWNLOAD_URL"
    curl -fL --retry 3 --connect-timeout 20 -o "$archive_path" "$DOWNLOAD_URL"
  fi

  local extract_dir="$TMP_DIR/extracted"
  mkdir -p "$extract_dir"
  echo "[install-agy] 正在原样解压官方安装包..."
  tar -xzf "$archive_path" -C "$extract_dir"

  # 如果压缩包内只有一个顶层文件夹，直接将该文件夹作为目标目录内容（保持内部所有文件原样不变）
  local source_dir="$extract_dir"
  local top_entries
  top_entries="$(find "$extract_dir" -mindepth 1 -maxdepth 1)"
  if [[ "$(printf '%s\n' "$top_entries" | wc -l)" -eq 1 && -d "$top_entries" ]]; then
    source_dir="$top_entries"
  fi

  local detected_bin=""
  if ! detected_bin="$(find_binary_in_dir "$source_dir")"; then
    echo "[install-agy] 警告：解压完成，但未在常规位置发现可执行文件 Antigravity，请确认压缩包是否为 Linux 桌面版。" >&2
  else
    echo "[install-agy] 检测到官方主程序: ${detected_bin#"$source_dir"/}"
  fi

  mkdir -p "$(dirname "$TARGET_DIR")"
  local backup_dir="${TARGET_DIR}.old.$$"
  if [[ -d "$TARGET_DIR" ]]; then
    mv "$TARGET_DIR" "$backup_dir"
  fi

  if mv "$source_dir" "$TARGET_DIR"; then
    rm -rf "$backup_dir"
    echo "[install-agy] 官方 Antigravity 2.0 已原样安装至: $TARGET_DIR"
  else
    if [[ -d "$backup_dir" ]]; then
      mv "$backup_dir" "$TARGET_DIR"
    fi
    echo "[install-agy] 替换目标目录失败，已回滚原版本。" >&2
    exit 1
  fi
}

main
