#!/bin/bash
# Shared CI/release entry point; can also be run locally with Docker.
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
source "$repo/scripts/release.env"
cd "$repo"
git ls-files -z | perl -0ne '
    chomp;
    die "Sequence/alignment data must not be tracked: $_\n"
        if /\.(?:sam|bam|bai|cram|crai|fa|fasta|fai|fastq|fq)(?:\.(?:gz|bz2|xz))?$/i;
'
command -v docker >/dev/null || { echo 'The release build requires Docker.' >&2; exit 1; }
work=$(mktemp -d /tmp/oxoscope-ci.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
commit=$(git rev-parse HEAD)
export DIST_VERSION=${DIST_VERSION:-dev-${commit:0:7}}
[[ "$DIST_VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.+_-]*$ ]] || exit 1
name="oxoscope-$DIST_VERSION-linux-x86_64"
mkdir -p dist "$work/fixtures" "$work/unpacked"

docker run --rm --platform linux/amd64 \
    --mount "type=bind,src=$repo,dst=/src" \
    --mount "type=bind,src=$work,dst=/work" \
    --workdir /src --env DIST_VERSION --env JOBS=2 \
    "$BUILD_IMAGE" bash scripts/build-release.sh /work/fixtures

(cd dist && sha256sum --check "$name.tar.gz.sha256")
tar -xzf "dist/$name.tar.gz" -C "$work/unpacked"
for runtime in "$BUILD_IMAGE" "$UBUNTU_TEST_IMAGE"; do
    echo "Testing packaged executable in $runtime"
    docker run --rm --platform linux/amd64 --network none --read-only --tmpfs /tmp \
        --mount "type=bind,src=$repo,dst=/src,readonly" \
        --mount "type=bind,src=$work,dst=/work,readonly" \
        "$runtime" sh -c '
            set -eu
            if command -v samtools >/dev/null 2>&1; then exit 1; fi
            if /sbin/ldconfig -p | grep -q "libhts\.so"; then exit 1; fi
            exec sh /src/tests/check-runtime.sh "$1" /work/fixtures
        ' sh "/work/unpacked/$name/oxoscope"
done
echo "Release package and compatibility checks passed: dist/$name.tar.gz"
