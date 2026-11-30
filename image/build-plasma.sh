#!/usr/bin/env bash
#
# build-plasma.sh: build MercuryCore's Plasma content snap: Canonical's
# plasma-core26-desktop with image/plasma-packages.txt applied (adds Kate
# and Ark, drops Plasma Welcome and DrKonqi).
#
#   ./image/build-plasma.sh [output.snap]     (default: .work/plasma-core-desktop.snap)
#
# Needs snapcraft and LXD (snapcraft builds inside an LXD container).
# CI runs this in its own job; build-image.sh runs it unless PLASMA_SNAP
# points at a snap you already built.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/.." && pwd)"
out="${1:-${root}/.work/plasma-core-desktop.snap}"
src="${root}/.work/plasma-core-desktop"
PLASMA_URL="https://github.com/chris-bainbridge/plasma-core-desktop"
PLASMA_REF="${PLASMA_REF:-desktop/26}"   # branch or commit

mkdir -p "${root}/.work" "$(dirname "${out}")"
rm -rf "${src}"
git init -q "${src}"
git -C "${src}" fetch -q --depth 1 "${PLASMA_URL}" "${PLASMA_REF}"
git -C "${src}" checkout -q FETCH_HEAD
echo "==> plasma-core-desktop @ $(git -C "${src}" rev-parse --short HEAD)"

python3 "${here}/patch-plasma.py" "${src}/snapcraft.yaml" "${here}/plasma-packages.txt"

(cd "${src}" && ./build-github.sh)
mv "${src}/plasma-core-desktop.snap" "${out}"
echo "==> ${out}"
