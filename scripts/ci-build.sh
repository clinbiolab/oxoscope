#!/bin/bash
# Shared CI/release entry point. Bootstrap tools are installed by the workflow.
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/release.env"
cd "$repo"
git ls-files -z | perl -0ne '
    chomp;
    die "Sequence/alignment data must not be tracked: $_\n"
        if /\.(?:sam|bam|bai|cram|crai|fa|fasta|fai|fastq|fq)(?:\.(?:gz|bz2|xz))?$/i;
'
[[ ${GITHUB_ACTIONS:-} == true ]] || {
    echo 'Run this release build in GitHub Actions.' >&2
    exit 1
}
[[ $(uname -m) == x86_64 ]] || { echo 'Release build requires x86-64.' >&2; exit 1; }
for command in debootstrap sudo unshare; do
    command -v "$command" >/dev/null || { echo "Missing bootstrap tool: $command" >&2; exit 1; }
done
sudo -n true
work=$(mktemp -d /tmp/oxoscope-ci.XXXXXX)
cleanup() {
    local status=$?
    trap - EXIT
    sudo -n rm -rf -- "$work" || exit 1
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
commit=$(git rev-parse HEAD)
export DIST_VERSION=${DIST_VERSION:-dev-${commit:0:7}}
[[ "$DIST_VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.+_-]*$ ]] || exit 1
name="oxoscope-$DIST_VERSION-linux-x86_64"
mkdir -p dist "$work/unpacked"

# Private mount/PID namespaces ensure mounts and child processes cannot outlive
# the command. Cleanup can then remove these roots without crossing live mounts.
bootstrap() {
    local suite=$1 root=$2 mirror=$3 keyring=$4
    sudo -n unshare --mount --pid --fork --kill-child --propagation private \
        debootstrap --arch=amd64 --variant=minbase --include=ca-certificates \
        --keyring="$keyring" --force-check-gpg "$suite" "$root" "$mirror"
}
in_chroot() {
    local root=$1 network=$2
    shift 2
    local options=(--mount --pid --fork --kill-child --propagation private)
    if [[ "$network" == offline ]]; then options+=(--net); fi
    sudo -n unshare "${options[@]}" bash -c '
        set -euo pipefail
        root=$1
        shift
        mount -t proc proc "$root/proc"
        mount --rbind /dev "$root/dev"
        exec chroot "$root" /usr/bin/env -i HOME=/root \
            PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 "$@"
    ' bash "$root" "$@"
}

debian="$work/$DEBIAN_SUITE"
builder="$work/builder"
ubuntu="$work/$UBUNTU_SUITE"
bootstrap "$DEBIAN_SUITE" "$debian" "$DEBIAN_MIRROR" \
    /usr/share/keyrings/debian-archive-keyring.gpg
# Preserve the clean Debian root for runtime tests, before adding build tools.
sudo -n cp -a --reflink=auto "$debian" "$builder"
git clone --no-hardlinks --no-checkout "$repo" "$work/checkout"
git -C "$work/checkout" checkout --detach "$commit"
sudo -n mv "$work/checkout" "$builder/src"
sudo -n cp -L --remove-destination /etc/resolv.conf "$builder/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' | sudo -n tee "$builder/usr/sbin/policy-rc.d" >/dev/null
sudo -n chmod 755 "$builder/usr/sbin/policy-rc.d"
{
    printf 'Bootstrap host: '
    . /etc/os-release
    printf '%s\n' "$PRETTY_NAME"
    debootstrap --version
    dpkg-query -W debootstrap debian-archive-keyring ubuntu-keyring
    printf 'Bootstrap options: --arch=amd64 --variant=minbase --include=ca-certificates --force-check-gpg\n'
    printf 'Debian keyring: /usr/share/keyrings/debian-archive-keyring.gpg\n'
} >"$work/bootstrap-info.txt"
sudo -n mv "$work/bootstrap-info.txt" "$builder/bootstrap-info.txt"

in_chroot "$builder" online DIST_VERSION="$DIST_VERSION" JOBS=2 \
    bash /src/scripts/build-release.sh /fixtures

sudo -n install -m 644 -o "$(id -u)" -g "$(id -g)" \
    "$builder/src/dist/$name.tar.gz" "$builder/src/dist/$name.tar.gz.sha256" dist/
sudo -n mv "$builder/fixtures" "$work/fixtures"
(cd dist && sha256sum --check "$name.tar.gz.sha256")
tar -xzf "dist/$name.tar.gz" -C "$work/unpacked"

bootstrap "$UBUNTU_SUITE" "$ubuntu" "$UBUNTU_MIRROR" \
    /usr/share/keyrings/ubuntu-archive-keyring.gpg
for runtime in "$debian" "$ubuntu"; do
    echo "Testing packaged executable in clean $(basename "$runtime") chroot"
    sudo -n cp -a "$work/unpacked/$name" "$runtime/package"
    sudo -n cp -a "$work/fixtures" "$runtime/fixtures"
    sudo -n install -m 644 tests/check-runtime.sh "$runtime/check-runtime.sh"
    in_chroot "$runtime" offline sh -c '
        set -eu
        if command -v samtools >/dev/null 2>&1; then exit 1; fi
        if /sbin/ldconfig -p | grep -q "libhts\.so"; then exit 1; fi
        exec sh /check-runtime.sh /package/oxoscope /fixtures
    '
done
echo "Release package and compatibility checks passed: dist/$name.tar.gz"
