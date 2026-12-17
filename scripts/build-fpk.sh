#!/usr/bin/env bash
set -euo pipefail

# 公共脚本：校验配置并调用飞牛官方 fnpack 将 fnos-fpk/ 打包为 .fpk（本地与 GitHub Actions 共用）

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FPK_SRC_DIR="$REPO_ROOT/fnos-fpk"
DIST_DIR="$REPO_ROOT/dist"

IMAGE_REF=""
VERSION_OVERRIDE=""
FNPACK_VERSION="${FNPACK_VERSION:-1.2.1}"
FNPACK_BIN="${FNPACK_BIN:-}"
NOSIGN="${FNPACK_NOSIGN:-false}"
STAGING_DIR=""

cleanup() {
  if [[ -n "${STAGING_DIR:-}" && -d "$STAGING_DIR" ]]; then
    rm -rf "$STAGING_DIR"
  fi
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: build-fpk.sh [options]
  --image <repo:tag>   写入 .fpk 中 docker-compose.yaml 的镜像地址
  --version <x.y.z>    覆盖 manifest 中的版本号
  --nosign             传递给 fnpack build --nosign（本地调试可选）
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --image)
      IMAGE_REF="$2"
      shift 2
      ;;
    --version)
      VERSION_OVERRIDE="$2"
      shift 2
      ;;
    --nosign)
      NOSIGN="true"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[build-fpk] Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

resolve_fnpack() {
  if [[ -n "$FNPACK_BIN" && -x "$FNPACK_BIN" ]]; then
    echo "$FNPACK_BIN"
    return 0
  fi
  if command -v fnpack >/dev/null 2>&1; then
    command -v fnpack
    return 0
  fi

  local os_name arch_name
  case "$(uname -s)" in
    Linux) os_name="linux" ;;
    Darwin) os_name="darwin" ;;
    *)
      echo "[build-fpk] 当前系统不支持自动下载 Linux fnpack，请在 Linux/WSL 或 GitHub Actions 中运行。" >&2
      exit 1
      ;;
  esac

  case "$(uname -m)" in
    x86_64|amd64) arch_name="amd64" ;;
    aarch64|arm64) arch_name="arm64" ;;
    *)
      echo "[build-fpk] Unsupported host arch: $(uname -m)" >&2
      exit 1
      ;;
  esac

  local cache_dir="$REPO_ROOT/.cache/fnpack"
  mkdir -p "$cache_dir"
  local bin_path="$cache_dir/fnpack-${FNPACK_VERSION}-${os_name}-${arch_name}"
  if [[ ! -x "$bin_path" ]]; then
    local url="${FNPACK_URL:-https://static2.fnnas.com/fnpack/fnpack-${FNPACK_VERSION}-${os_name}-${arch_name}}"
    echo "[build-fpk] 正在下载飞牛官方打包工具: $url" >&2
    curl -fL -o "$bin_path" "$url"
    chmod +x "$bin_path"
  fi
  echo "$bin_path"
}

validate_json_files() {
  local dir="$1"
  local files=(
    "$dir/config/privilege"
    "$dir/config/resource"
    "$dir/app/ui/config"
    "$dir/wizard/install"
  )
  for f in "${files[@]}"; do
    if command -v node >/dev/null 2>&1; then
      node -e "JSON.parse(require('fs').readFileSync(process.argv[1], 'utf8'))" "$f"
    elif command -v python3 >/dev/null 2>&1; then
      python3 -m json.tool "$f" >/dev/null
    elif command -v jq >/dev/null 2>&1; then
      jq empty "$f"
    fi
  done
}

main() {
  # 若图标尚未生成且存在 node，则自动生成
  if [[ ! -f "$FPK_SRC_DIR/ICON.PNG" || ! -f "$FPK_SRC_DIR/ICON_256.PNG" ]]; then
    if command -v node >/dev/null 2>&1; then
      node "$SCRIPT_DIR/generate-icons.mjs"
    else
      echo "[build-fpk] 缺少 ICON.PNG / ICON_256.PNG，请先运行 node scripts/generate-icons.mjs" >&2
      exit 1
    fi
  fi

  validate_json_files "$FPK_SRC_DIR"

  STAGING_DIR="$(mktemp -d)"

  cp -a "$FPK_SRC_DIR/." "$STAGING_DIR/"
  chmod +x "$STAGING_DIR/cmd/main"

  if [[ -n "$VERSION_OVERRIDE" ]]; then
    VERSION_OVERRIDE="${VERSION_OVERRIDE#v}"
    sed -i.bak -E "s|^version[[:space:]]*=.*|version = ${VERSION_OVERRIDE}|" "$STAGING_DIR/manifest"
    rm -f "$STAGING_DIR/manifest.bak"
  fi

  if [[ -n "$IMAGE_REF" ]]; then
    sed -i.bak -E "s|image:[[:space:]]*.*|image: ${IMAGE_REF}|" "$STAGING_DIR/app/docker/docker-compose.yaml"
    rm -f "$STAGING_DIR/app/docker/docker-compose.yaml.bak"
  fi

  local app_name app_ver
  app_name="$(awk -F'=' '/^appname/{gsub(/[[:space:]]/,"",$2); print $2}' "$STAGING_DIR/manifest")"
  app_ver="$(awk -F'=' '/^version/{gsub(/[[:space:]]/,"",$2); print $2}' "$STAGING_DIR/manifest")"

  local fnpack_exec
  fnpack_exec="$(resolve_fnpack)"

  mkdir -p "$DIST_DIR"
  echo "[build-fpk] 正在打包 ${app_name} v${app_ver} ..."

  local build_args=("build" "--directory" "$STAGING_DIR")
  if [[ "$NOSIGN" == "true" ]]; then
    build_args+=("--nosign")
  fi

  (
    cd "$DIST_DIR"
    "$fnpack_exec" "${build_args[@]}"
  )

  # 统一查找生成的 .fpk 并输出规范路径
  local generated_fpk
  generated_fpk="$(find "$DIST_DIR" "$STAGING_DIR" -maxdepth 2 -type f -name '*.fpk' -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d' ' -f2- || true)"
  if [[ -z "$generated_fpk" ]]; then
    generated_fpk="$(find "$DIST_DIR" "$STAGING_DIR" -maxdepth 2 -type f -name '*.fpk' | head -n 1 || true)"
  fi

  if [[ -z "$generated_fpk" ]]; then
    echo "[build-fpk] 未找到生成的 .fpk 文件！" >&2
    exit 1
  fi

  local target_fpk="$DIST_DIR/${app_name}-${app_ver}.fpk"
  if [[ "$generated_fpk" != "$target_fpk" ]]; then
    mv -f "$generated_fpk" "$target_fpk"
  fi

  echo "[build-fpk] 打包成功: $target_fpk"
}

main
