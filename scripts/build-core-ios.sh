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

echo "==> Fetching verified kimoefox/Clash.Meta commit (Ninja 2.0 Protocol Core)..."
rm -rf "${MIHOMO_SRC}"
mkdir -p "${MIHOMO_SRC}"
TMP_ZIP="$(mktemp -t mihomo-ninja.XXXXXX.zip)"
trap 'rm -f "${TMP_ZIP}"' EXIT

curl -fsSL --retry 3 \
  "https://codeload.github.com/kimoefox/Clash.Meta/zip/bbeb270e9cf979a2f6dac5e65822f7af9bd9b791" \
  -o "${TMP_ZIP}"
tar -xf "${TMP_ZIP}" -C "${MIHOMO_SRC}" --strip-components 1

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
go get -tool golang.org/x/mobile/cmd/gobind@v0.0.0-20261210021432-8278c22f72ca
go mod tidy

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
