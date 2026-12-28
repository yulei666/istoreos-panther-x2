# iStoreOS for Panther X2

用 iStoreOS 官方的 25.12 ImageBuilder 为 Panther X2（RK3566）打包固件，格式与官方固件一致：只读 squashfs 加 overlay。

**目前是测试版，请先用 TF 卡启动，不要直接写入正在使用的 eMMC。**

## 编译

在 GitHub 上打开 Actions → “编译 iStoreOS for Panther X2” → Run workflow。编译完成后固件会以预发布的形式出现在 Releases。

本地编译需要 x86_64 Linux：

```bash
sudo apt-get install build-essential device-tree-compiler gawk gettext git \
  libncurses-dev python3-setuptools rsync unzip zstd curl squashfs-tools fdisk
./build.sh     # 产物在 output/
./verify.sh    # 检查固件
```

## 安装到 TF 卡

1. 准备一张 4 GB 以上的 TF 卡，用 balenaEtcher 或 Rufus 写入 `.img.gz` 固件。
2. X2 断电，插入 TF 卡和网线，再上电。
3. X2 只有一个网口，默认用 DHCP 从上级路由器获取地址。在上级路由器里查到 IP 后，用浏览器访问。

TF 卡以前写过其他固件也可以直接写入，不需要先清空。

拔掉 TF 卡重新上电，就会回到 eMMC 里原来的系统。

## GPU 和 NPU

GPU（`/dev/mali0`）、视频编解码和 RGA 使用 Rockchip 厂商驱动，与官方 RK3566/RK3568 固件相同，默认启用。

NPU 默认关闭：iStoreOS 开发者[反馈](https://github.com/istoreos/istoreos/issues/2707)多数 RK356x 设备启用后会在启动时卡死，X2 上尚未验证。想试的话：

1. 执行 `echo npu=1 >> /boot/bootEnv.txt`。
2. 在“系统 → 驱动”里勾选 `rknpu`，然后重启。

如果无法启动，取出 TF 卡，在 Linux 电脑上删掉第一个分区里 `bootEnv.txt` 的 `npu=1`。升级固件会重写启动分区，NPU 会恢复为关闭。

## 仓库内容

| 文件 | 作用 |
|---|---|
| `build.sh` | 下载并校验 ImageBuilder，加入 X2 支持，打包固件 |
| `verify.sh` | 检查分区、引导文件、内核、设备树和预装包 |
| `device/` | X2 的设备树、启动脚本和设备定义 |
| `packages/exclude.txt` | 从官方预装清单里去掉的包 |
| `packages/extra.txt` | 额外预装的包 |

内核和内核模块直接来自 iStoreOS 官方 ImageBuilder，没有重新编译。上游只保留最新版 ImageBuilder，所以每次编译得到的都是当时最新的 25.12 版本。

## 来源

- 系统、内核和打包工具：[istoreos/istoreos](https://github.com/istoreos/istoreos)
- 设备树：[ophub/linux-6.12.y](https://github.com/ophub/linux-6.12.y)，作者 tdleiyao
- 引导文件：[ophub/u-boot](https://github.com/ophub/u-boot)，编译时按固定提交下载并校验
