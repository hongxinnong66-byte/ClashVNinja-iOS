#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
MIHOMO_SRC="${CORE_DIR}/mihomo-ninja-src"
OUT_FRAMEWORK="${ROOT_DIR}/Frameworks/NinjaCore.xcframework"

echo "==> Preparing Go & gomobile toolchain..."
export CGO_ENABLED=1

go install golang.org/x/mobile/cmd/gomobile@v0.0.0-20261210021432-8278c22f72ca
go install golang.org/x/mobile/cmd/gobind@v0.0.0-20261210021432-8278c22f72ca
export PATH="$(go env GOPATH)/bin:${PATH}"

gomobile init

echo "==> Fetching kimoefox/Clash.Meta (Mihomo + Native Ninja 2.0 Protocol Core)..."
rm -rf "${MIHOMO_SRC}"
git clone --depth 1 --branch v1.19.36-F1 https://github.com/kimoefox/Clash.Meta.git "${MIHOMO_SRC}" \
  || git clone --depth 1 --branch Alpha https://github.com/kimoefox/Clash.Meta.git "${MIHOMO_SRC}"

echo "==> Patching upstream Ninja 2.0 cname prefix deobfuscation bug in obf.go..."
python3 - "${MIHOMO_SRC}/transport/ninja/obf.go" <<'PY'
import sys
path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    src = f.read()
src = src.replace("tag := label[4:7]", "if dash < 3 { return fmt.Errorf(\"bad label format\") }\n\ttag := label[dash-3:dash]")
with open(path, "w", encoding="utf-8") as f:
    f.write(src)
PY

echo "==> Tidying Go module dependencies..."
cd "${CORE_DIR}"
go mod tidy
# Keep bind in the module graph after tidy removes tool-only dependencies.
go get golang.org/x/mobile/bind@v0.0.0-20261210021432-8278c22f72ca
go list -m golang.org/x/mobile

mkdir -p "${ROOT_DIR}/Frameworks"
rm -rf "${OUT_FRAMEWORK}"

echo "==> Compiling NinjaCore.xcframework (iOS arm64 + Native Ninja 2.0 + gVisor user-space TUN)..."
gomobile bind \
  -v \
  -target=ios \
  -iosversion=16.0 \
  -tags="with_gvisor,no_easytier,no_naive" \
  -trimpath \
  -ldflags="-s -w" \
  -o "${OUT_FRAMEWORK}" \
  ./ninjacore

echo "==> Successfully built ${OUT_FRAMEWORK}"
