# iOS 代码编辑器

一个跑在 iPhone / iPad 上的代码编辑器，背后是**真正的 Linux 内核**。

不是脚本模拟器，不是自己写的假 shell：App 内嵌 QEMU（aarch64 系统模拟），
启动 Alpine Linux 的 `vmlinuz-virt` 内核 + minirootfs，串口控制台直接接进 App 的终端面板。
你在左边写代码，点 ▶，代码会被送进 guest 里用 `/bin/sh`（或 python3 / node，装了就有）执行，
输出回到终端。

```
┌───────────────┬──────────────────────────────┐
│  文件列表      │  代码编辑器（行号 / 高亮 / 缩进）│
│  main.sh      │                              │
│  hello.c      ├──────────────────────────────┤
│  README.md    │  终端 —— Alpine 真实 shell     │
└───────────────┴──────────────────────────────┘
```

## 它是怎么跑起来的

| 层 | 实现 |
| --- | --- |
| CPU 模拟 | QEMU `qemu-system-aarch64`（TCG），作为 framework 内嵌在 App 里 |
| 固件/机器 | `-machine virt`，`-cpu max`，2 核，512MB |
| 内核 | Alpine `vmlinuz-virt`（真 Linux 内核，`uname -r` 有输出） |
| 用户态 | Alpine aarch64 minirootfs + busybox，`/init` 挂在 initramfs 里 |
| 串口 | QEMU `-serial chardev:term0` → loopback TCP → App 内 socket |
| 编辑执行 | 编辑器内容 base64 分块压进 guest，写 `/tmp/mst_run.*` 后执行 |

## 速度

- 设备能开 JIT（例如用配对文件 + StikDebug 附加）→ TCG 全速，启动几秒。
- 不能开 JIT → 自动退回 `split-wx=on`，仍能跑，但明显变慢。

App 启动日志第一行会写明当前是哪种模式。

## 自己构建

推送到 `main`，GitHub Actions 会：

1. 下载 UTM 发布的 QEMU 引擎包，只提取 aarch64 那套 framework（递归解析依赖）；
2. 下载 Alpine 内核与 minirootfs，生成 `initramfs.cpio.gz`；
3. `xcodegen` 生成工程 → `xcodebuild` 编出 `.app`；
4. 用 `ldid` 带上 JIT entitlements 签名，打成 `IOSCodeEditor.ipa` 上传为 artifact。

产物是未加密的 IPA，用 SideStore / TrollStore / 你自己的证书重签后安装。

## 许可

QEMU 以 GPLv2 发布，本仓库通过内嵌其未修改的分发二进制使用它，
上游源码：<https://github.com/utmapp/UTM>（QEMU 的 iOS 移植与补丁集）与
<https://github.com/qemu/qemu>。Alpine Linux 素材遵循其各自许可。
