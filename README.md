# 真灵动岛（ZhenLingDongIsland）

一款 Dopamine rootless 越狱插件：在系统「设置」中内嵌「真灵动岛」菜单，勾选指定应用后，拦截该应用的通知并投递到**系统原生灵动岛**通道展示（插件本身不绘制自定义胶囊视图）。

- 设备：iPhone 14 Pro Max（A16 / arm64e）
- 系统：iOS 16.1.1
- 越狱：Dopamine（rootless 布局）
- 打包方案：Theos rootless `.deb`

---

## 一、功能清单（与设置界面一一对应）

| 设置项 | 键名 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- | --- |
| 开启真灵动岛 | `enabled` | 开关 | 开 | 插件总开关 |
| 窗口样式 | `style` | 单选 | 迷你 | 0 标准 / 1 紧凑 / 2 迷你 |
| 点击事件操作 | `tapAction` | 单选 | 默认事件 | 0 默认事件 / 1 快捷回复 / 2 忽略 |
| 下拉手势操作 | `pullAction` | 单选 | 快捷回复 | 0 默认事件 / 1 快捷回复 / 2 无 |
| 横屏禁灵动岛 | `disableLandscape` | 开关 | 开 | 横屏时不呈现，防止跳转 |
| 滚动结束隐藏 | `hideAfterScroll` | 开关 | 开 | 内容滚动结束后隐藏 |
| 内容滚动速度 | `scrollSpeed` | 滑块 | 8.0 | 0.1 – 10.0 |
| 通知停留时长 | `dwellDuration` | 滑块 | 6.0 | 1 – 15 秒 |
| 退后台关灵动岛 | `closeOnBackground` | 开关 | 关 | 退后台时收起灵动岛 |
| 拦截后隐藏系统原横幅 | `suppressBanner` | 开关 | 关 | 关闭时保留原横幅兜底 |
| 已安装应用勾选列表 | `selectedApps` | 字符串数组 | 空 | 仅勾选应用的通知会被拦截投递 |

通知数据取自 BulletinBoard 的 `sectionID`（作为 bundleID）、`title`、`subtitle`、`message`、`threadID`、`recordID`。

---

## 二、目录结构

```
ZhenLingDongIsland/
├── Makefile                         # Theos 主工程（rootless / arm64e）
├── ZhenLingDongIsland.plist          # Filter：仅注入 SpringBoard
├── Tweak.xm                         # 通知拦截 + 原生灵动岛对接点
├── Preferences/
│   ├── Makefile                     # 设置包 bundle 编译
│   ├── Resources/Info.plist
│   ├── RootListController.h
│   └── RootListController.m         # 内建全部设置项 + 已安装应用勾选列表
├── control                          # deb 包元信息
├── .github/workflows/build.yml      # GitHub Actions 云端打包
└── README.md
```

---

## 三、用 GitHub 源码直接编译（推荐）

1. 把整个 `ZhenLingDongIsland` 目录推到一个 GitHub 仓库（`main` 或 `master` 分支）。
2. 仓库打开 **Actions** → **Build rootless deb** → **Run workflow**（或直接 push 触发）。
3. 构建完成后在产物 `zhenlingdongisland-deb` 中下载 `.deb`。
4. 用 Sileo / Filza 安装到越狱设备，注销 SpringBoard。

> Actions 使用 macOS runner（arm64e 切片需要 Apple clang/ld64），自动通过 Homebrew 安装 ldid、克隆 Theos，按 rootless 方案打包。

### 本地编译（可选，macOS）

```bash
export THEOS=$HOME/theos
# 安装 Theos 与 ldid(brew install ldid)

cd ZhenLingDongIsland
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless ARCHS="arm64 arm64e"
```

产物在 `packages/` 或 `build/` 目录。

### 安装到设备

```bash
dpkg -i zhenlingdongisland.deb   # 或用 Filza 点击安装
killall -9 SpringBoard
```

依赖：`mobilesubstrate`（或 ellekit）、`preferenceloader`，Sileo 会自动装上。

---

## 四、关键实现说明（必读）

### 1. 通知拦截

`Tweak.xm` 注入 SpringBoard，hook 通知入口（`SBUserNotificationManager` 的 `addBulletin:` / `addBulletin:fromSectionID:`）：

- 读取设置总开关与 `selectedApps`；
- 未勾选的应用直接走原始流程；
- 勾选应用的通知提取元数据后交给 `ZLDIslandPresenter`；
- `recordID` 去重，避免重复处理；
- `suppressBanner` 开启时才抑制原横幅，否则保留系统横幅兜底。

### 2. 原生灵动岛通道（对接点）

**重要前提：iOS 没有开放「把第三方普通通知投递进灵动岛」的公开 API。** 灵动岛胶囊只接受 Live Activity（实时活动）和系统内部 presenter。越狱环境下只能对接 SpringBoard / ActivityKit 的私有类。

- `ZLDIslandPresenter` 对候选私有 presenter 类做运行时探测（`NSClassFromString`），类不存在时**静默回退到系统原横幅，不崩溃、不自绘 UI**。
- 真正把通知送进胶囊的消息调用集中在：

  ```objc
  + (BOOL)zld_nativePresentWithPayload:(NSDictionary *)payload
                                config:(ZLDConfig *)config
  ```

  当前固件上私有 selector 尚未核对，这里只组装好参数并返回 `NO`，避免向未知方法发消息导致 SpringBoard 崩溃。**核对完成后在此处补全调用即可。**

### 3. 在设备上核对私有接口（补全对接点前必做）

在越狱设备或对应固件镜像上：

```bash
class-dump -H /System/Library/SpringBoard.app/SpringBoard -o ./sb_headers
# 重点搜索: DynamicIsland, LiveActivity, ActivityPresenter, Bulletin
class-dump -H /System/Library/PrivateFrameworks/ActivityKit.framework -o ./ak_headers
```

需要核对：

- 灵动岛 presenter 的真实类名与提交视图 / Live Activity 的 selector；
- 通知入口方法在 iOS 16.1.1 上的确切签名（若 `addBulletin:` 未命中，换用 class-dump 出的实际方法名补 hook）；
- Live Activity attributes / content 字段如何从通知标题、正文、图标映射。

核对后把类名补进 `presenterCandidateClasses`，并在 `zld_nativePresentWithPayload:` 内补全消息调用。

### 4. 设置写入与刷新

设置包与 Tweak 读写同一份 plist：`/var/mobile/Library/Preferences/com.zhenlingdongisland.plist`。应用勾选变化后 `notify_post("com.zhenlingdongisland/ReloadPrefs")`，SpringBoard 内的 Tweak 通过 `notify_register_dispatch` 监听并重读设置。

---

## 五、已知限制

1. **私有接口依赖固件**：iOS 16.1.1 上灵动岛 presenter 的私有类 / selector 需按第四节核对补全；补全前未命中原生通道时，通知回退为系统原生横幅。
2. **自绘视图不在本工程内**：截图中的「标准 / 紧凑 / 迷你」胶囊外观属于系统 Live Activity / 通知视图布局；本工程不提供自绘胶囊。若设备上私有通道不可用，样式选项不会产生自定义 UI。
3. **快捷回复**：依赖通知自带的 `replyAction`，未带回复动作的通知不支持快捷回复。
4. **应用列表**：通过 `LSApplicationWorkspace -allApplications` 获取，极少数企业证书 / 隐藏应用可能不显示。

---

## 六、许可证

GPL-3.0
