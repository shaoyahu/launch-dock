# LaunchDock 小红书推广文案（v0.3.0）

> 所有事实性表述都对应仓库 README / Release Notes / 本机实测，见文末「事实核查表」。
> 未核实的内容一律不写进正文。

---

## 一、主推笔记（痛点切入）

### 标题候选（小红书标题上限 20 字，按推荐排序）

1. macOS 26 砍掉启动台？我做了个替代品
2. 启动台没了，我自己写了一个开源的
3. 免费开源！找回被 macOS 砍掉的启动台
4. 贴边就能开的启动台，Mac 效率神器
5. 不要录屏权限的启动台，开源免费
6. macOS 效率｜贴边启动台，随叫随到
7. 四条边都能停靠的启动台，还免费
8. 桌面美学｜把启动台变成贴边抽屉

### 正文

macOS 26 之后，启动台没了，F4 和三指捏合都打不开它了。Apple 给的替代是 Spotlight 里的 Apps——搜名字够快，但「一眼看到所有应用」这件事没了，文件夹和拖拽整理也没了。

所以我自己写了一个：LaunchDock，把启动台做成贴在屏幕边缘的抽屉。

▫️ 贴边停靠：左 / 右 / 上 / 下四条边随便放，每块屏幕最多 4 个 Dock。不用的时候自动隐藏，鼠标推到边缘或按 ⌃⌥Space 才出来。

▫️ 该有的都有：搜索、连续滚动、文件夹、拖拽排序、顶部置顶栏、底部固定货架。文件夹能改名、能换图标（内置 SF Symbols 十种配色，或者直接用 Emoji）。

▫️ 不跟系统 Dock 打架：原生 Dock 显示时给它让位，隐藏了就把空间收回来，全屏时自动让路。

▫️ 权限很干净：不请求录屏权限，没有遥测、没有账号，配置只存在本机。

▫️ 中英文界面，应用名跟着系统语言走。

先说缺点，别踩坑：
· 只能装 macOS 14 以上；Intel 那一版我没实机测过
· 开源构建，ad-hoc 签名没公证，第一次打开要手动放行
· 没有自动更新，换版本要重新下载，升级后辅助功能权限可能要重开
· 完整 Dock 模式（最小化窗口镜像、窗口避让）需要辅助功能权限，不用这些功能可以不给

免费开源，MIT 许可，源码、构建脚本、测试都在仓库里。

GitHub 搜 LaunchDock（shaoyahu/launch-dock）就能找到。

你觉得启动台被砍掉之后，你最想念的是哪一点？

### 话题标签

#macOS #macOS26 #Mac效率 #效率工具 #开源 #独立开发 #桌面美学 #MacBook #生产力工具 #启动台

### 评论区置顶（作者自己抢的第一条评论）

下载地址：GitHub 搜 LaunchDock，或直接搜 shaoyahu/launch-dock，进 Releases 下 `LaunchDock-0.3.0-macOS-universal.zip`（3.6 MB，Apple Silicon / Intel 通用，需要 macOS 14+）。

第一次打不开是正常的（开源构建没做公证），终端里跑一行就好：
`xattr -dr com.apple.quarantine /Applications/LaunchDock.app`

装完在菜单栏里，常驻左边缘会出现一条 Dock，点启动台图标或按 ⌃⌥Space 展开。有问题评论区说，我基本都会回。

---

## 二、备选角度 A：桌面美学向

### 标题

- 桌面美学｜我的 Mac 边缘多了一条玻璃 Dock
- Liquid Glass 质感的贴边启动台

### 正文

macOS 26 的 Liquid Glass 好看，但启动台被砍了。

于是我写了一个贴边启动台 LaunchDock：不用的时候是一条藏在屏幕边缘的玻璃条，鼠标推过去才浮出来，悬停会像系统 Dock 一样冒出名字气泡。

· 四条边都能放，每块屏幕最多 4 条，各自的固定内容互不干扰
· 厚度、图标大小、间距、面板宽高都能单独调
· 展开后是完整的启动台：搜索、文件夹、拖拽排序、置顶栏
· 全屏时自动隐藏，不抢画面
· 不请求录屏权限，没有遥测，配置只存本机

免费开源，MIT。GitHub 搜 LaunchDock。

#macOS #桌面美学 #LiquidGlass #效率工具 #开源 #MacBook

---

## 三、备选角度 B：开源 / 隐私向

### 标题

- 一个不要录屏权限的开源启动台
- 开源免费，136 项测试全绿的小工具

### 正文

很多 Mac 启动器会要录屏权限——因为它们想显示窗口预览。

我写的 LaunchDock 不要：不请求录屏权限，不做窗口预览，没有遥测、没有账号、没有联网功能，配置只写在本地一个 json 里。仓库里还有审计脚本，出现截屏相关 API 会直接判失败。

· MIT 许可，源码、构建脚本、测试全部公开
· 136 项单元 / 集成测试 + 一条 `scripts/verify.sh` 全量门禁，在 macOS 27.3.1 上全绿
· 只用公开框架，辅助功能权限是可选项
· 首次启动可以一键把系统 Dock 的固定应用按原顺序导进来（只读，不改你的系统 Dock）

免费，GitHub 搜 LaunchDock（shaoyahu/launch-dock）。

#开源 #独立开发 #macOS #隐私 #效率工具 #GitHub

---

## 四、图集脚本（等真实截图到位后合成）

规格：3:4，1242 × 1656，PNG。**全部用真机截图**，不做假界面。

| # | 画面（真实截图） | 图上文案 |
|---|---|---|
| 1 封面 | 左边缘 Dock 展开面板的全屏实拍，面板占画面 2/3 | macOS 26 把启动台砍了<br>我写了个贴边的替代品 |
| 2 | 收起态：鼠标推到左边缘，玻璃条浮出 + 悬停名称气泡 | 不用时藏起来<br>推一下就出来 |
| 3 | 展开面板全景（真实应用图标网格 + 置顶栏 + 底部货架） | 搜索 · 文件夹 · 拖拽排序<br>置顶栏常驻顶部 |
| 4 | 面板内搜索框输入关键字的实拍 | 打字即搜 |
| 5 | 打开文件夹 + 图标选择卡（SF Symbols 十色 / Emoji） | 文件夹能改名<br>还能换图标 |
| 6 | 设置页「显示器与 Dock」（v0.3.0 中文界面） | 四条边 · 每屏最多 4 个<br>尺寸全部可调 |
| 7 | 与原生 Dock 同屏共存 | 不抢系统 Dock 的位置 |
| 8 | 纯文字信息卡（白底，非截图） | 免费开源 MIT<br>不要录屏权限 · 无遥测<br>macOS 14+ |

第 8 张是唯一不靠截图的图，所有数字取自 README。

---

## 五、发布注意

- 正文里**不要放外链**，容易被判导流限流；地址统一放评论区置顶。
- 首图决定点击率，封面标题字要大，手机上缩到 1/3 还能读。
- 「先说缺点」那一段建议保留——比全是优点更可信，也能提前挡掉评论区质疑。
- 别写「用了三个月」「效率翻倍」这类没有依据的体验数据。

---

## 六、事实核查表（每条文案对应的依据）

| 文案里的说法 | 依据 |
|---|---|
| macOS 26 起启动台被移除，替代是 Spotlight 里的 Apps | 本机 macOS 27.3.1：`/System/Applications/Apps.app`（`com.apple.apps.launcher`）存在，系统内已无 Launchpad；Apple 于 macOS Tahoe (26) 移除启动台见 [iTechGuides](https://www.itechguides.com/how-to-restore-the-launchpad-on-your-mac-in-macos-tahoe)、[MacKeeper](https://mackeeper.com/blog/how-to-get-launchpad-back-in-macos-tahoe/) |
| F4 / 三指捏合打不开启动台 | 同上两篇来源（捏合手势随启动台一并移除） |
| 四条边、每屏最多 4 个 Dock、自动隐藏、⌃⌥Space | README「功能能力」贴边 Dock / 自动隐藏；`⌃⌥Space` 见 Key facts |
| 搜索、滚动、文件夹、拖拽排序、置顶栏、固定货架 | README「启动台面板」 |
| 文件夹改名 + SF Symbols 十色 / Emoji 图标 | v0.3.0 Release Notes |
| 悬停名称气泡 | README「悬停名称」 |
| 与原生 Dock 共存、全屏让路 | README「与原生 Dock 共存」「全屏行为」 |
| 不请求录屏权限、无遥测、无账号、配置本地 | README Key facts + `scripts/audit.sh`（本次实跑通过） |
| 辅助功能权限可选，仅完整 Dock 模式需要 | README「完整 Dock 模式」 |
| macOS 14+、3.6 MB、通用二进制、ad-hoc 未公证、无自动更新 | README「下载与安装」 |
| Intel 版未实机测试 | README FAQ（`x86_64` slice 已构建但未做运行时测试） |
| 136 项测试 + 门禁全绿 | 本次实跑 `bash scripts/verify.sh`：136 passed / 0 failed，audit、localization（211 词条）、menu-bar glyph 全部通过 |
| MIT 许可 | LICENSE + README |
| 首次启动可导入原生 Dock 固定应用，只读不改 | README「首次启动原生 Dock 导入」 |
