# 免费 iPhone 包与调试符号

请在新生成、已审阅并推送的公开打包分支根目录执行。使用已登录的 GitHub CLI、Python 3.10+ 和 OpenSSL 3+。打包前检查提交和工作流，运行完成后核对完整的制品清单及下载内容。

```sh
python3 -B Tools/request-check.py package
python3 -B Tools/request-check.py package --finish RUN_ID
python3 -B Tools/request-check.py package --verify RUN_ID
```

- 第一条会触发首次运行，并在本机等待完成。只会把本机生成的公开证书交给打包工作流。请勿提交任何密钥，也不要向输入框粘贴私钥。
- 第二条用于中断后恢复。提供原打包运行号，重新核对 IPA 和取回符号。独立取回运行已有结果时，追加 `--transfer EXPORT_RUN_ID`。不会再编译。
- 第三条只读复核运行和本机已归档的证据。隔离测试分支使用 `test-package`。全量验证使用 `full`。两者均不用于发布。其他测试模式保持原调用方式。
- 请使用脚本触发，避免缺少接收证书、符号丢失或重复编译。网络超时后先查看运行结果和已有制品。不要点重跑，也不要为纠正计数而删除制品。

### 交付内容

`package` 和 `full` 各自只有一个制品 `LayoLink-unsigned`，保留一天。原始 ZIP 只含 `LayoLink-unsigned.ipa`，不超过 20 MiB。设备包未签名，使用空的默认同步地址和公开客户端配置。分享扩展同次编译和保留符号，免费签名 IPA 不嵌入扩展。

同一次 Release 构建生成的 ChaoXi 和 StudioShare 符号在运行器上匹配 UUID、检查 DWARF，并对原符号 ZIP 加密。独立的 `symbols` 运行仅从该分支、提交、首次运行的缓存取回密文。它不编译应用。缓存可能被逐出。打包命令在确认密文、解密后的原 ZIP、两个 DWARF 的摘要，以及与设备二进制的 UUID 匹配并回读本机副本后才会报告成功。

本机归档放在 Windows 的 `%LOCALAPPDATA%\LayoLink\iOSDelivery\RUN_ID` 或其他平台的 `~/.local/share/LayoLink/iOSDelivery/RUN_ID`。该目录下有 `symbols.cms` 和 `receipt.json`。请同时保护和备份同级 `keys` 目录。仅有密文无法恢复。所有 GitHub 临时文件过期后，可继续在原机离线核验和导出。

```sh
python3 -B Tools/request-check.py recover --run RUN_ID --out /path/to/new-folder
```

输出为原始 `device-symbols.zip` 和 `receipt.json`。解压后可按崩溃记录中的 UUID 核对 `ChaoXi.app.dSYM` 或 `StudioShare.appex.dSYM`。损坏或不匹配时停止。禁止用其他编译的符号替代。打包和取回脚本均不会签发发布授权。
