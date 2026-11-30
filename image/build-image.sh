#!/usr/bin/env bash
#
# build-image.sh: build the MercuryCore image, one Ubuntu Core 26 KDE
# image for both Midra and Romina.
#
# This is a thin wrapper around Canonical's Ubuntu Core Desktop assembly
# script (canonical/ubuntu-core-desktop, pinned below). It:
#   1. fetches that repo at the pinned commit into .work/,
#   2. fills in image/mercury-core-26-amd64.json (your brand id,
#      timestamp, NVIDIA driver branch),
#   3. finds the account-key assertion for your signing key,
#   4. runs upstream build.sh --desktop kde with the mercury account,
#   5. copies the result to out/mercury-core.img.
#
# Run it on an Ubuntu amd64 host (24.04 or 26.04) with snapd and LXD.
# See README.md, "Build the image".
#
# Environment:
#   SNAP_SIGN_KEY     signing key name           (default: mercury)
#   BRAND_ID          your Snap Store account id (default: from `snapcraft whoami`)
#   MERCURY_USER      login name                 (default: mercury)
#   MERCURY_PASSWORD  login password             (prompted for if unset)
#   NVIDIA            1 = seed the NVIDIA kernel components (default)
#                     0 = leave them out
#   NVIDIA_BRANCH     NVIDIA driver branch in pc-kernel 26 (default: 595)
#   MINIMAL           1 = truncated image for dd/bmaptool onto a real disk
#                     0 = full 20G image you can boot in QEMU (default)
#   UPSTREAM_REV      canonical/ubuntu-core-desktop commit to build with

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/.." && pwd)"
work="${root}/.work"
out="${root}/out"

UPSTREAM_URL="https://github.com/canonical/ubuntu-core-desktop"
# desktop/26 as of 2026-11-27. Bump deliberately: upstream is a
# developer preview and its build.sh changes often.
UPSTREAM_REV="${UPSTREAM_REV:-0ff953b725fdf2e5ec76b2673733481e65dd5603}"

SNAP_SIGN_KEY="${SNAP_SIGN_KEY:-mercury}"
MERCURY_USER="${MERCURY_USER:-mercury}"
NVIDIA="${NVIDIA:-1}"
NVIDIA_BRANCH="${NVIDIA_BRANCH:-595}"
MINIMAL="${MINIMAL:-0}"

die() { echo "build-image: $*" >&2; exit 1; }

for tool in git gh jq snap ubuntu-image unsquashfs mksquashfs fakeroot crudini zstd dpkg-architecture openssl python3; do
    command -v "${tool}" >/dev/null || die "missing '${tool}' (see README.md, Build the image)"
done
# Upstream's build-snaps.sh downloads the Core Desktop snaps from GitHub
# releases with the gh CLI, so it must be logged in (or GH_TOKEN set).
[[ -n ${GH_TOKEN:-} ]] || gh auth status >/dev/null 2>&1 || die "run 'gh auth login' first (or set GH_TOKEN)"
[[ $(dpkg --print-architecture 2>/dev/null || uname -m) =~ ^(amd64|x86_64)$ ]] ||
    die "build on an amd64 host"

# --- 1. Upstream assembly scripts, at a fixed commit ----------------------
upstream="${work}/ubuntu-core-desktop"
if [[ ! -d ${upstream}/.git ]]; then
    git init -q "${upstream}"
    git -C "${upstream}" remote add origin "${UPSTREAM_URL}"
fi
if [[ $(git -C "${upstream}" rev-parse -q --verify HEAD 2>/dev/null) != "${UPSTREAM_REV}" ]]; then
    echo "==> fetching ${UPSTREAM_URL} @ ${UPSTREAM_REV}"
    git -C "${upstream}" fetch -q --depth 1 origin "${UPSTREAM_REV}"
    git -C "${upstream}" checkout -q --detach FETCH_HEAD
fi

# --- 2. The model ----------------------------------------------------------
if [[ -z ${BRAND_ID:-} ]]; then
    command -v snapcraft >/dev/null || die "set BRAND_ID or install snapcraft and run 'snapcraft login'"
    BRAND_ID="$(snapcraft whoami 2>/dev/null | awk '$1 == "id:" {print $2}')"
    [[ -n ${BRAND_ID} ]] || die "could not read your account id; run 'snapcraft login' or set BRAND_ID"
fi

mkdir -p "${work}" "${out}"
model="${work}/mercury-core-26-amd64.json"
sed -e "s/@BRAND_ID@/${BRAND_ID}/g" \
    -e "s/@TIMESTAMP@/$(date -u +%Y-%m-%dT%H:%M:%SZ)/g" \
    -e "s/@NVIDIA_BRANCH@/${NVIDIA_BRANCH}/g" \
    "${here}/mercury-core-26-amd64.json" > "${model}.tmp"
if [[ ${NVIDIA} == 0 ]]; then
    jq '(.snaps[] | select(.name == "pc-kernel")) |= del(.components)' "${model}.tmp" > "${model}"
    rm "${model}.tmp"
else
    mv "${model}.tmp" "${model}"
fi
jq -e . "${model}" >/dev/null || die "generated model is not valid JSON"

# --- 3. Account-key assertion for the signing key -------------------------
account_key="${here}/account-key.assert"
if [[ ! -s ${account_key} ]]; then
    sha="$(snap keys --json | jq -r --arg n "${SNAP_SIGN_KEY}" '.[] | select(.name == $n) | ."sha3-384"')"
    [[ -n ${sha} ]] || die "no signing key named '${SNAP_SIGN_KEY}' (snapcraft create-key ${SNAP_SIGN_KEY} && snapcraft register-key ${SNAP_SIGN_KEY})"
    echo "==> fetching the account-key assertion for '${SNAP_SIGN_KEY}'"
    snap known --remote account-key "public-key-sha3-384=${sha}" > "${account_key}"
    [[ -s ${account_key} ]] || die "the store has no account-key for '${SNAP_SIGN_KEY}'; did you run 'snapcraft register-key'?"
fi

# --- 4. Password -----------------------------------------------------------
if [[ -z ${MERCURY_PASSWORD:-} ]]; then
    [[ -t 0 ]] || die "set MERCURY_PASSWORD (no terminal to ask on)"
    read -rsp "Password for '${MERCURY_USER}' on the image: " MERCURY_PASSWORD; echo
    read -rsp "Again: " again; echo
    [[ ${MERCURY_PASSWORD} == "${again}" ]] || die "passwords differ"
    [[ -n ${MERCURY_PASSWORD} ]] || die "empty password"
fi

# --- 5. Build --------------------------------------------------------------
args=(
    --desktop kde
    --arch amd64
    --model "${model}"
    --model-account-key "${account_key}"
    --user "${MERCURY_USER}"
    --password "${MERCURY_PASSWORD}"
    --ssh-authorized-keys "${here}/authorized_keys"
    --build-dir "${work}/build"
    --no-pkgproxy
)
[[ ${MINIMAL} == 1 ]] && args+=(--minimal)

echo "==> building (upstream build.sh --desktop kde, NVIDIA=${NVIDIA}, branch ${NVIDIA_BRANCH})"
(cd "${upstream}" && SNAP_SIGN_KEY="${SNAP_SIGN_KEY}" ./build.sh "${args[@]}")

cp --sparse=always "${work}/build/pc.img" "${out}/mercury-core.img"
cp "${work}/build/$(basename "${model}" .json).model" "${out}/mercury-core.model" 2>/dev/null || true
echo "==> done: ${out}/mercury-core.img"
echo "    QEMU:  ./scripts/run-qemu.sh"
echo "    disk:  sudo dd if=out/mercury-core.img of=/dev/sdX bs=32M status=progress conv=fsync"
