#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
OUT_FRAMEWORK="${ROOT_DIR}/Frameworks/NinjaCore.xcframework"

echo "==> Preparing Go & gomobile toolchain..."
export CGO_ENABLED=1

go install golang.org/x/mobile/cmd/gomobile@v0.0.0-20261210021432-8278c22f72ca
go install golang.org/x/mobile/cmd/gobind@v0.0.0-20261210021432-8278c22f72ca
export PATH="$(go env GOPATH)/bin:${PATH}"

gomobile init

echo "==> Resolving Mihomo & gomobile dependencies..."
cd "${CORE_DIR}"
go get github.com/metacubex/mihomo@v1.19.27 || go get github.com/metacubex/mihomo@latest
go mod tidy
go get golang.org/x/mobile/bind@v0.0.0-20261210021432-8278c22f72ca

mkdir -p "${ROOT_DIR}/Frameworks"
rm -rf "${OUT_FRAMEWORK}"

echo "==> Compiling NinjaCore.xcframework (iOS arm64 + gVisor user-space TUN stack)..."
go test ./ninjacore/relay_builder.go ./ninjacore/profile.go ./ninjacore/profile_test.go

gomobile bind \
  -v \
  -target=ios \
  -iosversion=16.0 \
  -tags="with_gvisor" \
  -trimpath \
  -ldflags="-s -w" \
  -o "${OUT_FRAMEWORK}" \
  ./ninjacore

echo "==> Successfully built ${OUT_FRAMEWORK}"
