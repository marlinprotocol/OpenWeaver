#!/usr/bin/env bash
# Builds the release binaries and checks that each one starts.
#
# Expects Ubuntu 20.04 with the packages installed by
# .github/workflows/release.yml (clang 10, cmake 3.16, llvm for llvm-ar,
# lld, libcurl4-openssl-dev). Newer compilers fail on this codebase.
# Usage: tools/release/build.sh <output dir>
# Writes <name>-linux_<arch> binaries and BUILD_INFO-linux_<arch> to the output dir.
set -euo pipefail

out_dir=${1:?usage: build.sh <output dir>}
src_dir=$(cd "$(dirname "$0")/../.." && pwd)
build_dir="$src_dir/build-release"

case "$(uname -m)" in
	x86_64) arch=amd64 ;;
	aarch64) arch=arm64 ;;
	*) echo "unsupported architecture $(uname -m)" >&2; exit 1 ;;
esac

export CC=clang CXX=clang++

mkdir -p "$build_dir" "$out_dir"
cd "$build_dir"
# cmake reports install(EXPORT) errors for the vendored boost but still
# writes the Makefile, so the exit status is not used. A missing Makefile
# is caught below.
cmake "$src_dir" \
	-DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld \
	-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld || true
if [ ! -f Makefile ]; then
	echo "cmake did not generate a Makefile" >&2
	exit 1
fi
make -j"$(nproc)" server eth_relay eth_bridge eth_probe

# build path -> release asset name, as used by marlinctl and its releases manifest
declare -A assets=(
	[beacon/beacon]=beacon
	[relay/eth_relay]=relay_eth
	[multicastsdk/eth_bridge]=bridge_eth
	[multicastsdk/eth_probe]=probe_eth
)

for path in "${!assets[@]}"; do
	name="${assets[$path]}-linux_$arch"
	cp "$path" "$out_dir/$name"
	strip "$out_dir/$name"
done

commit=$(git -C "$src_dir" rev-parse HEAD 2>/dev/null || echo "${GITHUB_SHA:?}")

cd "$out_dir"
for path in "${!assets[@]}"; do
	name="${assets[$path]}-linux_$arch"
	echo "== $name"
	file "$name"
	"./$name" --help
	"./$name" --version
	ldd "$name"
done

{
	echo "commit: $commit"
	echo "arch: linux/$arch"
	echo "os: $(. /etc/os-release && echo "$PRETTY_NAME")"
	echo "compiler: $(clang --version | head -n 1)"
	echo "cmake: $(cmake --version | head -n 1)"
	echo "linker: $(ld.lld --version)"
	echo "glibc: $(ldd --version | head -n 1)"
	echo "targets: server eth_relay eth_bridge eth_probe (Release, LTO)"
	echo "runtime dependencies: glibc >= 2.31, libstdc++6, libcurl4 (OpenSSL flavour)"
} > "BUILD_INFO-linux_$arch"
cat "BUILD_INFO-linux_$arch"
