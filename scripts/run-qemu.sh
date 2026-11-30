#!/usr/bin/env bash
#
# run-qemu.sh: boot out/mercury-core.img in a graphical QEMU/KVM VM, to
# try the image before writing it to Midra or Romina.
#
#   ./scripts/run-qemu.sh             boot (the first boot seeds snaps and may reboot once)
#   ./scripts/run-qemu.sh --fresh     throw away the VM's changes and start over
#
# The VM works on a copy (out/vm.img), so out/mercury-core.img stays
# clean for flashing. A MINIMAL=1 image is grown to 32G for the VM.

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
img="${root}/out/mercury-core.img"
vm="${root}/out/vm.img"
vars="${root}/out/OVMF_VARS.fd"

[[ -f ${img} ]] || { echo "no ${img}; run image/build-image.sh first" >&2; exit 1; }

if [[ ${1:-} == --fresh ]]; then rm -f "${vm}" "${vars}"; fi

code=""
for c in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd /usr/share/ovmf/OVMF.fd; do
    [[ -f ${c} ]] && { code=${c}; break; }
done
[[ -n ${code} ]] || { echo "install OVMF (sudo apt install ovmf)" >&2; exit 1; }

if [[ ! -f ${vars} ]]; then
    cp "${code/CODE/VARS}" "${vars}" 2>/dev/null || cp /usr/share/OVMF/OVMF_VARS_4M.fd "${vars}"
fi

if [[ ! -f ${vm} ]]; then
    cp --sparse=always "${img}" "${vm}"
    if (( $(stat -c %s "${vm}") < 32 * 1024 * 1024 * 1024 )); then
        qemu-img resize -f raw "${vm}" 32G >/dev/null
    fi
fi

# Commas are part of the qemu arguments, not array separators.
# shellcheck disable=SC2054
if [[ -w /dev/kvm ]]; then
    accel=(-machine q35,accel=kvm -cpu host)
else
    echo "no KVM: falling back to TCG (slow)" >&2
    accel=(-machine q35,accel=tcg -cpu max)
fi

exec qemu-system-x86_64 \
    "${accel[@]}" -smp 4 -m 8192 \
    -display gtk,gl=on -device virtio-vga-gl \
    -drive if=pflash,format=raw,unit=0,readonly=on,file="${code}" \
    -drive if=pflash,format=raw,unit=1,file="${vars}" \
    -drive file="${vm}",format=raw,if=virtio,cache=none \
    -netdev user,id=net0 -device virtio-net-pci,netdev=net0 \
    -device qemu-xhci -device usb-tablet
