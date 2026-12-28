
# Panther X2 (added by istoreos-panther-x2)
define Device/panther_x2
$(call Device/Legacy/rk3566,$(1))
  DEVICE_VENDOR := Panther
  DEVICE_MODEL := X2
  DEVICE_DTS := rk3568/rk3566-panther-x2 rk3568/rk3566-panther-x2-npu
  BOOT_SCRIPT := panther-x2
  SUPPORTED_DEVICES := panther,x2
  UBOOT_DEVICE_NAME := panther-x2
  DEVICE_PACKAGES := kmod-brcmfmac kmod-iio-rockchip-saradc kmod-rga3 kmod-rk_vcodec kmod-rkgpu-bifrost kmod-rknpu
endef
TARGET_DEVICES += panther_x2
