#!/usr/bin/env bash
# 用 iStoreOS 官方 ImageBuilder 为 Panther X2 生成固件（squashfs + overlay）
# 用法：./build.sh        需要 x86_64 Linux，不能用 root
set -euo pipefail

BRANCH="25.12"
IB_URL="https://fw0.koolcenter.com/iStoreOS/ib/rk3xxx"
IB_NAME="istoreos-imagebuilder-rockchip-armv8.Linux-x86_64"
MANIFEST="istoreos-rockchip-armv8.manifest"

# 引导文件来自 ophub，固定提交并校验
UBOOT_URL="https://raw.githubusercontent.com/ophub/u-boot/2b5c9f1307ba0dc281edcfbaeff89327e952d0eb/u-boot/rockchip/panther-x2"
IDBLOADER_SHA256="990afd3e1a96094a1b6ef0b32ea55cb9cb2d6de53bd7e368d6c77fea4eddd91e"
UBOOT_SHA256="3a662accda44a1efcb7822972f701dc95ef07a81830f7679440de04d916ab0af"

# WiFi（BCM43430）固件，官方 ImageBuilder 里没有。来自 ophub，固定提交并校验
FIRMWARE_URL="https://raw.githubusercontent.com/ophub/firmware/5f5a4746995dac6d02c59bc7d4d6073dad5ee283/firmware/brcm"
WIFI_BIN_SHA256="93f3c40c94340c29a40714cb04e3e89974870fcae42a844b8a4544750159f40d"
WIFI_CLM_SHA256="306c57725dca3d764aec40ccaf7f397bb7ed841903a5296cdfde0ec85293e7ac"
WIFI_TXT_SHA256="820fc7fb986a263de3b9049e20576dd96793376bab363d1f96c4496bb1253669"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DL="${ROOT}/dl"
WORK="${ROOT}/work"
OUT="${ROOT}/output"
IB="${WORK}/ib"

log() { echo -e "\033[92m==>\033[0m $*"; }
die() { echo -e "\033[91m错误：\033[0m$*" >&2; exit 1; }

verified() { [[ -f "$1" ]] && echo "$2  $1" | sha256sum -c --status; }

# fetch <url> <文件> <sha256>：下载小文件并校验，失败就从头重下
fetch() {
    local host url
    # koolcenter 的文件每次换一个镜像域名，其他地址不受影响
    for host in fw0 fw fw20 fw0 fw fw20; do
        verified "$2" "$3" && return 0
        url="${1/#https:\/\/fw0./https://${host}.}"
        rm -f "$2"
        if ! curl -fL -sS --connect-timeout 20 --max-time 300 -o "$2" "${url}"; then
            echo "下载失败，稍后重试：${url}" >&2
        elif ! verified "$2" "$3"; then
            echo "校验和不符（$(wc -c <"$2") 字节），稍后重试：${url}" >&2
        else
            return 0
        fi
        sleep 5
    done
    die "下载或校验失败：$1"
}

# fetch_part <url> <文件> <起始> <结束>：下载一段并核对大小
fetch_part() {
    local i
    for i in 1 2 3 4 5 6; do
        curl -fL -sS --connect-timeout 20 --speed-limit 20000 --speed-time 30 -r "$3-$4" -o "$2" "$1" &&
            [[ "$(stat -c %s "$2")" == "$(($4 - $3 + 1))" ]] && return 0
        sleep 3
    done
    echo "分段 $3-$4 下载失败：$1" >&2
    return 1
}

export -f fetch_part

# fetch_ib <文件名> <文件> <sha256>：分段并行下载大文件，失败就换镜像域名
fetch_ib() {
    local host url total size start end n parts="$2.parts"
    verified "$2" "$3" && return 0
    for host in fw0 fw fw20 fw0; do
        url="${IB_URL/fw0/${host}}/$1"
        rm -rf "$2" "${parts}" && mkdir -p "${parts}"
        total="$(curl -fL -sS --connect-timeout 20 --max-time 60 -r 0-0 -D - -o /dev/null "${url}" |
            tr -d '\r' | sed -nE 's#^content-range: bytes 0-0/([0-9]+)$#\1#pI' | tail -n 1)" || true
        [[ -n "${total}" ]] || { echo "无法获取文件大小：${url}" >&2; continue; }
        log "从 ${host}.koolcenter.com 下载 $((total / 1048576)) MB"
        # 镜像会中途断开连接，所以分成 32 小段，同时下载 8 段
        size=$(((total + 31) / 32))
        if for ((n = 0; n < 32; n++)); do
            start=$((n * size)) end=$(((n + 1) * size - 1))
            ((end < total)) || end=$((total - 1))
            printf '%s\n' "${url}" "${parts}/$(printf %02d "${n}")" "${start}" "${end}"
        done | xargs -n 4 -P 8 bash -c 'fetch_part "$@"' _; then
            cat "${parts}"/* >"$2" && rm -rf "${parts}"
            verified "$2" "$3" && return 0
            echo "校验和不符：${url}" >&2
        fi
    done
    die "下载失败：$1"
}

sum_of() { awk -v f="$1" '{ sub(/^\*/, "", $2) } $2 == f { print $1 }' "${DL}/sha256sums"; }

read_list() { sed -E 's/[[:space:]]*#.*$//; /^[[:space:]]*$/d' "$1"; }

prepare_ib() {
    log "下载 iStoreOS ImageBuilder"
    mkdir -p "${DL}" "${WORK}" "${OUT}"
    curl -fL -sS --retry 5 -o "${DL}/sha256sums" "${IB_URL}/sha256sums"
    local ib_sum manifest_sum
    ib_sum="$(sum_of "${IB_NAME}.tar.zst")"
    manifest_sum="$(sum_of "${MANIFEST}")"
    [[ -n "${ib_sum}" && -n "${manifest_sum}" ]] || die "sha256sums 里没有需要的文件"
    fetch_ib "${IB_NAME}.tar.zst" "${DL}/${IB_NAME}.tar.zst" "${ib_sum}"
    fetch "${IB_URL}/${MANIFEST}" "${DL}/${MANIFEST}" "${manifest_sum}"

    rm -rf "${IB}" && mkdir -p "${IB}"
    tar -I zstd -xf "${DL}/${IB_NAME}.tar.zst" -C "${IB}" --strip-components=1

    VERSION="$(sed -nE 's/^VERSION_NUMBER:=.*,([0-9.]+)\)$/\1/p' "${IB}/include/version.mk")"
    REVISION="$(sed -nE 's/^REVISION:=(.*)$/\1/p' "${IB}/include/version.mk")"
    [[ "${VERSION}" == "${BRANCH}" || "${VERSION}" == "${BRANCH}."* ]] || die "上游版本是 ${VERSION}，不是 ${BRANCH}"
    KDIR="$(echo "${IB}"/build_dir/target-*/linux-rockchip_armv8)"
    KSRC="$(echo "${KDIR}"/linux-[0-9]*)"
    KVER="${KSRC##*/linux-}"
    [[ -d "${KSRC}" ]] || die "ImageBuilder 里找不到内核目录"
    log "iStoreOS ${VERSION} ${REVISION}，内核 ${KVER}"
}

build_dtb() {
    log "编译设备树"
    # ImageBuilder 带有打过补丁的 dts，只缺 dt-bindings 头文件，从同版本内核取
    local headers="${WORK}/linux-${KVER}"
    if [[ ! -d "${headers}/include/uapi/linux" ]]; then
        rm -rf "${headers}"
        git clone -q --depth 1 --filter=blob:none --sparse -c advice.detachedHead=false \
            -b "v${KVER}" https://github.com/gregkh/linux.git "${headers}"
        git -C "${headers}" sparse-checkout set include/dt-bindings include/uapi/linux
    fi
    local name
    for name in rk3566-panther-x2 rk3566-panther-x2-npu; do
        cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
            -I "${KSRC}/arch/arm64/boot/dts/rockchip" -I "${headers}/include" \
            -I "${IB}/target/linux/rockchip/dts/rk3568" \
            -o "${WORK}/${name}.dts" "${ROOT}/device/${name}.dts"
        dtc -q -I dts -O dtb -o "${KDIR}/image-${name}.dtb" "${WORK}/${name}.dts"
    done
}

build_uboot() {
    log "准备引导文件"
    fetch "${UBOOT_URL}/idbloader.img" "${DL}/idbloader.img" "${IDBLOADER_SHA256}"
    fetch "${UBOOT_URL}/u-boot.itb" "${DL}/u-boot.itb" "${UBOOT_SHA256}"
    # 打包脚本把这个文件写到第 64 扇区；u-boot.itb 必须落在第 16384 扇区
    local bin
    bin="$(echo "${IB}"/staging_dir/target-*/image)/panther-x2-u-boot-rockchip.bin"
    cp "${DL}/idbloader.img" "${bin}"
    dd if="${DL}/u-boot.itb" of="${bin}" bs=512 seek=$((16384 - 64)) conv=notrunc status=none
}

prepare_files() {
    log "准备 WiFi 固件"
    fetch "${FIRMWARE_URL}/brcmfmac43430-sdio.bin" "${DL}/wifi.bin" "${WIFI_BIN_SHA256}"
    fetch "${FIRMWARE_URL}/brcmfmac43430-sdio.clm_blob" "${DL}/wifi.clm_blob" "${WIFI_CLM_SHA256}"
    fetch "${FIRMWARE_URL}/brcmfmac43430-sdio.panther,x2.txt" "${DL}/wifi.txt" "${WIFI_TXT_SHA256}"
    local dir="${WORK}/files/lib/firmware/brcm" ext
    rm -rf "${WORK}/files" && mkdir -p "${dir}"
    for ext in bin clm_blob txt; do
        install -m 0644 "${DL}/wifi.${ext}" "${dir}/brcmfmac43430-sdio.panther,x2.${ext}"
    done
}

register_device() {
    log "登记 Panther X2 设备"
    cat "${ROOT}/device/panther_x2.mk" >>"${IB}/target/linux/rockchip/image/legacy.mk"
    cp "${ROOT}/device/panther-x2.bootscript" "${IB}/target/linux/rockchip/image/legacy/"
    # 插到同子目标的 station-m2（同为 RK3566）之前
    sed -i -e "/^Target-Profile: DEVICE_firefly_station-m2\$/{
        r ${ROOT}/device/panther_x2.targetinfo
        N
    }" "${IB}/.targetinfo"
    # 官方通用内核镜像，各 Legacy 设备共用
    cp "${KDIR}/Image" "${KDIR}/panther_x2-kernel.bin"
}

package_list() {
    # 以官方固件清单为准，去掉不适用于 X2 的包
    # kernel / libc / base-files 由 ImageBuilder 自己固定版本
    local pkg pattern skip
    local -a excludes
    mapfile -t excludes < <(read_list "${ROOT}/packages/exclude.txt")
    while read -r pkg; do
        case "${pkg}" in kernel | libc | base-files) continue ;; esac
        skip=""
        for pattern in "${excludes[@]}"; do
            # shellcheck disable=SC2053
            [[ "${pkg}" == ${pattern} ]] && skip=1 && break
        done
        [[ -n "${skip}" ]] || echo "${pkg}"
    done < <(awk '{ print $1 }' "${DL}/${MANIFEST}")
    echo "-dnsmasq"
    read_list "${ROOT}/packages/extra.txt"
}

build_image() {
    log "打包固件"
    local packages
    packages="$(package_list | tr '\n' ' ')"
    # 官方 IB 是离线的，包都在本地；这个文件必须存在
    touch "${IB}/repositories"
    make -C "${IB}" image PROFILE="panther_x2" PACKAGES="${packages}" FILES="${WORK}/files"

    local image name
    image="$(ls "${IB}"/bin/targets/rockchip/armv8/*panther_x2-squashfs-sysupgrade.img.gz)"
    name="istoreos-${VERSION}-${REVISION}-panther-x2-squashfs-sysupgrade.img.gz"
    rm -f "${OUT}"/*
    cp "${image}" "${OUT}/${name}"
    cp "${IB}"/bin/targets/rockchip/armv8/*.manifest "${OUT}/packages.manifest"
    (cd "${OUT}" && sha256sum "${name}" >sha256sums)
    printf 'version=%s\nrevision=%s\nkernel=%s\n' "${VERSION}" "${REVISION}" "${KVER}" >"${OUT}/build.info"
    log "完成" && ls -lh "${OUT}"
}

[[ "$(uname -sm)" == "Linux x86_64" ]] || die "需要 x86_64 Linux（macOS 可用 podman --platform linux/amd64）"
[[ "$(id -u)" != 0 ]] || die "不要用 root 运行"

prepare_ib
build_dtb
build_uboot
prepare_files
register_device
build_image
