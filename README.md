# Spotify++ 液体玻璃 (SpotifyLiquidGlass)

[![Platform](https://img.shields.io/badge/平台-iOS%2026%2F27%20%7C%20iPadOS%2026%2F27-000000?style=flat-square&logo=apple)](#)
[![Architecture](https://img.shields.io/badge/架构-arm64%20动态库-1DB954?style=flat-square)](#)
[![Dependencies](https://img.shields.io/badge/外部依赖-零依赖%20(纯%20ObjC%20Runtime)-blue?style=flat-square)](#)
[![License](https://img.shields.io/badge/开源协议-MIT-green?style=flat-square)](LICENSE)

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
git clone https://github.com/jiqimaooo/SpotifyLiquidGlass.git "Spotify++ 液体玻璃"
cd "Spotify++ 液体玻璃"
chmod +x scripts/build.sh
./scripts/build.sh
```

编译完成后会在 `build/SpotifyLiquidGlass.dylib` 生成 arm64 动态库文件（已自动完成本地 ad-hoc 签名）。

---

## 项目结构

```text
Spotify++ 液体玻璃/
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

- 本项目仅供个人技术学习与 UI 视觉交互研究使用，与 Spotify AB 及 Apple Inc. 无任何官方关联。
- 本项目不包含任何破解、去广告或绕过付费限制的功能代码，所有实现仅涉及本地 UI 液态玻璃美化、浅色主题适配及系统兼容性修复。
- 请遵守相关软件服务条款及当地法律法规。

## 开源协议

本项目基于 [MIT License](LICENSE) 协议开源。
