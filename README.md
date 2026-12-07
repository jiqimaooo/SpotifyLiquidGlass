# Spotify++ 液体玻璃 (SpotifyLiquidGlass)

[![Status](https://img.shields.io/badge/状态-已弃用%20%2F%20停止维护-red?style=flat-square)](#)
[![Platform](https://img.shields.io/badge/平台-iOS%2026%2F27%20%7C%20iPadOS%2026%2F27-000000?style=flat-square&logo=apple)](#)
[![Architecture](https://img.shields.io/badge/架构-arm64%20动态库-1DB954?style=flat-square)](#)
[![Dependencies](https://img.shields.io/badge/外部依赖-零依赖%20(纯%20ObjC%20Runtime)-blue?style=flat-square)](#)
[![License](https://img.shields.io/badge/开源协议-MIT-green?style=flat-square)](LICENSE)

> [!WARNING]
> **项目已弃用 · 不再维护（Deprecated / Unmaintained）**
>
> 鉴于社区已有更成熟且持续活跃维护的同类开源项目，本项目现已**弃用并停止维护**，后续不再提供新版本适配、功能更新或问题修复。个人后续改动与维护已迁移至 Fork 仓库：[**jiqimaooo/EeveeSpotifyReincarnated**](https://github.com/jiqimaooo/EeveeSpotifyReincarnated)。本仓库仍保留公开，仅作为技术学习与历史参考。

为运行于 **iOS 26/27（iPhone）** 与 **iPadOS 26/27（iPad）** 的 Spotify 客户端打造的原生 **Apple 液态玻璃（Liquid Glass）** 美化与交互增强插件（`.dylib`）。

零 CydiaSubstrate / Theos 外部依赖，纯 Objective-C Runtime + UIKit 原生编译，完美适配 **LiveContainer** 免越狱多开容器、自签注入及越狱环境。

---

## 效果展示

### 浅色模式 · 原生液态玻璃（跟随系统自动切换）

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/light-home.png" width="200" alt="浅色主页" /><br /><sub><b>浅色主页</b><br />等宽液态玻璃播放条 & 悬浮底栏</sub></td>
    <td align="center"><img src="docs/screenshots/light-create.png" width="200" alt="浅色悬浮创建卡片" /><br /><sub><b>悬浮「创建」卡片</b><br />单层液态玻璃 · 清晰透出底栏</sub></td>
    <td align="center"><img src="docs/screenshots/light-playlist.png" width="200" alt="浅色歌单详情页" /><br /><sub><b>歌单详情页</b><br />莫兰迪浅彩氛围渐变头</sub></td>
    <td align="center"><img src="docs/screenshots/light-browse.png" width="200" alt="浅色搜索页" /><br /><sub><b>搜索分类页</b><br />彩色大卡雪白文字精准保护</sub></td>
  </tr>
</table>

### 深色模式 & 全屏播放页

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/dark-home.png" width="200" alt="深色主页" /><br /><sub><b>深色主页</b><br />纯黑画布 · 原生暗色液态玻璃</sub></td>
    <td align="center"><img src="docs/screenshots/dark-create.png" width="200" alt="深色悬浮创建卡片" /><br /><sub><b>深色「创建」卡片</b><br />单层悬浮卡片 · 清晰透出底栏</sub></td>
    <td align="center"><img src="docs/screenshots/dark-playlist.png" width="200" alt="深色歌单详情页" /><br /><sub><b>深色歌单页</b><br />100% 无损保留原版深彩渐变</sub></td>
    <td align="center"><img src="docs/screenshots/full-player.png" width="200" alt="沉浸全屏播放页" /><br /><sub><b>沉浸全屏播放页</b><br />双模式下均完整保护原版封面底</sub></td>
  </tr>
</table>

---

## 核心特性

### 1. 原生苹果液态玻璃质感统一
- **底部导航栏 & 迷你播放条严丝合缝**：自动读取苹果原生悬浮底栏 `_UITabBarItemPlatterView` 的窗口几何坐标，动态对齐迷你播放条的水平宽度与内容缩进，并统一采用纯正无色偏的原生 `UIGlassEffect` 材质。
- **防滑动切歌反弹**：通过视图与 `CALayer` 双层透明护盾拦截 Spotify 切歌动画回写实心背景色，同时隐藏迷你播放条极细进度条（完整保留全屏播放页进度条）。
- **顶部筛选胶囊**：未选中胶囊转为通透液态玻璃，选中态（「全部」/「音乐」等）保留醒目 Spotify 翠绿。

### 2. Apple Music 风格向下滚动折叠底栏（iPhone）
- 向下滚动歌单/主页列表时，底部导航栏平滑一分为二：左侧为「主页 / 展开」圆形液态玻璃按钮，右侧为「搜索」圆形液态玻璃按钮，上方迷你播放条自动缩短并优雅降落嵌入两枚圆钮正中间。
- 折叠态下自动隐藏次要小音箱图标以给歌名留出更宽裕的展示空间，点击中间播放条仍可正常切歌、播放或展开全屏；向上回滑或点击左/右圆钮即弹性还原完整底栏。

### 3. 单层精致悬浮「创建」菜单 & 干净「畅联功能」弹层
- 彻底去除 iOS 26/27 原生 `UISheetPresentationController` 附加的冗长底座与重影，仅在菜单卡片本身挂载单层大圆角悬浮液态玻璃；弹出时自动隐藏重叠下移的迷你播放条玻璃层，让底部的原生液态玻璃导航栏清晰透出，关闭后丝滑复原。
- 完整拦截点击外部关闭后的幽灵自动重弹，并针对「创建歌单」等全屏模态页面与「畅联功能（小音箱）」SwiftUI 设备选择器做了专项隔离保护，无叠框、无界面错乱。

### 4. 跟随系统深色 / 浅色模式实时热切换
- **深色模式**：100% 无损保留 Spotify 原版纯黑画布与深色液态玻璃。
- **浅色模式**：自动呈现类似 Apple Music 风格的纯净白底、立体浅灰卡片（快捷电台卡片、搜索框）、高对比度炭黑文字与黑色状态栏，且支持在控制中心实时切换无需重启 App：
  - 完整适配 Spotify 自研矢量图标控件 `SPTEncoreIconView`（侧边栏 5 枚图标、创建菜单 4 枚圆底图标、歌单及设置页图标全部清晰锐利）。
  - 自动柔化歌单/专辑页顶部 `GradientView` 深彩渐变头为清透莫兰迪浅彩氛围光晕并无缝融入白底，彻底消除黑带与黑底黑字。
  - 智能保护搜索页彩色分类大卡片（「音乐 / 播客 / 有声书 / 现场活动 / 为你打造」）、封面文字以及沉浸式**全屏播放页 / 歌词页**，始终保持原版雪白高对比度。

### 5. 双重稳定性兼容护盾
- **iOS 26/27 SDK 崩溃护盾**：拦截 `NSFileManager.defaultManager.setDelegate:` 在新系统 SDK 下触发的 `SIGTRAP` 崩溃，让 Spotify 9.0.x 无需开启「强制指定旧版 SDK」即可直接享受系统原生液态玻璃。
- **EeveeSpotify 并发防闪退护盾**：自动将 Spotify 的 `SPTDataLoaderService` 回调队列（原并发度 32）串行化为 1（零锁、无死锁风险，不影响底层网络多路并发），根治打开头像侧边栏时因并发读写未加锁 Swift 字典导致的高频 `SIGSEGV` 闪退。

---

## 适用环境

- **系统版本**：iOS 26 / 27（iPhone）、iPadOS 26 / 27（iPad）；在旧版系统下自动降级为原生磨砂玻璃与高光描边。
- **已验证版本**：Spotify `9.0.84`（兼容搭配 `EeveeSpotify` 共同使用）。
- **注入方式**：LiveContainer、自签打包注入（如 SideStore / Sideloadly / ESign）、TrollStore 或越狱环境均可使用。

---

## 快速安装

### 方式一：LiveContainer 使用（推荐，免越狱）

1. 前往本仓库右侧 [**Releases**](../../releases) 下载最新编译好的 `SpotifyLiquidGlass.dylib`。
2. 打开 **LiveContainer** → 切换到下方「**模块**」页面 → 点击右上角 `+` 新建专用模块文件夹（如 `SpotifyLiquidGlass`）并导入 `SpotifyLiquidGlass.dylib`。
3. 回到「**App**」页面 → 长按 **Spotify** → 点击「**设置**」：
   - 将「**模块文件夹**」选择为 `SpotifyLiquidGlass`。
   - **关闭**「强制指定 SDK 版本」（确保启用 iOS 26/27 原生液态玻璃，本插件已内置 SDK 兼容防崩护盾）。
4. 启动 Spotify 即可体验！

### 方式二：自行注入 IPA 打包

使用 `optool` / `insert_dylib` 或常用签名工具（ESign / Feather / Sideloadly 等）将 `SpotifyLiquidGlass.dylib` 注入 Spotify 安装包并重签安装即可。

---

## 本地从源码编译

### 环境要求
- macOS（已安装 Xcode 命令行工具及 `iphoneos` SDK，建议 Xcode 26+ 以获得最新 SDK 支持）

### 一键构建
```bash
git clone https://github.com/jiqimaooo/SpotifyLiquidGlass.git
cd SpotifyLiquidGlass
chmod +x scripts/build.sh
./scripts/build.sh
```

编译完成后会在 `build/SpotifyLiquidGlass.dylib` 生成 arm64 动态库文件（已自动完成本地 ad-hoc 签名）。

---

## 项目结构

```text
SpotifyLiquidGlass/
├── src/
│   └── SpotifyLiquidGlass.m       # 核心插件源码（单文件零外部依赖）
├── scripts/
│   └── build.sh                   # 一键编译 arm64 .dylib 构建脚本
├── docs/
│   └── screenshots/               # 浅色 / 深色真机展示效果图
├── .github/
│   └── workflows/
│       └── build.yml              # GitHub Actions 自动构建与 Release 工作流
├── README.md                      # 项目说明文档
├── CHANGELOG.md                   # 版本更新日志
└── LICENSE                        # MIT 开源许可证
```

---

## 常见问题

- **LiveContainer 导入新版本 dylib 后启动立刻提示「App 已被终止」？**
  - 请进入 LiveContainer「设置」→「免 JIT 模式诊断」检查证书状态是否为红色「吊销」。若是，点击「刷新来自 SideStore 的证书」后重新启动 Spotify 即可。
- **切换系统浅色 / 深色模式需要重启 Spotify 吗？**
  - 不需要。在系统控制中心切换深色/浅色外观后，界面会实时热切换并无损还原。

---

## 免责声明

请在使用、下载、编译或分发本项目前仔细阅读以下条款；一旦使用本项目，即视为您已充分理解并同意自行承担相关风险与责任：

1. **学习研究与合理使用**
   - 本项目由作者免费开源提供，旨在用于技术学习与探讨 iOS / iPadOS 平台的 Objective-C Runtime、UIKit 界面布局及系统级液态玻璃视觉交互实现；请勿将本项目用于任何侵害他人合法权益、非法分发、违规打包倒卖或违反适用法律法规的用途。

2. **功能边界与合规说明**
   - 本项目**不包含、不提供、亦不实现**任何破解付费限制、解锁会员特权、去除广告、绕过 DRM / 版权保护或篡改服务端协议的功能代码。
   - 本项目**不分发**任何 Spotify 官方安装包（`.ipa`）、官方二进制文件、专有素材或其他受第三方版权保护的内容；本仓库仅包含独立的本地 UI 美化、深/浅色外观适配及系统兼容性修复源码。
   - 本项目全部逻辑均在本地运行，不收集、不存储、亦不向任何第三方服务器上传您的账号信息、个人隐私或网络数据。

3. **非官方关联与商标归属声明**
   - 本项目为独立第三方开源插件，与 **Spotify AB**、**Apple Inc.** 及文中提及的任何软件厂商、开发团队均**无任何官方关联、隶属、授权、赞助或背书关系**。
   - 本项目文档及代码中提及的相关产品名称、品牌及标识，均仅用于客观说明适配目标与运行环境，其商标及知识产权归各自权利人所有：
     - **Spotify** 及相关名称、标识归 **Spotify AB**（及其关联公司）所有。
     - **Apple**、**iPhone**、**iPad**、**iPadOS**、**macOS**、**Apple Music**、**Xcode**、**UIKit** 及 **Liquid Glass** 等为 **Apple Inc.** 在美国及其他国家和地区的商标、注册商标或相关产品与设计名称。
     - **iOS** 为 **Cisco** 在美国及其他国家和地区的商标或注册商标，并由 **Apple Inc.** 获授权使用。
     - 文中提及的 **LiveContainer**、**EeveeSpotify**、**SideStore**、**Sideloadly**、**ESign**、**Feather**、**TrollStore**、**CydiaSubstrate**、**Theos** 等第三方工具或开源项目名称，其版权与商标均归各自开发者或权利人所有。

4. **使用风险与责任自负**
   - 通过动态库（`.dylib`）注入修改第三方应用程序运行时界面属于非官方行为，可能存在应用闪退、视觉错位、随客户端或系统升级而失效，以及违反目标应用服务条款（Terms of Service）导致账号受限等潜在风险。
   - 本项目按「现状（AS IS）」提供，不附带任何明示或默示的可用性、稳定性或合规性保证。作者及贡献者不对因下载、安装、使用或无法使用本项目而导致的任何直接或间接损失（包括但不限于设备异常、数据丢失、账号封禁或法律纠纷）承担任何责任。
   - 请务必遵守相关软件的服务条款及您所在国家或地区的法律法规，并在测试学习完成后及时清理相关文件。

5. **权利异议与撤除机制**
   - 如任何商标权利人、著作权人或相关方认为本仓库中的名称、描述、截图或内容涉及合法权益争议，请通过本仓库的 GitHub Issues 提交说明，我们将在核实后第一时间配合修改或删除相关内容。

---

## 开源协议

本项目采用宽松的 [**MIT License（MIT 开源许可证）**](LICENSE) 发布，版权归属为 `Copyright (c) 2026 SpotifyLiquidGlass Contributors`。

在遵守以下协议条件的前提下，欢迎自由使用、学习、二次开发与社区分享：

- **允许（Permissions）**：您可以免费使用、复制、修改、合并、发布、分发、再许可本项目的源码及编译产物，亦可用于个人项目或遵循合规前提的二次开发。
- **条件（Conditions）**：在分发本项目的任何副本或实质性衍生作品时，必须在其中完整保留本项目的原始版权声明以及 MIT 许可证全文。
- **免责与限制（Limitations）**：本软件按「现状（AS IS）」提供，不附带任何明示或默示担保（包括但不限于适销性、特定用途适用性及不侵权担保）；在任何情况下，作者或版权持有人均不对由本软件或其使用、交易引发的任何索赔、损害或其他法律责任负责。

> 以上中文说明仅为便于快速阅读的要点概括，不构成法律意见；具体权利义务与最终法律效力请以仓库根目录中的完整英文协议文本 [LICENSE](LICENSE) 为准。
