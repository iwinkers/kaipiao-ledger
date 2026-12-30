# 少年先生的会计助手（KaipiaoLedger）

原生 macOS（SwiftUI）公司开票/税务信息台账，由《公司信息.xlsx》导入，共 48 家公司。
支持搜索、一键复制、密码掩码、多联系人/多账号管理、增删改，启动需 Touch ID 或开机密码。

## 功能

- 侧边栏按序号列出全部公司，支持按名称、联系人、手机号、税号、账号、海关代码、备注等全局搜索。
- 详情分区展示：联系人、税务信息（税号 / 国税密码 / 个税密码）、账号与其他（开户行、邮箱、海关代码、平台/政务密码等）。
- 密码类字段默认掩码，可点眼睛显示；任意值一键复制。
- Excel 九列原始字段（含补充行）保留在加密库并参与搜索；1.0.1 起详情页不再展示「原始表格记录」折叠区。
- 支持新增、编辑、删除公司；联系人、账号条目可动态增删。
- 启动身份验证（Touch ID / 开机密码），可随时点左下角锁立即锁定。

## 数据与安全

- 业务数据以 **AES-256-GCM** 加密后存于：
  `~/Library/Application Support/KaipiaoLedger/vault.dat`
- 256 位主密钥存于**钥匙串**（Keychain，`com.iwinkers.ledger.vault`），不落盘到数据文件。
- 数据仅保存在本机，不上传、不联网。
- 注意：若删除 App、清除钥匙串或丢失系统密码，`vault.dat` 将无法解密。后续建议增加「用自定义密码导出加密备份 / 恢复」功能。

## 从 Excel 重新生成内置数据

`Resources/seed.json` 仅在**首次启动且不存在 vault.dat** 时导入。App 内的后续修改都写入加密库，
不会被 seed 覆盖。若要让一份新的 Excel 成为全新初始数据：

```bash
python3 tools/import_excel.py "/路径/公司信息.xlsx" Resources/seed.json
# 然后删除旧加密库（会清空 App 内已做的修改）：
rm -f "$HOME/Library/Application Support/KaipiaoLedger/vault.dat"
```

解析脚本会自动归组多行公司（多名联系人、海关代码、邮箱、政务/平台密码、别名等），
并为每家保留 `rawRows` 原始行。

## 构建

依赖 Xcode 15+ 与 XcodeGen：

```bash
xcodegen generate
xcodebuild -project KaipiaoLedger.xcodeproj -scheme KaipiaoLedger \
  -configuration Release -derivedDataPath build/release \
  CODE_SIGNING_ALLOWED=NO build

# 用本机开发证书签名：
codesign --force --sign "Apple Development: <你的证书>" \
  build/release/Build/Products/Release/KaipiaoLedger.app
```

Debug 构建带 `-uiTestUnlock` 启动参数时可跳过系统验证，仅用于自动化检查；Release 不含该入口。

### 发布去数据化安装包

```bash
tools/build_release.sh --install
```

脚本会 Release 编译、**从产物中删除 `seed.json`**、重签名并校验，打出
`dist/少年先生的会计助手-<版本>.zip`；带 `--install` 时用 `rsync --delete` 镜像覆盖到 `/Applications`
（不触碰 `~/Library/Application Support/KaipiaoLedger/vault.dat`）。对外发布的 zip 必须经此脚本产出，
切勿直接压缩仍含 `seed.json` 的构建目录。

### 应用搭自动更新

`Info.plist` 声明 `GHUpdateRepo = iwinkers/kaipiao-ledger`，「应用搭」据此走 GitHub Releases 通道：
发布 `vX.Y.Z` 形式 tag 的 Release 并上传 `.zip` / `.dmg` 附件即可被识别（附件优先级 dmg > pkg > zip）。
应用搭使用**匿名** GitHub API，因此仓库需可公开访问；私有仓库无法被其检测更新。

> Release 附件名用 ASCII（如 `KaipiaoLedger-<版本>.zip`）：实测通过 API 上传中文文件名时，非 ASCII 字符会被 GitHub 清洗成 `-<版本>.zip`（Release 标题/正文的中文不受影响）。zip 内的 `少年先生的会计助手.app` 仍是中文名，不影响安装与应用搭按 `.zip` 后缀识别。本地 `dist/` 产物可保留中文名，上传前改成 ASCII 即可。

## 数据与隐私

- 真实公司数据来自 `Resources/seed.json`（仅首次启动导入）以及运行期加密库 `~/Library/Application Support/KaipiaoLedger/vault.dat`。`seed.json` 含税号、密码与银行账号，**不纳入 git，也不随公开发布的安装包分发**。
- 克隆仓库后可直接构建：缺少 `seed.json` 时 App 以空库启动，可通过 iCloud 同步取得数据，或自行放置 `Resources/seed.json`（结构参考 `tools/seed.example.json`，可用 `tools/import_excel.py` 从原始 Excel 生成）。

## iCloud 同步（1.1.0 起）

- 同步文件：`~/Library/Mobile Documents/com~apple~CloudDocs/少年先生的会计助手/ledger-sync.vault`（非沙盒直接访问 iCloud Drive，与「少年先生的电台」同一方案，无需额外能力）。
- 端到端加密：首次开启由用户设置同步密码，经 PBKDF2-HMAC-SHA256（200000 次 + 32 字节随机 salt）派生 AES-256-GCM 密钥；云端只存密文信封，密码仅保存在本机钥匙串（`sync-password-v1`，ThisDeviceOnly），不上传、不随 iCloud 钥匙串跨机。其他 Mac 首次开启时需输入同一同步密码。
- 合并口径：以公司稳定 UUID 为主键，按条目 `updatedAt` 最后修改时间新者胜，远端新增取并集；编辑后约 2.5 秒防抖推送，解锁、回前台与手动按钮也会同步。
- 删除语义：删除只在本机生效并记录本机墓碑（防止旧快照把该条目合并回来），**不向其他 Mac 传播删除**；若另一台设备在本机删除之后又编辑了该条目，会作为新版本重新接受。
- 加解密自测：`xcrun swiftc` 联合编译 `Services/CloudSync.swift`、`Services/KeychainStore.swift` 与 `tools/ciphercheck/main.swift` 后运行，覆盖往返、错误密码与篡改拒绝。

## 应用内更新（1.2.0 起）

点击侧边栏品牌区的**版本号**即可检查更新：发现新版后展示更新说明，可一键下载安装。更新器（`Services/AppUpdater.swift`）走 GitHub Releases，国内下载按「gh-proxy 镜像 → 直连」换源，并依次校验附件 SHA256、bundle id、版本号与代码签名；安装时由独立脚本在本进程退出后完成「暂存 → 备份旧版 → 替换 → 去隔离属性 → 重启」。当前 App 装在用户可写的 `/Applications`（属主为当前用户），无需管理员授权；若安装目录不可写，会提示前往发布页手动更新。

## 版本

- 1.5.6：修复侧边栏栏目区被垂直居中的问题，品牌头、搜索框与栏目行恢复顶部对齐；公司信息三栏与税费计算器两栏布局保持贴顶铺满。
- 1.5.5：侧边栏新增「计提税费计算器」，输入销项税额、进项税额、产品销售收入、上月留抵，自动计算应纳税额、税负率及城建税（7%）、教育费附加（3%）、地方教育附加（2%）；全额四舍五入到分、减半截断到分，口径与计提税费工作表一致；计算器页铺满主区域。
- 1.5.4：列表栏顶部「公司信息」改为大标题；详情页联系人、税号、密码、账号等内容字号整体放大；「立即锁定」移到品牌头右侧，「新增公司」移到列表标题右侧；两栏大标题顶部对齐平齐。
- 1.5.3：设置面板 iCloud 相关文案由「iCloud Drive」改为「iCloud 云盘」。
- 1.5.2：设置面板调整分区顺序，「iCloud 同步」移到「软件更新」之前。
- 1.5.1：公司列表行名称字号调大（17pt 半粗），行高舒展，便于在列表中快速辨认公司。
- 1.5.0：设置新增「安全」分区，可选择打开 App 时每次验证、8 小时内免密或 24 小时内免密；免密从上次通过系统验证起算且不续期，手动锁定后仍需立即验证，宽限时间仅存本机钥匙串、不随 iCloud 同步。
- 1.4.1：公司列表行精简为仅显示公司名称，移除联系人/电话副标题与别名展示（信息仍可搜索、在详情页完整查看）。
- 1.4.0：公司列表改为按复制使用频率排序（次数 → 最近使用 → 原始序号兜底），移除列表与详情页的序号显示；使用统计按设备分桶独立存储并随 iCloud 加密同步，多机计数合并、不覆盖公司资料修订。
- 1.3.0：设置新增「软件更新」分区（自动检查开关、当前版本、手动检查/立即更新、上次检查时间）；启动后按开关静默检查，发现新版本时侧边栏版本号显示常驻下载徽标；下载安装仍需用户确认，不自动退出。
- 1.2.1：设置面板中「iCloud Drive 可用」与「上次同步时间/同步进度」合并为同一行，去掉重复状态图标。
- 1.2.0：点击侧边栏版本号检查并安装更新（GitHub Release + 镜像下载 + 校验 + 退出替换重启）。
- 1.1.2：声明应用搭更新源 `GHUpdateRepo`；新增去数据化发布脚本 `tools/build_release.sh`；缺少内置 `seed.json` 时改为空库启动而非报错。
- 1.1.1：第一栏（品牌 / 搜索 / 公司信息）宽度固定为 280pt，不再可拖拽分隔条改宽。
- 1.1.0：侧边栏改为与「少年先生的电台」一致的品牌头（App 图标 + 名称 + `版本号 (build)`）、玻璃搜索框与「公司信息」栏目；点击左上角图标打开设置面板，可调节侧边栏不透明度（0 纯毛玻璃～100% 实底）；新增 iCloud 端到端加密同步（按条目最后修改合并，删除仅本机生效）。
- 1.0.3：新增浅/深双主题 App 图标，采用 Icon Composer（`AppIcon.icon`）原生外观变体，Finder / 启动台 / Dock 随系统外观自动切换；图标由 `tools/make_icons.py` 从设计稿生成。
- 1.0.2：应用更名为「少年先生的会计助手」（bundle id 与数据目录不变，数据与钥匙串无缝延续）。
- 1.0.1：移除详情页底部「原始表格记录」折叠区（原始字段仍保留在加密库并参与搜索）。
- 1.0.0：首版，导入 48 家公司，搜索 / 复制 / 增删改 / Touch ID + 加密存储。
