# Eous

![version](https://img.shields.io/badge/version-0.2.2-blue)
![license](https://img.shields.io/badge/license-AGPL--3.0--only-green)

面向 Windows x64 的客户端配套补丁（`Eous.exe` + `Corona.dll`），当前支持客户端版本 `CNBetaWin3.5.1`（默认禁用近距/低角度自由视角角色虚化）。客户端连接机制与偏移基于 **ReversedRooms** 开源项目 [Storyteller](https://git.xeondev.com/CovenantOfDayat/storyteller) 的研究成果，配合 Pyrois 与 Phaethon 构建使用。

## 安装使用

1. 将 `Eous.exe` 与 `Corona.dll` 复制到 `ZenlessZoneZeroBeta.exe` 同级目录（或在 Pyrois 桌面端点击 **安装补丁到游戏目录**）。
2. 先启动本地服务端（`Pyrois.exe` 或 `Phaethon.exe`）。
3. 运行 `Eous.exe` 启动游戏（排查问题可先执行 `Eous.exe --check` 校验客户端文件哈希）。

## 从源码构建

需要 Zig `0.17.0`（见 `../.zigversion`）：[Windows x86_64](https://ziglang.org/download/0.17.0/zig-x86_64-windows-0.17.0.zip) · [其他平台](https://ziglang.org/download/)。

```powershell
zig version
zig build -Doptimize=ReleaseFast
zig build test
```

直接输出到 `../dist/client-patch/`：

```powershell
zig build --prefix ../dist --prefix-exe-dir client-patch --prefix-lib-dir client-patch -Doptimize=ReleaseFast
```

## 可选外置覆盖（`eous/`）

默认连接参数（`http://127.0.0.1:20100`）已编译进 [src/defaults.zig](src/defaults.zig)。仅在需要自定义端点或 RSA 公钥时创建 `<game_dir>/eous/` 目录（`server_pc.json`、`sdk_public_key.xml`、`server_public_key.xml`、`crypto-string.txt`）。目标客户端哈希与 Hook 偏移维护在 [src/cnbeta350.zig](src/cnbeta350.zig)。

## 开源许可

> **声明：** 本项目由个人独立维护，**作者并非 ReversedRooms 成员**。

连接偏移参考自 [CovenantOfDayat/storyteller](https://git.xeondev.com/CovenantOfDayat/storyteller) 与 [remielle/thaumiel](https://git.xeondev.com/remielle/thaumiel)。采用 [AGPL-3.0-only](../LICENSE) 许可，详见 [THIRD_PARTY.md](THIRD_PARTY.md) 与 [Remielle-patch-AGPL-3.0.txt](licenses/Remielle-patch-AGPL-3.0.txt)。
