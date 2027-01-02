#!/bin/sh
# Xcode 构建阶段入口：给本地构建解析出的 MPVKit 打 MoltenVK 画面实时适配补丁。
#
# CI（pr.yaml / release.yaml）在 Resolve Swift Packages 之后已经显式调用过
# patch-moltenvk-resize.py；这里再跑一次会命中已打补丁标记直接跳过（幂等）。
# 补丁脚本本身处理 iphoneos / iphonesimulator / Mac Catalyst 切片。
set -eu

if [ "${KAZUMI_SKIP_MPV_PATCH:-}" = "1" ]; then
  echo "note: [kazumi-mpv] KAZUMI_SKIP_MPV_PATCH=1，跳过 MoltenVK 画面实时适配补丁。"
  exit 0
fi

script_dir="$(cd "$(dirname "$0")" && pwd)"
patch_script="$script_dir/patch-moltenvk-resize.py"
backend_source="$script_dir/context_moltenvk.m.inc"

if [ ! -f "$patch_script" ] || [ ! -f "$backend_source" ]; then
  echo "error: [kazumi-mpv] 缺少 $patch_script 或 $backend_source，无法打 MoltenVK 画面实时适配补丁。" >&2
  exit 1
fi

# Xcode 构建阶段的 PATH 只有系统目录，Homebrew 的 python3 要显式列出来。
python=""
for candidate in \
  "${KAZUMI_PYTHON:-}" \
  "$(command -v python3 2>/dev/null || true)" \
  /opt/homebrew/bin/python3 \
  /usr/local/bin/python3 \
  "$(xcrun --find python3 2>/dev/null || true)" \
  /usr/bin/python3
do
  if [ -n "$candidate" ] && [ -x "$candidate" ] &&
     "$candidate" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
    python="$candidate"
    break
  fi
done
if [ -z "$python" ]; then
  echo "error: [kazumi-mpv] 找不到可用的 Python 3.9+，无法给 MPVKit 打 MoltenVK 画面实时适配补丁。" >&2
  echo "error: 请安装 Xcode Command Line Tools（xcode-select --install）或 Homebrew 的 python3；临时跳过可设置 KAZUMI_SKIP_MPV_PATCH=1。" >&2
  exit 1
fi

# 找已经解析好的 Swift Package 目录（里面要有 Libmpv.xcframework）：
#   * Xcode / 本地 xcodebuild：DerivedData/<Runner-…>/SourcePackages
#   * GitHub Actions：-clonedSourcePackagesDirPath 指向 $RUNNER_TEMP/spm（Catalyst 是 spm-catalyst）
# 也可以用 KAZUMI_SPM_DIR 显式指定。
has_libmpv() {
  [ -n "$1" ] && [ -d "$1" ] || return 1
  case "$1" in
    */Libmpv.xcframework) return 0 ;;
  esac
  for bundle in "$1"/artifacts/*/*/Libmpv.xcframework; do
    [ -d "$bundle" ] && return 0
  done
  return 1
}

packages=""
if [ -n "${KAZUMI_SPM_DIR:-}" ]; then
  if has_libmpv "$KAZUMI_SPM_DIR"; then
    packages="$KAZUMI_SPM_DIR"
  fi
else
  derived_source_packages=""
  if [ -n "${BUILD_DIR:-}" ]; then
    derived_source_packages="$(dirname "$(dirname "$BUILD_DIR")")/SourcePackages"
  fi
  for candidate in \
    "$derived_source_packages" \
    "${RUNNER_TEMP:+$RUNNER_TEMP/spm}" \
    "${RUNNER_TEMP:+$RUNNER_TEMP/spm-catalyst}"
  do
    if has_libmpv "$candidate"; then
      packages="$candidate"
      break
    fi
  done
  if [ -z "$packages" ] && [ -n "${HOME:-}" ]; then
    for candidate in "$HOME"/Library/Developer/Xcode/DerivedData/*/SourcePackages; do
      if has_libmpv "$candidate"; then
        packages="$candidate"
        break
      fi
    done
  fi
fi

if [ -z "$packages" ]; then
  echo "error: [kazumi-mpv] 找不到已解析的 Swift Package 缓存（需要 Libmpv.xcframework）。请先让 Xcode 解析完包依赖，或用 KAZUMI_SPM_DIR 指定 clonedSourcePackagesDirPath；临时跳过可设置 KAZUMI_SKIP_MPV_PATCH=1。" >&2
  exit 1
fi

exec "$python" "$patch_script" "$packages"
