# 叠应在线更新与免费续签

第 38 版没有检查更新入口。第一次请手动覆盖安装 0.9.2（39）或更新版，以后由叠应发现新版，由 SideStore 下载、重签和安装。每日刷新只延长已安装版本的签名有效期。免费账号需在七天有效期内持续刷新，iOS 可能要求解锁或前台确认，无法保证无人值守。

## 先保护旧数据

1. 在旧版中完成 NAS 同步，确认另一端能看到最近的修改。另存一份可恢复的本地导出或设备备份，核对未传记录、附件和草稿。待传或有冲突时先解决。仅有同步副本无法保证恢复所有本机内容。
2. 保存旧安装方式、签名团队和版本信息。原始 Bundle ID 仍为 `com.chengslog.chaoxi`。SideStore 重签可能改变实际应用标识、App Group、钥匙串访问组或证书。尽量沿用原 Apple 账户、团队与标识，不选克隆、改 ID、卸载或删除数据。更换签名工具即使账户相同也可能出现两个图标、无法覆盖或要求重新配对。吊销证书还可能影响其他自签应用。
3. 若提示删除旧版、团队不符或需要撤销不明证书，先停下。新图标显示空库时不要初始化 NAS 或上传空数据，保留原图标，用原安装方式恢复访问，核对备份后再迁移。覆盖成功后核对版本、今天的任务、投资手记、草稿和同步状态再继续使用。

## 首次设置

按 [SideStore 准备工作](https://docs.sidestore.io/docs/installation/prerequisites) 和 [安装步骤](https://docs.sidestore.io/docs/installation/install) 操作。

1. iPhone 接入 Wi-Fi，安装 LocalDevVPN 并允许添加 VPN 配置。使用可信电脑的 iloader，通过 USB 连接已解锁手机，点信任，选择 Install SideStore (Stable)。首次安装和配对需要电脑，日常刷新一般不需要。仅在本机官方工具中完成 Apple 登录和双重认证。不要把账号密码、验证码、配对文件、证书交给叠应、NAS、构建平台或他人。
2. 在「设置 → 通用 → VPN 与设备管理」信任自己的开发者，在「隐私与安全性」启用开发者模式并按提示重启。连接 LocalDevVPN，打开 SideStore，用同一账户登录，在 My Apps 点 SideStore 右侧天数完成首次自刷新。先确认 SideStore 能重新打开。
3. 连接 Wi-Fi 和 LocalDevVPN，在 My Apps 点 + 选择可信的第 39 版 IPA。确认是原应用后覆盖。若使用源，也可在 Sources 的 + 中添加 NAS 生成的源地址。首次安装后检查两项剩余天数。LocalDevVPN 用于本机签名通信，不能提供远程 NAS 访问。若与远程接入 VPN 冲突，回 NAS 所在网络操作，或先下载 IPA 到「文件」，再切换 VPN 导入。

## 发现与安装新版

已启用 NAS 配对时，打开应用、回到前台或停留在空闲首页时会检查，间隔约 15 分钟。编辑、锁定、同步暂停等场景会推迟自动请求。「稍后」或下滑关闭将同一版本推迟 24 小时，更高版本不受影响。「设置」底部的「检查更新」可立即复查。无发布、旧 NAS、离线、鉴权失败或内容异常不影响同步。手动检查会显示原因或提示。

- 「立即更新」使用 `sidestore://install?url=…`，「添加到 SideStore 源」使用 `sidestore://source?url=…`。已核对[官方 URL 说明](https://docs.sidestore.io/docs/advanced/url-schema)、[0.6.4](https://github.com/SideStore/SideStore/blob/0.6.4/SideStore/DeepLinks/URLHandler.swift) 和 [0.7.0-alpha](https://github.com/SideStore/SideStore/blob/0.7.0-alpha/SideStore/DeepLinks/URLHandler.swift)。打开应用只代表系统交接成功，仍需在 SideStore 核对来源并确认。未安装时先按安装指南操作。若已打开但没有弹窗，回叠应复制源地址手动添加，或下载 IPA 手动导入。
- SideStore 0.6.4 稳定版要求应用已启用并关联源。直接导入 IPA 后若未关联，添加源并核对应用是否匹配，仍未关联时用「立即更新」或手动覆盖。叠应自身能识别同版更高构建号，SideStore 稳定源不会仅因构建号变化提示更新。后续发布必须同时递增三段营销版本和构建号。
- [官方源格式说明](https://docs.sidestore.io/docs/advanced/app-sources)提醒避免误用公证字段。核对 0.6.4 的 [StoreApp 解码](https://github.com/SideStore/SideStore/blob/0.6.4/AltStore/Core/Model/StoreApp.swift#L469-L495)和[普通源检查](https://github.com/SideStore/SideStore/blob/0.6.4/SideStore/Core/Operations/StandaloneOperations/FetchSourceOperation.swift#L221-L225)后，服务端 4402c15 的普通源可保留字符串 buildVersion，不要设置 marketplaceID。更新判断见 [InstalledApp.hasUpdate](https://github.com/SideStore/SideStore/blob/0.6.4/AltStore/Core/Model/InstalledApp.swift#L120-L167)。
- SideStore 必须能够直接访问源、图标和 IPA。返回的源与 IPA 链接须和配对地址同 HTTPS 主机及端口，使用有效可信证书。若 NAS 配置专用下载能力链接，应视为私密地址，避免分享、截图或记录完整 URL。复制源仅写入本机剪贴板，有效五分钟。禁止在这些地址和更新说明放同步令牌、发布令牌或 Apple 凭据。

## 在 iPhone 手建每日续签，不外发快捷指令签名

全程用手机「快捷指令」新建，无需导入文件、生成共享链接或运行 Mac 的签名命令。先完成上文的 SideStore 首次配对、自刷新和叠应安装，在可用 Wi-Fi 下确认两项均出现在 My Apps。此方式避免把快捷指令文件送交 Apple 签名验证，但 SideStore 续签应用本身仍需联网访问 Apple 开发者服务。系统自身的 iCloud 快捷指令同步取决于个人设置。不要在动作中写入密码、令牌或配对文件。

**最少只需一条快捷指令。** 在「快捷指令」点右上角加号，命名为「叠应每日续签」。每次点「搜索操作」，按下表顺序添加。无需创建下方可选模板使用的子快捷指令。

| 顺序 | 搜索的操作 | 选择或填写 |
| --- | --- | --- |
| 1 | 设置 VPN | 连接，点 VPN 名称并选择本机 LocalDevVPN |
| 2 | 等待 | 5 秒，若连接建立较慢可延长 |
| 3 | SideStore | Refresh All Apps（刷新所有应用），确认来自独立版 SideStore。找不到时先启动 SideStore 并登录，再重开快捷指令 |
| 4 | 等待 | 10 秒，给后台刷新留时间。这段等待不能证明刷新完成 |
| 5 | 设置 VPN（可选） | 断开 LocalDevVPN。首次试运行先省略，若仍在后台刷新，保留手动断开 |
| 6 | 显示通知 | 刷新动作已返回，请核对 My Apps 中的到期日 |

选择 [SideStore 的刷新动作](https://github.com/SideStore/SideStore/blob/0.6.4/AltStore/Intents/App%20Intents/RefreshAllAppsIntent.swift)会请求刷新符合条件的应用，可能包括其他侧载应用。它不会安装新版或自动续期个人开发者账号。不要自动关闭 Wi-Fi。依赖其他 VPN 的设备先确认切换不会中断重要连接。

### 设置时间、提醒和恢复

1. 解锁手机，轻点播放键试运行并批准必要权限。等待完成，在 SideStore → My Apps 核对 SideStore 和叠应两项的到期日。若系统请求继续在前台操作，先完成该步骤。
2. 打开「快捷指令 → 自动化 → +」，选「特定时间」，选择每天、立即运行，指定「叠应每日续签」。若系统先显示「新建空白自动化」，加入「运行快捷指令」并选择该名称。旧系统可关闭「运行前询问」。
3. 可先将触发时间设为两分钟后，锁屏试一次，再改到每天 09:00 或通常已连接 Wi-Fi 的时间。按系统版本开启运行通知和允许锁定时运行。系统调度、网络、双重认证和前台确认都可能中断自动化。参见 [Apple 自动化指南](https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/ios)。
4. **失败提醒**。允许快捷指令、SideStore 和提醒事项通知。刷新抛错可能中断后续动作，系统可能弹出自动化失败。另设独立的每天 09:15 重复提醒「核对 SideStore 和叠应剩余天数，没收到完成通知或不足 3 天就立即手动刷新」。这条兜底提醒即使自动化没有启动也能触发。动作返回不证明刷新成功，以 My Apps 为准。验证时可在尚余多日时暂停自动化一次，确认独立提醒仍到达，再恢复。
5. **恢复**。先检查 Wi-Fi、LocalDevVPN、手机解锁状态、系统时间和 SideStore 登录。在 My Apps 手动刷新两项，必要时重新登录。若配对失效，按[更换配对文件](https://docs.sidestore.io/docs/advanced/pairing-file)用 USB 接电脑，iloader 中 Delete Stored Pairing，重新信任设备，再 Manage Pairing File → SideStore → Place。若 SideStore 已过期，优先用原账号和团队经 iloader 覆盖修复 SideStore，重新配对、自刷新，再刷新叠应。避免删除旧应用。恢复后核对数据、到期日、VPN 状态和次日自动化记录。

### 可选快捷指令模板

Windows 环境只能生成未签名模板，无法验证 iPhone 导入。最短路径是照上面两步手建。也可在自己的 Mac 上执行以下命令。[Apple 签名工具](https://support.apple.com/en-eg/guide/shortcuts-mac/-apd455c82f02/mac)会把模板提交 Apple 验证。模板没有设备 ID、账户、令牌或已绑定的 VPN。

```sh
python3 Tools/refresh-shortcut.py Daily.unsigned.shortcut
shortcuts sign --mode anyone --input Daily.unsigned.shortcut --output Daily.shortcut
```

只有导入模板才需要另建一条「SideStore 刷新全部」，其中仅添加 SideStore → Refresh All Apps。再把签名后的 Daily.shortcut 传到手机打开，检查每个动作，重选两处本机 LocalDevVPN 和运行目标。每天的个人自动化与兜底提醒需在手机上配置。若系统拒绝签名或导入，按手建步骤即可。

## 构建与发布

参见[本地构建与手动验证](Verification.md)。公开工作流仅构建未签名包。请在独立的受信环境管理签名和发布，不要将公开仓库的作业连接到内网运行器。公开分发二进制时须一并遵守 [AGPL 第 6 条](LICENSE)，提供对应源码并保留第三方许可。
