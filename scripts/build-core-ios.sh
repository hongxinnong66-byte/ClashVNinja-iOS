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
FORK="$(mktemp -d)"
trap 'rm -rf "$FORK"' EXIT
curl -fsSL --retry 3 https://codeload.github.com/kimoefox/Clash.Meta/zip/bbeb270e9cf979a2f6dac5e65822f7af9bd9b791 -o "$FORK/core.zip"
echo "53bd12960d858c52e1a0637cd027bfb5aff37e3c169256b9052b42c14593a184  $FORK/core.zip" | shasum -a 256 -c -
mkdir "$FORK/src"
tar -xf "$FORK/core.zip" -C "$FORK/src" --strip-components 1
go mod edit -replace="github.com/metacubex/mihomo=$FORK/src" -replace=google.golang.org/protobuf=github.com/metacubex/protobuf-go@v0.0.0-20260306035419-7ceee0674686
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
