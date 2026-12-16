#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
out="$here/../../Packages/trzsz-ssh-rootshell/.build"
work="$(mktemp -d "${TMPDIR:-/tmp}/rootshell-tailnets.XXXXXX")"
trap 'rm -rf "$work"' EXIT
git clone -q --depth 1 --branch v0.2.35 https://github.com/kitknox/trzsz-ssh-rootshell.git "$work/bridge"
cd "$work/bridge"
[[ "$(git rev-parse HEAD)" == e6263c3eda406dadc22d04b9497c1c1b8fc04a15 ]]
git apply --unidiff-zero "$here/profiles.patch"

if [[ "${1:-}" == --test ]]; then
    source scripts/tssh-build-common.sh
    export TSSH_BUILD_MODULE_DIR="$PWD" TSSH_GOWORK=off GOWORK=off GOTOOLCHAIN="$TSSH_GO_TOOLCHAIN_VERSION"
    tssh_use_app_tailscale "$PWD/scripts/_app-tailscale/mem_ios.go"
    cp "$here/profiles_test.go" iosbridge/
    go test -mod=mod -tags rootshell_tailscale ./iosbridge
    exit
fi

mkdir -p "$out"
scripts/build-tsshkit-framework.sh --dependency-mode remote --output-dir "$out"
scripts/build-tssh-framework.sh --dependency-mode remote --output-dir "$out"
