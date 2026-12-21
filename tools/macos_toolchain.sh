#!/usr/bin/env bash
# The toolchain of the macos e2e job, without Homebrew: release binaries
# pinned by hash, unpacked under PREFIX.
#
# Homebrew no longer builds bottles for Intel macOS, so on macos-15-intel a
# formula whose current version has none, or an outdated dependency it
# upgrades on the way, builds from source: Go and Lima for colima, CMake,
# OpenSSL and Python for LLVM, an hour and more, past the job's timeout
# (#164).
#
#   PREFIX/bin           colima, limactl, docker, ccache
#   PREFIX/share/lima    Lima's guest agent, found next to limactl
#   PREFIX/llvm          clang 20, the last LLVM release with a macOS x86_64
#                        build: the compiler, its headers and libc++'s
#   PREFIX/sodium        static libsodium, for pkg-config
#
# A version bump is a new URL and hash here; the workflow keys its cache on
# this file. Intel only: the arm64 runners keep Homebrew's bottles.
#
# Usage: tools/macos_toolchain.sh PREFIX
set -euo pipefail

if [ $# -ne 1 ]; then
    echo "usage: $0 PREFIX" >&2
    exit 2
fi
prefix=$1

readonly COLIMA_URL=https://github.com/abiosoft/colima/releases/download/v0.10.3/colima-Darwin-x86_64
readonly COLIMA_SHA=3082737fe8a98afda11cba7d9a20b6e56fe80c6153464beda04bec630758770b
readonly LIMA_URL=https://github.com/lima-vm/lima/releases/download/v2.3.1/lima-2.3.1-Darwin-x86_64.tar.gz
readonly LIMA_SHA=56a2c9f6a78267d333ebd48da3e254898dc5dce81eb16757e8908404de909baf
readonly DOCKER_URL=https://download.docker.com/mac/static/stable/x86_64/docker-29.10.2.tgz
readonly DOCKER_SHA=9c6e016313cca6e838e902a8506e3da2aed0ebcbe0f1d40ca483e65e5523a14d
readonly CCACHE_URL=https://github.com/ccache/ccache/releases/download/v4.14.4/ccache-4.14.4-darwin.tar.gz
readonly CCACHE_SHA=de1429cbcd37d761c5b01153aa99f6f7df7b9a6796d0bd6661bea72782954c72
readonly LLVM_URL=https://github.com/llvm/llvm-project/releases/download/llvmorg-20.1.7/LLVM-20.1.7-macOS-X64.tar.xz
readonly LLVM_SHA=ccf82ffe7e136ee49659cb57157856a7963d0950fac3d05aabba0db75bfba26f
readonly SODIUM_URL=https://github.com/jedisct1/libsodium/releases/download/1.0.22-RELEASE/libsodium-1.0.22.tar.gz
readonly SODIUM_SHA=adbdd8f16149e81ac6078a03aca6fc03b592b89ef7b5ed83841c086191be3349

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# fetch URL SHA256: downloads into $work and prints the file's path.
fetch() {
    local file=$work/${1##*/}
    # Inside $(...) errexit is off: each failure exits by hand.
    if ! curl -fsSL --retry 3 -o "$file" "$1"; then
        echo "download failed: $1" >&2
        exit 1
    fi
    if ! echo "$2  $file" | shasum -a 256 -c - >/dev/null; then
        echo "checksum mismatch: $1" >&2
        exit 1
    fi
    echo "$file"
}

mkdir -p "$prefix/bin" "$prefix/llvm" "$prefix/sodium"

file=$(fetch "$COLIMA_URL" "$COLIMA_SHA")
install -m 755 "$file" "$prefix/bin/colima"

# bin/limactl and share/lima/, at the top of the archive.
file=$(fetch "$LIMA_URL" "$LIMA_SHA")
tar -xzf "$file" -C "$prefix" ./bin ./share/lima

file=$(fetch "$DOCKER_URL" "$DOCKER_SHA")
tar -xzf "$file" -C "$prefix/bin" --strip-components 1 docker/docker

file=$(fetch "$CCACHE_URL" "$CCACHE_SHA")
tar -xzf "$file" -C "$prefix/bin" --strip-components 1 "$(basename "$file" .tar.gz)/ccache"

# 1.4 GB packed; what compiling C++ needs of it is a tenth. clang-scan-deps:
# CMake looks for it with C++20 and newer.
file=$(fetch "$LLVM_URL" "$LLVM_SHA")
top=$(basename "$file" .tar.xz)
tar -xJf "$file" -C "$prefix/llvm" --strip-components 1 \
    "$top/bin/clang" "$top/bin/clang++" "$top/bin/clang-20" "$top/bin/clang-scan-deps" \
    "$top/lib/clang" "$top/include/c++"

# Static, as src/crypto/CMakeLists.txt links it.
file=$(fetch "$SODIUM_URL" "$SODIUM_SHA")
tar -xzf "$file" -C "$work"
(
    cd "$work/libsodium-1.0.22"
    ./configure --prefix="$prefix/sodium" --disable-shared --enable-static >/dev/null
    make -j"$(sysctl -n hw.ncpu)" install >/dev/null
)

"$prefix/bin/colima" version | head -1
"$prefix/bin/limactl" --version
"$prefix/bin/docker" --version
"$prefix/bin/ccache" --version | head -1
"$prefix/llvm/bin/clang++" --version | head -1
PKG_CONFIG_PATH=$prefix/sodium/lib/pkgconfig pkg-config --modversion libsodium
