# 叠应 LayoLink

叠应的 iOS 客户端。

2026-12-25 测试分支新增助手、分账核对和分享扩展。模型连接需自行配置，测试使用合成数据。

## 构建

用 Xcode 打开 `ChaoXi.xcodeproj`，选择 `ChaoXi`。在装有 iOS 模拟器、Python 3 和 Node.js 的 Mac 上运行 `bash Tools/check-mac.sh` 完整验证。真机安装需自行签名。

[验证说明](Verification.md) · [使用指南](docs/Guide.md)

## 许可证与品牌

Copyright © 2026 叠应 LayoLink 项目贡献者。除明确注明的第三方内容外，本项目自有源代码、脚本和原创美术按 [GNU Affero General Public License 第 3 版](LICENSE) 授权，仅限该版本（SPDX `AGPL-3.0-only`）。本软件按原样提供，不附带担保。分发修改版时请保留许可和版权说明，标明修改及日期。向网络用户提供修改版服务时，请按第 13 条显著提供免费获取对应源码的途径。

叠应、LayoLink 及其标志的商标和品牌权利由原权利人保留。软件许可不授予以官方名义推广或暗示背书的权利。第三方名称归各自权利人所有。

- `Resources/Assets.xcassets/cx-*` 中的 Lucide 图标及 Feather 衍生图标沿用 [ISC 和 MIT 原文](LICENSE-lucide.txt)，分发时保留相应声明。应用内随包附带许可证副本。
