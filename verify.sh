#!/usr/bin/env bash
# 检查 output/ 里的固件：分区、引导文件、内核、设备树、根文件系统
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "${T}"' EXIT
export PATH="${PATH}:/usr/sbin:/sbin"
ok() { echo "  通过：$*"; }
bad() { echo "  失败：$*" >&2; exit 1; }

(cd "${ROOT}/output" && sha256sum -c --quiet sha256sums) && ok "校验和"
# 末尾附有升级用的元数据，gzip 会提示多余内容并返回 2
gzip -dc "${ROOT}"/output/*.img.gz >"${T}/img" 2>/dev/null || [[ $? == 2 ]]

mapfile -t starts < <(sfdisk -d "${T}/img" 2>/dev/null | sed -nE 's/.*start= *([0-9]+),.*/\1/p')
[[ "${#starts[@]}" == 3 ]] || bad "分区数是 ${#starts[@]}，应为 3"
[[ "${starts[0]}" == 32768 ]] || bad "第一个分区从 ${starts[0]} 开始，应为 32768"
ok "3 个分区，起始扇区 ${starts[*]}"

part() { dd if="${T}/img" bs=512 skip="$1" count="$2" status=none; }
cmp -n "$(stat -c %s "${ROOT}/dl/idbloader.img")" <(part 64 4096) "${ROOT}/dl/idbloader.img" || bad "idbloader"
cmp -n "$(stat -c %s "${ROOT}/dl/u-boot.itb")" <(part 16384 8192) "${ROOT}/dl/u-boot.itb" || bad "u-boot.itb"
ok "引导文件的位置和内容"

dd if="${T}/img" of="${T}/boot" bs=512 skip="${starts[0]}" count=$((starts[1] - starts[0])) status=none
for f in kernel.img rockchip0.dtb rockchip1.dtb boot.scr; do
    debugfs -R "dump /${f} ${T}/${f}" "${T}/boot" 2>/dev/null
    [[ -s "${T}/${f}" ]] || bad "启动分区缺少 ${f}"
done
for f in rockchip0 rockchip1; do
    [[ "$(fdtget "${T}/${f}.dtb" / compatible)" == "panther,x2 rockchip,rk3566" ]] || bad "${f}.dtb 不是 X2 的设备树"
    [[ "$(fdtget "${T}/${f}.dtb" /gpu@fde60000 status)" == "okay" ]] || bad "${f}.dtb 没有启用 GPU"
done
[[ "$(fdtget "${T}/rockchip0.dtb" /npu@fde40000 status)" == "disabled" ]] || bad "默认设备树不应启用 NPU"
[[ "$(fdtget "${T}/rockchip1.dtb" /npu@fde40000 status)" == "okay" ]] || bad "NPU 设备树没有启用 NPU"
grep -aq rockchip1.dtb "${T}/boot.scr" || bad "启动脚本不是 X2 的"
grep -aqF 'root=${x2_root}' "${T}/boot.scr" && grep -aqF '/dev/mmcblk${devnum}p2' "${T}/boot.scr" || bad "启动脚本的根分区设置"
for f in rockchip0 rockchip1; do
    [[ "$(fdtget "${T}/${f}.dtb" /aliases mmc0) $(fdtget "${T}/${f}.dtb" /aliases mmc1)" == "/mmc@fe310000 /mmc@fe2b0000" ]] ||
        bad "${f}.dtb 的 mmc 编号与引导程序不一致"
done
[[ "$(dd if="${T}/kernel.img" bs=1 skip=56 count=4 status=none)" == "ARMd" ]] || bad "内核不是 arm64 Image"
ok "内核、设备树、启动脚本"

dd if="${T}/img" of="${T}/root.squashfs" bs=1M iflag=skip_bytes skip=$((starts[1] * 512)) status=none
unsquashfs -q -n -no-xattrs -d "${T}/root" "${T}/root.squashfs" etc lib/apk lib/modules lib/firmware/brcm bin/config_generate >/dev/null 2>&1 || true
. "${ROOT}/output/build.info"
[[ -d "${T}/root/lib/modules/${kernel}" ]] || bad "内核模块目录 ${kernel}"
for p in istoreos-files quickstart luci-app-store luci-app-quickstart luci-theme-argon kmod-brcmfmac kmod-rkgpu-bifrost kmod-rk_vcodec kmod-rga3 kmod-rknpu dockerd; do
    grep -q "^${p} - " "${ROOT}/output/packages.manifest" || bad "缺少 ${p}"
done
! grep -qE '^luci-app-(ota|oled|fan) - ' "${ROOT}/output/packages.manifest" || bad "包含应排除的包"
[[ -f "${T}/root/etc/openwrt_release" ]] || bad "根文件系统"
for e in bin clm_blob txt; do
    cmp -s "${T}/root/lib/firmware/brcm/brcmfmac43430-sdio.panther,x2.${e}" "${ROOT}/dl/wifi.${e}" || bad "WiFi 固件 ${e}"
done
ok "WiFi 固件"
ok "根文件系统：$(sed -nE "s/^DISTRIB_DESCRIPTION='(.*)'/\1/p" "${T}/root/etc/openwrt_release")，$(wc -l <"${ROOT}/output/packages.manifest") 个包"
