# WorseFiles / 容器文件

一个基于 [worse_query](https://github.com/forcequitOS/worse_query) 的 iOS 容器文件管理器。SwiftUI，iPhone，中文界面。

浏览 `worse_query` 覆盖的容器路径，读取应用数据、App Group、扩展与系统容器；支持目录进出、排序、搜索、复制/剪切/粘贴、删除、重命名、导入、分享、QuickLook 和文本编辑。需要 App Group entitlement，只在自己的设备上使用。

**这不是越狱，也不会变成越狱。** 只覆盖 `worse_query` 列出的路径，不涉及内核。

## 适用范围

| 项目 | 值 |
| --- | --- |
| 实测系统 | iOS 27.0.1（iPhone 真机） |
| 文档区间 | iOS 26.0–26.7.2 / 27.2（worse_query 声明，未逐一实测，尽力而为） |
| 构建目标 | iOS 18.0+，需要能编译 SwiftUI 的 Xcode |
| 设备 | iPhone 真机（`TARGETED_DEVICE_FAMILY = 1`）；模拟器只能验证界面 |
| 必需能力 | App Groups entitlement |
| 签名 | 支持 App Groups 的开发者证书或团队；免费 Apple ID 通常不行 |

低于 iOS 26 也能安装启动，但只剩本应用沙盒与自己的 App Group 可浏览。iOS 27 的系统容器入口只在 27 及以上显示。其他系统版本不宣称支持，只是会尝试并给出诊断。

## 功能

- 根路径：
  - 应用数据 `/private/var/mobile/Containers/Data/Application`
  - 应用扩展 `/private/var/mobile/Containers/Data/PluginKitPlugin`
  - 系统守护进程 `/private/var/mobile/Containers/Data/InternalDaemon`
  - App 组 `/private/var/mobile/Containers/Shared/AppGroup`
  - iOS 27：`/private/var/containers/Data/System`、`/private/var/containers/Shared/SystemGroup`
  - 本应用沙盒、Documents、App Group 根目录
- 应用数据/扩展/守护进程/系统组的父目录不可列举时，按 inode 扫描发现容器；一次扫描按文件系统分组遍历，同时匹配所有容器根路径，不会为每个入口重复全扫。
- 漏洞机制：启动后在后台尝试 hotd0g/blobswap 的 VoiceShortcuts 书签解析，优先拿整个 `/private/var/mobile` 根（PhotosFileProvider 相对穿越同样可达 Containers、Media、Library），失败再逐个尝试应用数据、扩展、App Group 根；成功时 `SandboxBroker` 对覆盖路径直接走 POSIX，不再逐容器 `worse_query`，也无需 App Group。索引扫描在根可列举时直接列出容器父目录，不再跑 inode 全量扫描；失败才回退 inode 扫描和 `worse_query`（仍需要 App Group）。blobswap 是公开 0-day，仅适合自签自用。诊断页显示 blobswap 根数量、容器扫描方式与回退状态。
- App 组和 iOS 27 系统路径优先直接列举父目录，失败时自动回退到 inode 扫描。
- 读取容器的 `com.apple.containermanager.identifier` 与 `.com.apple.mobile_container_manager.metadata.plist`，把 UUID 行显示成 bundle identifier；扫描后默认自动解析，也可在菜单手动重试或停止。
- 智能助手（可读写、敏感操作需确认、可后台继续）：首页“助手”内嵌原生 Swift Agent，直连 OpenCode Go 的 OpenAI 兼容接口，不需要服务器或 iSH。API Key 存 Keychain，模型从 `/models` 选择；请求带 `x-opencode-session`。模型元数据里的 `limit.context` 自动决定上下文窗口，`capabilities.reasoning.effort` 决定可选思考强度（自动/低/中/高/最大），强度以 `reasoning_effort` 发送。对话可通过 BGContinuedProcessingTask 在后台继续：每次提交用独立任务标识，后台进度条按时间与工具步骤持续推进并始终低于 100%；系统结束任务时显示“已暂停”而不是“Failed”，已完成的对话和工具结果原样保存，回到聊天页点“继续”从断点接着跑。网络请求超时放宽到 10 分钟（总 1 小时），等待思考/首字节不容易被误判失败。聊天窗顶部实时显示当前上下文 token 数与模型总上下文。没有工具步数限制；接近上下文上限时自动把较早对话压缩成摘要。助手会自行完成索引扫描，不必先手动打开“应用数据”。工具直接走 FileService/SandboxBroker：列出 App、查 App、列目录、stat、读文本、读 plist、搜索、测量容器大小，以及写入/编辑、新建文件夹、复制、移动、重命名、删除、列出备份、备份、恢复、清理扫描和清理执行。所有写入、删除、移动、重命名、恢复、清理等敏感操作都必须先通过原生确认 sheet；模型不能自行批准，文件内容当作不可信数据；文件片段会发给所选模型，首次使用请知情。
- 应用分组：从 LaunchServices CSStore 解析数据容器对应的顶层 `.app` 路径，把“应用数据”分成用户 App、系统 App、服务与扩展；默认只显示用户 App，顶部可切范围，“全部”里再按三类分 section。服务不会因为 `com.apple.` 前缀被误当成系统 App，扩展也不会混进用户列表。
- 容器行显示 App 名称与图标：iOS 27 的 LaunchServices API 不可用，名称解析 lsd 的 CSStore 数据库，再尝试 App bundle 里的 zh-Hans InfoPlist.strings，内置 Apple App 名称表用中文兜底。图标先试 UIKit 私有方法，再试 LSApplicationProxy 图标，再读 Bundle 图标，最后用按 bundle id 关键词生成的占位图标；缓存到 Application Support。
- 维护 → 清理缓存：安全模式只删 Library/Caches 与 tmp，标准模式再加日志、Saved Application State、SplashBoard；先按 App 汇总可释放空间，支持逐个勾选、全选/全不选、只看 50 MB/200 MB 以上，确认后删除并重建目录。清理完成后保留剩余列表，不用重新扫描。默认不含系统守护进程，需要单独开关。不含 Documents、App Group、系统容器。
- 备份与恢复：容器或其中任意文件夹可备份到 Documents/Backups；manifest 记录容器 identifier 与容器内相对路径，App 重装换 UUID 后按 MCM 查询或 identifier xattr 找回新容器，不依赖先打开列表。恢复前默认自动快照目标目录，快照失败会中止恢复；恢复为同名覆盖。
- 备份可在列表里导出 ZIP，或“导出全部备份”一次打包；备份放在应用自己的 Documents，删除 App 会一起消失。
- 首次启动有使用说明，写明 App Group 必须是专用组、首次扫描耗时、删除无回收站。
- 后台继续：iOS 26+ 的智能助手、备份、恢复、ZIP 打包、清理扫描通过 `BGContinuedProcessingTask` 继续运行，系统显示进度和停止按钮；同一时间只接一个任务，其余操作仍在前台执行。任务标识使用 `com.kestrel.worsefiles.continued.*` 通配，每次提交新建唯一标识。系统回收任务时一律以“已暂停/已结束 + 填满进度条”收尾，不把系统横幅标成“Failed”；助手保留断点，点“继续”重新提交后台任务。iOS 18–25 没有该 API，只在前台运行。
- 后台任务需要 `BGTaskSchedulerPermittedIdentifiers` 与 `UIBackgroundModes=processing`；强退 App 会取消任务，恢复默认仍有快照兜底。
- 文件操作：新建文件夹、重命名、删除、拷贝、剪切、粘贴、制作副本、导入（文件选择器）、分享（导出到临时目录后交给系统）、QuickLook 预览、2 MB 内文本编辑。
- 多选、全选、目录搜索、隐藏文件开关、按名称/日期/大小/类型排序、文件夹优先。
- 原生 NavigationStack 推入/返回动画和边缘右滑；面包屑从当前导航链开始，点任意一级直接弹回该层。
- 前台自动同步：回到 WorseFiles 时用 LaunchServices 枚举已安装 App/扩展的数据容器，直接补进或移出索引；inode 被卸载释放后又被新 App 复用也能发现。
- 每次同步会对索引里的容器路径做 lstat 校验，只剔除 ENOENT 的项；权限不足的路径保留。
- 诊断日志写入 Documents/WorseFiles.log，可复制、导出，也可在“文件”App 里直接取。
- 设置：App Group 自动检测、扫描后自动识别容器名称、隐藏文件、默认排序、inode 上限、缓存清理、句柄释放、诊断与日志。

## 安装（必须先重签）

发布页给的是未签名 IPA，不能直接装。签名同时决定了能不能用：

1. 准备一个包含 App Groups 的证书或团队。免费 Apple ID 通常没有该能力。
2. 新建一个只给 WorseFiles 用的 App Group，例如 `group.com.yourname.worsefiles`。不要和其他 App 共用：每次容器查询都会删除并重建该组的 `Library/Caches`。
3. 把 IPA 和 `App/WorseFiles.entitlements` 一起交给重签工具（SideStore、AltStore、ESign、Feather 或自己的 Xcode），并确认 App Group 真的写进签名。应用会从签名自动读取，不需要在应用内填写。
4. 装到 iPhone 后打开应用：首页顶部应为绿色“环境就绪”。黄色说明系统版本未完全验证或签名没有 App Group。
5. 更新时保持同一个 bundle id 和 App Group 重签再覆盖安装，应用容器与备份才会保留。证书过期或掉签后重签也遵循同一条。

签名有效期由证书决定；免费配置通常 7 天，付费开发者账号通常 1 年。到期后需要重新签名，数据仍在容器里，覆盖安装即可。

## 构建

### GitHub Actions

推送 `main` 后，`.github/workflows/build.yml` 在 macOS 15 runner 上安装 xcodegen、构建未签名 IPA，上传 `worsefiles-unsigned-<sha>` artifact。推 `v*` tag 会创建 release。签名需自己完成。

### 本地

```sh
brew install xcodegen
./scripts/build.sh
```

产物是 `WorseFiles-unsigned.ipa`，未签名。未签名 IPA 不携带已生效的 entitlements；用 SideStore/AltStore 或其他工具重签时，必须把 `App/WorseFiles.entitlements` 里的 App Group 一并授予，否则运行时会提示 App Group 不可用。

### Xcode

```sh
xcodegen generate
open WorseFiles.xcodeproj
```

在 target 的 Signing & Capabilities 里：

1. 选择自己的 Team。
2. 新建一个 App Group（Xcode 会注册到你的账号），例如 `group.com.yourname.worsefiles`。
3. 把 `App/WorseFiles.entitlements` 里的 group 改成自己的值，或保留默认。应用从签名里自动读取 App Group，不需要在应用内填写。用一个只给 WorseFiles 的 App Group，不要和其他 App 或扩展共用：每次容器查询都会删除并重建该组的 `Library/Caches`。
4. 把 `project.yml` 的 `PRODUCT_BUNDLE_IDENTIFIER` 改成自己唯一的 bundle id；如果已经生成过项目，直接改 target 的 Bundle Identifier。
5. 安装到 iPhone。App Group 由签名描述文件提供，运行时不会弹系统权限框。

应用启动后从自己的代码签名读取 App Groups entitlement，并在设置页显示检测结果。若显示不可用，检查重签是否真的授予了 App Group，而不是去改应用内字段。`worse_query` 在拿不到可用 group 时返回 `-1`。

## 使用

1. 打开“容器文件”。顶部状态显示 App Group 是否可用（从签名自动检测）；版本落在测试区间内才显示“环境就绪”。
2. 点“应用数据”。第一次需要 inode 扫描，进度条会显示当前区间；结果会写进缓存，之后打开先显示缓存，下拉刷新做增量扫描。
3. 扫描完成后会自动逐个读取容器标识，UUID 行会变成 bundle identifier；每个容器需要一次容器查询，所以名称是逐步出现的，可在进度条处停止。已有缓存重新打开根目录也会自动补齐名称，不需要重扫。
4. 长按或左滑文件行：信息、重命名、拷贝/剪切、制作副本、分享、删除；目录还能收藏。底部剪贴板条可粘贴到当前目录。
5. 右上角勾选图标进入多选；底部出现拷贝、剪切、删除、分享。
6. 右上角 `…` 有排序、隐藏文件、导入、收藏、手动识别容器名称、当前目录信息、导出当前目录。
7. 文件点击默认 QuickLook。文本文件可以用“文本编辑”修改，保存直接写回容器。
8. 进入目录和返回使用系统原生推入/返回动画，左边缘右滑也是原生返回；点面包屑任意一级会直接弹回那层。

删除会真实删除容器里的内容，没有回收站。先导出备份。

## 扫描与缓存

`pathleak` 的做法是从 1 开始暴力枚举 inode，用 `fsgetpath` 反查路径，再筛选父目录的直接子项。WorseFiles 把它拆成 40,000 个 inode 一块，用多核并行扫，并把上次扫描到的 inode 水位记在本地。

- 上限默认取“在 App 临时目录新建一个文件后的 inode”。这个值随设备变化，一般比容器目录的最新 inode 只多不少。
- 六个根路径共用一次 inode 遍历和同一个水位；第一个需要扫描的入口全扫，其余入口直接读结果。扫描结果保存在 Application Support/WorseFiles/catalog.json；设置里可清除扫描结果与名称缓存。
- App 回到前台时先同步已安装应用列表，再从上次水位做增量扫描；根目录视图通过通知自动刷新。
- 增量扫描只补 inode 高于水位的容器，不能覆盖 inode 复用；应用列表负责这一块，插件/守护进程仍由扫描补齐。
- 手动填写“inode 上限”会用它替代自动值；设置后下拉刷新会全量扫描 `1…N` 并重建该根路径缓存。填得太小会漏容器，填得太大只是更慢。
- inode 可能被复用；应用容器由 LaunchServices 列表兜底，插件与守护进程容器仍可能落在水位下，极端情况需要清除扫描结果再全扫。
- 已存在的缓存不会每次全量重扫；前台同步只补应用容器并校验失效项，完整的容器发现仍靠增量扫描或清除后全扫。
- 卸载后容器消失，下一次前台同步会用 lstat 把它从索引和名称缓存里剔除；SystemGroup 等无法 stat 的路径只在确认 ENOENT 时移除。
- 恢复需要目标 App 仍然安装；卸载后只剩备份，重装后按 bundle identifier 找回新容器路径再恢复。
- 清理与备份都不修改 App Group、系统容器；清理会重建被删的 Caches/tmp 目录，恢复不删除目标里备份之外的文件。

## 原理

`worse_query` 通过 `libsystem_containermanager` 创建 class 7（appGroup）查询，把 App Group 的 `Library/Caches` 换成指向目标路径的符号链接，让 containermanagerd 为解析后的目标签发 sandbox extension，再 `sandbox_extension_consume`。

WorseFiles 在它的外面加了两层：

- `SandboxBroker`：最多缓存 6 个扩展句柄，串行化查询，按 LRU 释放。所有文件操作都先确保目标（或父目录）的扩展已消费。
- `FileService`：单串行队列，避免扫描/粘贴/删除交错；导出到临时目录后再给 QuickLook 或分享面板，避免系统组件持有被回收的沙盒路径。

**重要副作用：** 每次调用都会删除并重建 App Group 的 `Library/Caches`。不要往这个目录放持久数据。WorseFiles 的缓存放在自己的 Application Support，不在 App Group。

## 边界

- 只访问 `worse_query` 能返回扩展的路径；`/var/containers/Bundle/Application` 不在范围内。
- 父目录扩展取决于系统版本与容器类型；失败时只能靠 inode 扫描发现子项。iOS 27 的 `/private/var/containers/Shared/SystemGroup` 父目录拿不到扩展，因此“系统组”改为扫描策略；能扫到子容器不等于父目录可列举。扫描发现路径也不等于一定拿得到扩展，进入失败会显示错误。
- 沙盒扩展可能按路径签发。读取、预览、导出单个文件时会分别尝试目标路径与父目录；目录递归复制/导出仍依赖目录扩展覆盖子树，失败会明确报错。
- 文本编辑上限 2 MB；超过时只读显示前 2 MB，保存禁用，避免截断。
- 预览和分享会把目标复制到 App 临时目录，大目录/大文件会占磁盘并耗时。
- 自动识别名称会对每个容器消费一次 sandbox extension；容器很多时会持续一段时间，可在设置里关闭或点进度条的停止。离开目录（推入子目录或返回主页）会暂停当前识别，回来再继续，避免多个根目录同时刷容器查询。
- 日志文件在应用自己的 Documents（不是 App Group），会保留历史并在 1.5 MB 时轮转；诊断页可复制/导出。
- App Group 由签名授予，应用只读取、不要求填写；没有该 entitlement 的签名无法使用容器路径。
- 没有网络、上传、越狱、内核利用或绕过签名。
- 不保证在所有 26.x/27.x 小版本上都能拿到扩展；`worse_query` 本身有版本窗口。

## 文件结构

```
App/        SwiftUI 界面、入口、设置、诊断、QuickLook/分享/文件选择器
Engine/     沙盒句柄、文件服务、inode 扫描、目录缓存、模型、排序
Bridge/     worse_query / pathleak 原文件，加 pathleak_range
Resources/  AppIcon、AccentColor
scripts/    build.sh
project.yml xcodegen 工程描述
```

## 常见问题

- 名称是英文或图标是占位图：iOS 27 的 LaunchServices 列表接口不可用，名称和图标只能靠 lsd 的 CSStore、Bundle 的 `InfoPlist.strings`、UIKit 私有图标接口以及占位图回退。到“诊断与日志”复制完整报告，里面的 `图标 <bundle>：api=… raw=… uikit=… proxy=…` 能看出卡在哪一级。
- 卸载重装后恢复提示找不到容器：应用会先向容器管理器要新路径，再按 identifier xattr 在数据容器里查找，最后才用缓存。如果仍失败，确认 App 已装好并打开过一次。
- 恢复会覆盖吗：会。默认先给目标目录做一份“恢复前快照”，失败可在备份列表里恢复快照；关闭该开关则直接覆盖。
- 备份在哪：应用自己的 `Documents/Backups`，可在“文件”App 查看。删除应用会一起删除，重要数据用“导出全部备份”带走。
- 清理后列表为什么还在：清理完成只移除已经清理的 App，其余目标继续显示；下拉或点刷新可重新扫描。
- 为什么系统版本显示未完全验证：只有 iOS 27.0.1 做过真机验证。其他版本可以尝试，诊断页会给出具体失败原因。
- 能上 App Store 吗：不能。使用了私有 API 和 App Group 容器逃逸，只适合自己签名安装。

## 许可

GPL-3.0。`worse_query` 与 `pathleak` © 2026 Taj C (forcequit)，GPL-3.0；`pathleak_range.m` 是 `pathleak.m` 的派生文件。完整声明见 `NOTICE`，许可证全文见 `LICENSE`。

与 Apple、forcequitOS 无隶属关系。仅供自己的设备、开发和调试使用。
