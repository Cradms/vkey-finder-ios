# VKeyFinder

独立 iOS 工具工程：基于 [lostfnm/hotd0g](https://github.com/lostfnm/hotd0g) 的 PhotosFileProvider 路径遍历，只读查找引力域（`com.changan.uni`）App 容器中的蓝牙数字钥匙材料。

- 工程：XcodeGen，`name: VKeyFinder`，bundle id `io.github.aw1y2z.vkeyfinder`
- 部署目标：iOS 16.0（shim 的上游 README 写明受影响范围为 iOS 15.0–27.3 (RC)）
- 语言：SwiftUI（Swift 5 模式）+ Objective-C shim
- 构建：未签名，`CODE_SIGNING_ALLOWED=NO`
- 许可：GPL-3.0；`Hotd0gShim.h/.m` 与桥接头文件原样取自 hotd0g，Copyright (C) 2026 Simon Münch (lostfnm)

> 最新版本 v1.2.1 (4)：实测 v1.2.0 的 `hd_photos_grant` 对系统 Keychain 路径统一返回 `path must be under /private/var/mobile/Media or /private/var/mobile/Containers`，0 个 Keychain 文件可读。v1.2.1 在此基础上继续尝试：`hd_grant` 通用 bookmark、`hd_fid_grant` LocalStorage `fid=inode`，以及在 App 自己的 Documents（位于允许的 Containers 根下）创建指向 `/private/var/Keychains`、`/private/var/mobile/Library/Keychains` 与 `keychain-2.db` 的符号链接后再次调用三条授权路线；所有结果写入 `systemKeychainProbe` 的 `alternate-grant` / `symlink` 条目。
>
> Keychain 目录实现只在 `hd_photos_grant → hd_list → hd_read` 成功时读取 `keychain-2.db`、`keychain-2.db-wal`、`keychain-2.db-shm`、`keychain-2-debug.db` 及目录中的 plist/db/keybag 文件，原始文件以 base64 写入 `files`。即使读到 DB，其中 `data` 列仍需 `securityd` 的 class key 解密，明文抓取点是官方进程内的 `SecItemCopyMatching`。
>
> 已通过 Codemagic 真编译：v1.2.1 build `6b26545cce70f4d4142d56d3`，commit `b88a4e1e7e8cfc30df8211423b1c347623bf76ec`，全部步骤 success；`VKeyFinder-unsigned.ipa` 316,098 字节（SHA256 `91b5a3fa40d8c1aa051b0296f2d94fa4baf51213a00edc552f406573c4e0ece0`）。
>
> 上一版 v1.2.0：build `6b265026c2ce80faa6cb71a0`，303,078 字节（SHA256 `3288dd15f96206b29f3b2d7f00358bfe3f5f95c7ba945e71a5f81b213c5ba000`）。
>
> 上一版：v1.1.0 build `6b26343c486c01651ab229f2`，commit `f2f8da53f5`，`VKeyFinder-unsigned.ipa` 295,466 字节（SHA256 `7b2af22b4ac08f933e9bde72d45ba279623642b3c45541d20e281684d77c287e`）。
>
> v1.1 针对真实扫描结果更新：跳过 `Documents/Log/BluetoothKey` 等日志噪声；新增 `GdVKeyInfo` / rootKeyIndex / certSpin / usedCounts 等强特征；新增「导出关键文件」→ 将 Preferences、Application Support、Documents、store.db、AppGroup 原始文件以 base64 写入 `VKeyFinder-keyfiles.json` 并通过 ShareLink 分享，供离线解析 NSKeyedArchiver plist 与 SQLite。

## 功能

1. 点击「开始扫描」，在后台队列执行 `hd_connect()`。
2. 调用 `hd_photos_grant()` 访问 Application 根与 AppGroup 根。
3. 遍历 UUID 容器，用 `PropertyListSerialization` 读取 `.com.apple.mobile_container_manager.metadata.plist` 的 `MCMMetadataIdentifier`：
   - Application：精确匹配 `com.changan.uni`，同时容忍 `com.changan.*`，排序时优先 uni；
   - AppGroup：匹配 group id 含 `changan`，或按分隔 token 含 `uni`。
4. 根遍历被拒时，逐容器再次 `hd_photos_grant(containerPath)` 后读取 metadata。
5. 对命中容器递归枚举候选文件，按文件名、路径、扩展名与大小分级，读取并搜索关键字。
6. 结果列表支持展开、复制路径、复制单条、全部复制与系统分享；底部日志独立滚动。
7. **v1.1 导出**：点「导出关键文件」→ 后台只读读取命中容器的 Preferences / Application Support / Documents / store.db / AppGroup 文件，写出 `VKeyFinder-keyfiles.json`（base64 原文 + sha256 + 路径）；点「分享 keyfiles.json」发送，离线解析 `com.changan.uni.plist`（NSKeyedArchiver）与 `store.db`（SQLite）。
8. **v1.1 降噪**：`ext == log` 或路径含 `Documents/Log` / `log` 组件的文件计入 noiseSkipped，不再占 250 条结果；Google Engine/Geo 等无关小文件不再挤掉 AppGroup。

## 权限边界

按 hotd0g 上游 README：可读写以下根及其下 mobile 拥有的内容：

- `/private/var/mobile/Containers`
- `/private/var/mobile/Media`
- `/private/var/mobile/Library`

上游说明 Keychain、TCC、live Health 不在常规可读范围。本工具只调用 `hd_connect`、`hd_identity`、`hd_photos_grant`、`hd_list`、`hd_read`，没有写入调用，也不调用 Keychain API。v1.2 会对系统 Keychain 目录和 DB 路径发起只读授权/枚举/读取探测，并在导出 JSON 中记录 `grantOK/listOK/errno/readOK`；这把「hotd0g 是否真的能越界读 Keychain 文件」从文档结论变成设备实测结果。明文条目仍由 `securityd` 控制。

## 扫描策略

| 限制 | 值 |
|---|---|
| 递归深度 | 9 |
| 全局目录访问 | 2500 |
| 每容器候选文件 | 6000 |
| 单次 `hd_read` 分块 | 256 KB |
| 普通文件读取上限 | 2 MB（分段读前缀） |
| SQLite 读取上限 | 文件 `≤ 8 MB` 时读全；`> 8 MB` 时读前 2 MB |
| 全局读取预算 | 192 MB |
| 结果条数 | 250 |
| 每条片段数 | 8 |

- 跳过符号链接、常见图片/视频/音频/字体/压缩包/代码 bundle；`.app`、`.framework` 等目录不进入。
- 候选优先级：`Library/Preferences`、`Library/Application Support`、`Documents`、数据库扩展名、关键字文件名、普通候选扩展名、小文件；Caches/WebKit 降权。
- 关键字大小写不敏感：`chanvk1`、`wrapkey`、`privkey`、`kcom`、`discval`、`krindex`、`cywallid`、`personid`、`vkey`、`cywall`、`store.db`，另含 `keyComDeriveData`、`privateKey`、`vkey_store`、`cywall_store`、`dk_vkey`、`dk_share_key`、`rkindex`、`serialNumber`、`userIdHashData`、`dk_share_device`、`ble_target`。
- 原始字节搜索覆盖 JSON / XML / SQLite / 文本；plist（XML 或 binary）额外用 `PropertyListSerialization` 解析并递归展开 key、string、number、data（可打印文本或 hex）。
- 片段截取命中位置前后约 48/96 字节，转成可打印上下文并截断到 260 字符。
- `likelyKeyMaterial` 是启发式：`chanvk1`、多个强字段、强字段与文件名/路径叠加、`vkey` 与 `cywall`/`discval`/`krindex`/`store.db` 组合等。命中不等于有效材料，需人工复核并通过 CHAN-Panel 导入验证。
- 任一上限触发或大文件只读前缀时 `truncated=true`，状态卡显示「部分读取」。

## 状态提示

| 状态 | 含义 |
|---|---|
| 连接失败 · 系统已修复或不受影响 | `hd_connect()` 未取得可用 XPC 代理（control 无回复/代理为空） |
| 容器入口不可用 · Photos 路径未授予访问 | `hd_connect` 成功，但 Application / AppGroup 根均未枚举，PhotosFileProvider 路径可能已修复或系统不受影响 |
| 未找到引力域容器 | metadata 中未发现 `com.changan.uni` / `com.changan.*`；App 未安装、容器不可见或 metadata 不可读 |
| 找到引力域容器，但未命中材料 | 容器可读并已扫描，0 条结果；钥匙可能在 Keychain，hotd0g 读不到 Keychain |
| 找到候选命中 · 需人工复核 | 有弱命中，强特征不足 |
| 找到疑似数字钥匙材料 | 有 `likelyKeyMaterial` 条目；提示整理为 `CHANVK1` / `vkey.*` 并导入 CHAN-Panel |

## 构建

### 本地 macOS / Xcode

```bash
cd vkey-finder-ios
brew install xcodegen
xcodegen generate --spec project.yml
xcodebuild -project VKeyFinder.xcodeproj -scheme VKeyFinder -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  build
```

打包：

```bash
APP=$(find build -name "VKeyFinder.app" -type d | head -1)
rm -rf Payload VKeyFinder-unsigned.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qry VKeyFinder-unsigned.ipa Payload
```

工程配置要点：

- `project.yml` 的 `sources` 保留整个 `VKeyFinder/` 目录（仅排除 `Info.plist` 与 `Bridging-Header.h`）：XcodeGen 会把 `Hotd0gShim.m` 放入 Compile Sources，把 `Hotd0gShim.h` 放入 Headers。
- `SWIFT_OBJC_BRIDGING_HEADER: VKeyFinder/Bridging-Header.h`
- `CLANG_ENABLE_OBJC_ARC: YES`、`CLANG_ENABLE_MODULES: YES`
- `GENERATE_INFOPLIST_FILE: NO`，使用手写 `VKeyFinder/Info.plist`
- `SWIFT_VERSION: 5.0`、`SWIFT_STRICT_CONCURRENCY: minimal`
- `CODE_SIGNING_ALLOWED: NO`、`CODE_SIGNING_REQUIRED: NO`、空 `DEVELOPMENT_TEAM`

### Codemagic

工作流 `vkeyfinder-unsigned`（见 `codemagic.yaml`）：

1. `brew install xcodegen`
2. `xcodegen generate --spec project.yml`
3. `xcodebuild ... CODE_SIGNING_ALLOWED=NO ... build`，tee 完整日志，并打印 `error:` / `fatal error:` / `BUILD FAILED` 汇总
4. 将 `.app` 放进 `Payload/`，生成 `VKeyFinder-unsigned.ipa`
5. artifacts：`VKeyFinder-unsigned.ipa`、`build/xcodebuild.log`

未签名 IPA 安装到测试设备前，需要自备签名证书/描述文件或侧载工具完成重签。

## 文件清单

```text
vkey-finder-ios/
├── project.yml
├── codemagic.yaml
├── README.md
├── LICENSE                         # GPL-3.0，原样保留
└── VKeyFinder/
    ├── Info.plist
    ├── Bridging-Header.h           # 原样取自 hotd0g
    ├── Hotd0gShim.h                # 原样取自 hotd0g
    ├── Hotd0gShim.m                # 原样取自 hotd0g
    ├── VKeyFinderApp.swift
    ├── Models.swift                # ScanStatus / FinderResult / ScanLimits / 导出格式
    ├── VKeyScanner.swift           # 后台扫描引擎
    ├── FinderViewModel.swift       # @MainActor ObservableObject
    └── ContentView.swift           # 深色科技风 SwiftUI
```

## 真机验收（待执行）

1. 在受影响范围内的测试设备上安装官方引力域 App，登录并至少打开一次（已开通数字钥匙时覆盖最完整）。
2. 用自备签名重签 `VKeyFinder-unsigned.ipa` 并安装，保持 App 在前台，点「开始扫描」。
3. 查看日志：`hd_connect ok=true`、`hd_photos_grant Application 根`、`hd_list ... entries=`、`Application metadata 命中: com.changan.uni`（或 AppGroup 命中）。
4. 按状态卡处理：
   - 连接失败：系统可能已修复/设备不在影响范围，换设备复测；
   - 容器入口不可用：看 `hd_photos_grant` 的 `ok/state/token/error`；
   - 未找到容器：确认官方 App 已安装并启动过；
   - 找到但无命中：重点转向 Keychain / 安全硬件 / 运行内存等另路，并查看日志的截断/失败计数；
   - 疑似材料：展开结果，复制路径与片段，整理为 `CHANVK1` / `vkey.*` 后导入 CHAN-Panel。
5. 在 CHAN-Panel 中确认导入成功，再以实际 BLE 预认证/握手结果判断材料可用性；本工具不执行密码学验证。

## 归属与许可

- 上游：`lostfnm/hotd0g` — *hotd0g, a sandbox escape for iOS 15.0 to 27.3 (RC)*，Copyright (C) 2026 Simon Münch (lostfnm)。
- `VKeyFinder/Hotd0gShim.h`、`VKeyFinder/Hotd0gShim.m`、`VKeyFinder/Bridging-Header.h` 原样保留，未改动逻辑。
- 本工程整体按 GNU General Public License v3.0 分发，完整条款见 `LICENSE`。
- 详细原理、字段分析、验收记录与编译风险见 `_logs/vkey_finder_notes.md`。


## v1.1 导出文件的离线解析

把手机上分享出的 `VKeyFinder-keyfiles.json` 交给 `tools/parse_vkey_dump.py`：

```bash
python tools/parse_vkey_dump.py VKeyFinder-keyfiles.json ./dump-parsed
```

生成 `summary.txt`、`plist_dump.txt`（NSKeyedArchiver 递归展开）、`sqlite_dump.txt`（表结构+行）、`key_hits.txt`（wrapkey/privkey/kcom/discval/krindex/cywallid/personid/GdVKeyInfo 等命中）与 `files/` 原始文件。
