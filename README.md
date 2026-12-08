<div align="center">
  <img src="assets/branding/Pyrois.png" alt="Pyrois" width="128" />
  <h1>Pyrois</h1>
  <p>简体中文 | <a href="README_EN.md">English</a></p>
  <p>
    <img src="https://img.shields.io/badge/version-0.2.2-blue" alt="version" />
    <img src="https://img.shields.io/badge/license-AGPL--3.0--only-green" alt="license" />
  </p>
</div>

面向 Windows x64 的本地单人服务端与原生桌面工作台，当前支持客户端版本 `CNBetaWin3.5.1`。协议定义、游戏数据与客户端连接偏移基于 **ReversedRooms** 开源项目 [Zinni](https://git.xeondev.com/CovenantOfDayat/zinni) 与 [Storyteller](https://git.xeondev.com/CovenantOfDayat/storyteller) 的研究成果；Pyrois 专注于原生中文桌面管理端、本地存档备份与开箱体验，内置 [Phaethon](https://github.com/Antiony043/Phaethon)、[Eous](https://github.com/Antiony043/Eous) 与 [Zift](https://github.com/DynamiByte/Zift)。

## 下载与快速开始

新手请直接 **[点击此处前往 Releases 页面下载](https://github.com/Antiony043/Pyrois/releases)** 最新桌面包（`Pyrois-0.2.2-win-x64.zip`）。

1. 提前准备好 `CNBetaWin3.5.1` 客户端（仓库与发布包均不含游戏本体）。
2. 将压缩包**完整解压**到任意可写目录（不要直接在压缩软件内双击），运行 `Pyrois.exe`。
3. 在「运行」页点击 **选择游戏程序…**，选中游戏目录中的 `ZenlessZoneZeroBeta.exe`。
4. 确认游戏尚未运行，点击 **安装补丁到游戏目录**，将配套的 `Eous.exe` 与 `Corona.dll` 复制过去（程序不会静默改动游戏文件）。
5. 点击顶部 **启动服务器**，待状态显示「运行中」后再点 **启动游戏**；在登录框输入任意账号和密码即可自动建号并进城。

> 进入游戏后，可直接在左侧栏管理角色、装备、备份或应用 `.ziff` 更新。

## 已实现的功能

- 本地登录与多账号存档（含跨用户「作为新账号导入」与一键预制满配账号）
- 主城 NPC 与大世界探索
- 自由训练（支持 VR 拍照活动重玩热切换）、式舆防卫战与危局强袭战（含重开与同难度分组选期）
- 角色、音擎、驱动盘（支持游戏内锁定/弃置/批量拆解与批量随机固定位置）、时装、觉醒、动态壁纸与快捷配队
- 拍照模式全解锁与大师模式、鼠键键位持久化、灵活语音包设置（保持当前 / 获取最新 / 关闭覆盖）与近距角色去虚化
- 外置资源热更新（`hotfix.zon`）：支持在设置页手动检查热更并一键更新或恢复默认，版本内小热更无需等待整包发版
- 原生 Windows 桌面工作台（支持在线/离线编辑、账号备份导出恢复、双向 `.zon` 文本导出/回导与内置 `.ziff` 客户端更新）
- 内置本地连接默认参数，无需手工生成密钥

## 相关仓库

- [Pyrois](https://github.com/Antiony043/Pyrois)：完整桌面工作台（`Pyrois.exe`）与全量源码
- [Phaethon](https://github.com/Antiony043/Phaethon)：独立无界面控制台服务端（`Phaethon.exe`）
- [Eous](https://github.com/Antiony043/Eous)：配套客户端补丁（`Eous.exe` + `Corona.dll`）

## 从源码构建

需要 Zig `0.17.0`（见 `.zigversion`）：[Windows x86_64](https://ziglang.org/download/0.17.0/zig-x86_64-windows-0.17.0.zip) · [其他平台](https://ziglang.org/download/)。

```powershell
zig version
zig build --prefix dist -Doptimize=ReleaseFast
```

仅编译独立服务端（`Phaethon.exe`）：

```powershell
zig build build-server --prefix dist -Doptimize=ReleaseFast
```

编译客户端补丁（`Eous.exe` / `Corona.dll`）：

```powershell
Set-Location Eous
zig build --prefix ../dist --prefix-exe-dir client-patch --prefix-lib-dir client-patch -Doptimize=ReleaseFast
```

## 运行配置

服务端默认读取可执行文件同目录下的 [phaethon.zon](packaging/phaethon.zon)（以及可选的外置热更文件 [hotfix.zon](packaging/hotfix.zon)），监听 `127.0.0.1` 的 `20100/TCP`、`12401/TCP` 与 `20501/UDP`。如需自定义密钥或端点，可使用 `tools/New-PyroisServerKeys.ps1` 并在 `phaethon.zon` 或游戏目录 `eous/` 下覆盖。

## 致谢与社区

> **声明：** 本项目由个人独立维护，**作者并非 ReversedRooms 成员**。

协议资料、游戏数据与客户端连接思路参考自 **ReversedRooms** 与 **Xeon** 的开源仓库：

- **Zinni**：[CovenantOfDayat/zinni](https://git.xeondev.com/CovenantOfDayat/zinni) · [remielle/remielle-legacy](https://git.xeondev.com/remielle/remielle-legacy)
- **Storyteller**：[CovenantOfDayat/storyteller](https://git.xeondev.com/CovenantOfDayat/storyteller) · [remielle/thaumiel](https://git.xeondev.com/remielle/thaumiel)
- **Dear ImGui**：[ocornut/imgui](https://github.com/ocornut/imgui)
- **Zift / Zstandard**：[DynamiByte/Zift](https://github.com/DynamiByte/Zift) · [facebook/zstd](https://github.com/facebook/zstd)
- **应用图标**：由 **won戏疯子** 绘制（[assets/branding/SOURCE.md](assets/branding/SOURCE.md)）

ReversedRooms 社区（Pyrois 使用问题请直接在本仓库提交 Issue）：

- [Zinni Discord](https://cecilia.xeondev.com) · [ReversedRooms Discord](https://discord.xeondev.com) · [ReversedRooms Telegram](https://t.me/reversedrooms)

## 开源许可

本项目自有源码采用 [AGPL-3.0-only](LICENSE)，按原样提供，不附带任何担保。第三方组件来源与许可详见 [THIRD_PARTY.md](THIRD_PARTY.md)。

> 仅供个人本地学习、协议研究与单人离线测试使用，游戏客户端及美术资源版权归原版权方所有。
