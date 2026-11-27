#!/bin/bash
# Runs inside the disposable Debian chroot. scripts/ci-build.sh is the entry point.
set -euo pipefail

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/release.env"
fixtures=${1:?usage: build-release.sh TEMPORARY_FIXTURE_DIRECTORY}
cd "$repo"
[[ $(uname -m) == x86_64 ]] || { echo 'Release build requires x86-64.' >&2; exit 1; }
[[ -f /bootstrap-info.txt ]] || { echo 'Run this script through scripts/ci-build.sh.' >&2; exit 1; }
work=$(mktemp -d /tmp/oxoscope-build.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

export DEBIAN_FRONTEND=noninteractive
# Debian 11's security packages have moved off the live mirrors. Keep apt's
# normal signature and metadata checks against the official archive.
cat >/etc/apt/sources.list <<EOF
deb $DEBIAN_MIRROR $DEBIAN_SUITE main
deb $DEBIAN_SECURITY_MIRROR $DEBIAN_SUITE-security main
EOF
apt-get update
apt-get install --yes --no-install-recommends \
    build-essential autoconf automake git ca-certificates pkg-config perl \
    zlib1g-dev libbz2-dev liblzma-dev libdeflate-dev samtools binutils

git config --global --add safe.directory "$repo"
commit=$(git rev-parse HEAD)
version=${DIST_VERSION:-dev-${commit:0:7}}
[[ "$version" =~ ^[0-9A-Za-z][0-9A-Za-z.+_-]*$ ]] || exit 1

hts="$work/htslib"
prefix="$work/install"
git clone --depth 1 --branch "$HTSLIB_TAG" https://github.com/samtools/htslib.git "$hts"
[[ $(git -C "$hts" rev-parse HEAD) == "$HTSLIB_COMMIT" ]] || {
    echo 'HTSlib tag does not match the reviewed commit.' >&2
    exit 1
}
git -C "$hts" submodule update --init --recursive
(
    cd "$hts"
    autoreconf -i
    ./configure --prefix="$prefix" \
        --disable-plugins --disable-libcurl --disable-s3 --disable-gcs \
        --without-external-htscodecs --with-libdeflate \
        CFLAGS='-O2 -g -march=x86-64 -mtune=generic -fstack-protector-strong' \
        CPPFLAGS='-D_FORTIFY_SOURCE=2'
    for feature in HAVE_LIBDEFLATE HAVE_LIBBZ2 HAVE_LIBLZMA; do
        grep -qx "#define $feature 1" config.h
    done
    if grep -Eq '^#define (ENABLE_PLUGINS|HAVE_LIBCURL|ENABLE_S3|ENABLE_GCS) 1$' config.h; then
        echo 'Unexpected plugin/network support in HTSlib.' >&2
        exit 1
    fi
    make -j"${JOBS:-2}"
    make install
)

# The installed metadata also selects this HTSlib for helper compilations.
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
export LD_LIBRARY_PATH="$prefix/lib"
export CFLAGS='-O3 -g -march=x86-64 -mtune=generic -fstack-protector-strong -fPIE'
export CPPFLAGS='-D_FORTIFY_SOURCE=2'
export LDFLAGS='-pie -Wl,-z,relro,-z,now'
make test
make sanitize
ASAN_OPTIONS=detect_leaks=0:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1 \
    sh tests/run.sh ./oxoscope-sanitize

static_libs="$prefix/lib/libhts.a -Wl,-Bstatic -ldeflate -lz -lbz2 -llzma -Wl,-Bdynamic -lm -pthread"
unset LD_LIBRARY_PATH
make test-integration LDLIBS="$static_libs"
if [[ "$version" != dev-* ]]; then
    ./oxoscope --version | grep -Fx "oxoscope v$version"
fi
perl scripts/inspect-binary.pl ./oxoscope

# A separate, ephemeral set for tests in clean runtime chroots (no samtools).
mkdir -p "$fixtures"
sh tests/generate.sh "$fixtures"

name="oxoscope-$version-linux-x86_64"
stage="$work/package/$name"
mkdir -p "$stage/licenses" "$repo/dist"
install -m 755 oxoscope "$stage/oxoscope"
strip --strip-unneeded "$stage/oxoscope"
cp README.md LICENSE "$stage/"
cp "$hts/LICENSE" "$stage/licenses/htslib-LICENSE"
cp "$hts/htscodecs/LICENSE.md" "$stage/licenses/htscodecs-LICENSE.md"
perl scripts/collect-notices.pl "$hts" >"$stage/licenses/htslib-source-notices.txt"
for package in zlib1g-dev libbz2-dev liblzma-dev libdeflate-dev; do
    cp -L "/usr/share/doc/$package/copyright" "$stage/licenses/$package-copyright"
done
{
    printf 'Oxoscope distribution: %s\nOxoscope commit: %s\n' "$version" "$commit"
    printf 'HTSlib tag: %s\nHTSlib commit: %s\n' "$HTSLIB_TAG" "$HTSLIB_COMMIT"
    git -C "$hts" submodule status --recursive
    printf 'Builder: Debian %s amd64 chroot\n' "$DEBIAN_SUITE"
    cat /bootstrap-info.txt
    printf 'Debian package sources:\n'
    cat /etc/apt/sources.list
    printf 'Target: Linux x86-64, GLIBC <= 2.31\n'
    printf 'Static: HTSlib, htscodecs, libdeflate, zlib, bzip2, liblzma\n'
    printf 'Disabled: plugins, libcurl, S3, GCS\n'
    printf 'CFLAGS: %s\nCPPFLAGS: %s\nLDFLAGS: %s\n' "$CFLAGS" "$CPPFLAGS" "$LDFLAGS"
    cc --version
    dpkg-query -W build-essential gcc libc6-dev binutils autoconf automake \
        zlib1g-dev libbz2-dev liblzma-dev libdeflate-dev samtools
} >"$stage/BUILDINFO.txt"
perl scripts/inspect-binary.pl "$stage/oxoscope"
sh tests/check-runtime.sh "$stage/oxoscope" "$fixtures"

# Explicit member list: neither checkout nor generated data is archived.
epoch=$(git show -s --format=%ct HEAD)
tar --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner \
    -czf "$repo/dist/$name.tar.gz" -C "$work/package" \
    "$name/oxoscope" "$name/README.md" "$name/LICENSE" \
    "$name/BUILDINFO.txt" "$name/licenses"
(
    cd "$repo/dist"
    sha256sum "$name.tar.gz" >"$name.tar.gz.sha256"
    sha256sum --check "$name.tar.gz.sha256"
)
git diff --exit-code
git diff --cached --exit-code
