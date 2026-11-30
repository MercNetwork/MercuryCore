#!/usr/bin/env bash
#
# build-image.sh: build the MercuryCore image (Ubuntu Core 26 + KDE Plasma).
#
# A wrapper around Canonical's Ubuntu Core Desktop assembly script
# (canonical/ubuntu-core-desktop, branch desktop/26). It:
#   1. fetches that repo into .work/,
#   2. builds MercuryCore's Plasma snap (image/build-plasma.sh: + Kate, Ark;
#      - Plasma Welcome, DrKonqi) unless PLASMA_SNAP is given,
#   3. picks the model: MercuryCore's (signed with your key) or Canonical's
#      pre-signed dev model (MODEL=upstream, no key needed: for testing),
#   4. runs upstream build.sh --desktop kde,
#   5. copies the result to out/.
#
# GitHub Actions runs this (.github/workflows/build-image.yml). Locally:
# an Ubuntu amd64 host with snapd, LXD, snapcraft, ubuntu-image.
#
# Environment:
#   MODEL             mercury (default) | upstream
#   SNAP_SIGN_KEY     signing key name, MODEL=mercury   (default: mercury)
#   BRAND_ID          your account id, MODEL=mercury    (default: from `snapcraft whoami`)
#   MERCURY_USER      account baked into the image      (default: mercury;
#                     empty = no account, the first-boot wizard creates one)
#   MERCURY_PASSWORD  its password (prompted for if unset and a terminal is attached)
#   AUTHORIZED_KEYS   SSH public keys file              (default: image/authorized_keys)
#   NVIDIA            1 = seed the NVIDIA components (default), 0 = don't. MODEL=mercury only
#   NVIDIA_BRANCH     NVIDIA driver branch in pc-kernel 26 (default: 595)
#   PLASMA_SNAP       a prebuilt plasma-core-desktop.snap (skips step 2)
#   MINIMAL           1 = truncated image for writing to a disk (default 0)
#   IMAGE_SIZE        image size for the full image (default 20G)
#   OUT_NAME          output file name in out/ (default: mercury-core.img)
#   EXTRA_BUILD_ARGS  more upstream build.sh flags (e.g. --autologin)
#   UPSTREAM_REV      canonical/ubuntu-core-desktop branch or commit (default: desktop/26)

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/.." && pwd)"
work="${root}/.work"
out="${root}/out"

UPSTREAM_URL="https://github.com/canonical/ubuntu-core-desktop"
UPSTREAM_REV="${UPSTREAM_REV:-desktop/26}"
MODEL="${MODEL:-mercury}"
SNAP_SIGN_KEY="${SNAP_SIGN_KEY:-mercury}"
MERCURY_USER="${MERCURY_USER-mercury}"
AUTHORIZED_KEYS="${AUTHORIZED_KEYS:-${here}/authorized_keys}"
NVIDIA="${NVIDIA:-1}"
NVIDIA_BRANCH="${NVIDIA_BRANCH:-595}"
MINIMAL="${MINIMAL:-0}"
IMAGE_SIZE="${IMAGE_SIZE:-20G}"
OUT_NAME="${OUT_NAME:-mercury-core.img}"

die() { echo "build-image: $*" >&2; exit 1; }

# upstream build.sh runs from its own directory: make every path absolute
AUTHORIZED_KEYS="$(realpath -m "${AUTHORIZED_KEYS}")"
[[ -n ${PLASMA_SNAP:-} ]] && PLASMA_SNAP="$(realpath -m "${PLASMA_SNAP}")"

for tool in git gh jq snap ubuntu-image unsquashfs mksquashfs fakeroot crudini zstd dpkg-architecture openssl python3; do
    command -v "${tool}" >/dev/null || die "missing '${tool}' (see README.md, Build the image)"
done
# Upstream's build-snaps.sh downloads the Core Desktop snaps from GitHub
# releases with the gh CLI, so it must be logged in (or GH_TOKEN set).
[[ -n ${GH_TOKEN:-} ]] || gh auth status >/dev/null 2>&1 || die "run 'gh auth login' first (or set GH_TOKEN)"
[[ $(dpkg --print-architecture) == amd64 ]] || die "build on an amd64 host"

# --- 1. Upstream assembly scripts -----------------------------------------
upstream="${work}/ubuntu-core-desktop"
mkdir -p "${work}" "${out}"
if [[ ! -d ${upstream}/.git ]]; then
    git init -q "${upstream}"
    git -C "${upstream}" remote add origin "${UPSTREAM_URL}"
fi
git -C "${upstream}" fetch -q --depth 1 origin "${UPSTREAM_REV}"
git -C "${upstream}" checkout -q --force --detach FETCH_HEAD
echo "==> ubuntu-core-desktop @ $(git -C "${upstream}" rev-parse --short HEAD) (${UPSTREAM_REV})"

# --- 2. Plasma snap --------------------------------------------------------
mkdir -p "${upstream}/snaps"
if [[ -n ${PLASMA_SNAP:-} ]]; then
    [[ -f ${PLASMA_SNAP} ]] || die "PLASMA_SNAP=${PLASMA_SNAP} not found"
else
    PLASMA_SNAP="${work}/plasma-core-desktop.snap"
    "${here}/build-plasma.sh" "${PLASMA_SNAP}"
fi
# build-snaps.sh keeps a snap that's already in the cache, so ours wins
# over the stock one from upstream's releases.
cp "${PLASMA_SNAP}" "${upstream}/snaps/plasma-core-desktop.snap"

# --- 3. Model --------------------------------------------------------------
case "${MODEL}" in
upstream)
    model="${upstream}/ci/ubuntu-core-desktop-kde-26-amd64-dangerous.model"
    account_key="${upstream}/ci/account-key.assert"
    [[ -f ${model} && -f ${account_key} ]] || die "upstream no longer ships ${model#"${upstream}/"}"
    echo "==> model: Canonical's pre-signed KDE dev model (test image: no Firefox/Steam/Discord/Tailscale/LXD)"
    ;;
mercury)
    if [[ -z ${BRAND_ID:-} ]]; then
        command -v snapcraft >/dev/null || die "set BRAND_ID, or install snapcraft and run 'snapcraft login'"
        BRAND_ID="$(snapcraft whoami 2>/dev/null | awk '$1 == "id:" {print $2}')"
        [[ -n ${BRAND_ID} ]] || die "could not read your account id; run 'snapcraft login' or set BRAND_ID"
    fi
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

    account_key="${here}/account-key.assert"
    if [[ ! -s ${account_key} ]]; then
        sha="$(snap keys --json | jq -r --arg n "${SNAP_SIGN_KEY}" '.[] | select(.name == $n) | ."sha3-384"')"
        [[ -n ${sha} ]] || die "no signing key named '${SNAP_SIGN_KEY}' (snapcraft create-key ${SNAP_SIGN_KEY} && snapcraft register-key ${SNAP_SIGN_KEY})"
        account_key="${work}/account-key.assert"
        snap known --remote account-key "public-key-sha3-384=${sha}" > "${account_key}"
        [[ -s ${account_key} ]] || die "the store has no account-key for '${SNAP_SIGN_KEY}'; run 'snapcraft register-key ${SNAP_SIGN_KEY}'"
    fi
    echo "==> model: MercuryCore (brand ${BRAND_ID}, NVIDIA=${NVIDIA})"
    ;;
*) die "MODEL must be mercury or upstream" ;;
esac

# --- 4. Build --------------------------------------------------------------
args=(
    --desktop kde
    --arch amd64
    --model "${model}"
    --model-account-key "${account_key}"
    --build-dir "${work}/build"
    --image-size "${IMAGE_SIZE}"
    --no-pkgproxy
)
if [[ -n ${MERCURY_USER} ]]; then
    if [[ -z ${MERCURY_PASSWORD:-} ]]; then
        [[ -t 0 ]] || die "set MERCURY_PASSWORD (no terminal to ask on), or MERCURY_USER= for the first-boot wizard"
        read -rsp "Password for '${MERCURY_USER}' on the image: " MERCURY_PASSWORD; echo
        read -rsp "Again: " again; echo
        [[ ${MERCURY_PASSWORD} == "${again}" && -n ${MERCURY_PASSWORD} ]] || die "passwords differ or are empty"
    fi
    args+=(--user "${MERCURY_USER}" --password "${MERCURY_PASSWORD}")
fi
[[ -s ${AUTHORIZED_KEYS} ]] && args+=(--ssh-authorized-keys "${AUTHORIZED_KEYS}")
[[ ${MINIMAL} == 1 ]] && args+=(--minimal)
# shellcheck disable=SC2206 # word splitting is the point
[[ -n ${EXTRA_BUILD_ARGS:-} ]] && args+=(${EXTRA_BUILD_ARGS})

echo "==> upstream build.sh --desktop kde (model ${MODEL}, user '${MERCURY_USER:-<wizard>}')"
(cd "${upstream}" && SNAP_SIGN_KEY="${SNAP_SIGN_KEY}" ./build.sh "${args[@]}")

mv "${work}/build/pc.img" "${out}/${OUT_NAME}"   # mv: the build dir is recreated each run
echo "==> done: out/${OUT_NAME}"
