# Android 内测更新

发给首批内测用户的安装包需包含更新入口。构建该版本时传入 `--dart-define=ANDROID_UPDATE_MANIFEST_URL=你的静态清单HTTPS地址`。留空时，App 跳过更新检查。清单与安装包放在独立于登录和业务 API 的同一 HTTPS 来源；静态托管须支持 GET、HEAD，直接返回文件。

## 在本地准备下一次更新

保存已经发给内测用户的 APK 作为比对样本。为下一版增加 Android versionCode，使用相同包名和受信任的发布签名。已有签名安装包后，在项目根目录运行以下 PowerShell 命令。输出目录可自行指定，脚本只准备本地文件。

```powershell
.\android\prepare_update.ps1 -Apk '.\next.apk' -ReferenceApk '.\previous.apk' -OutputDirectory '.\build\android-update' -Notes '本次更新的简短说明'
```

脚本用 Android SDK Build Tools 核验签名并读取包名、版本和适用设备，校验版本递增，生成带有版本、摘要的 APK 文件名与 `latest.json`。没有上一版样本时，可用 `-ExpectedPackageName` 与 `-ExpectedSignerSha256` 取代 `-ReferenceApk`，传入由开发者独立留存的包名和签名证书 SHA-256。签名轮换需单独验证 Android 签名谱系与目标设备。

## 发布与验证

1. 用户确认发布后，先上传输出目录中的 APK。保留文件名，验证其 HTTPS 地址可直接下载，并核对大小和 SHA-256。
2. 最后将同目录下的 `latest.json` 发布到客户端配置的地址。对清单启用缓存重新验证；新 APK 使用新文件名。暂时撤回推送时，可将清单恢复到上次已验证版本，设备只提示高于本机的版本。
3. 在内测设备上打开或切回 π。选择「稍后」可继续使用，选择「下载并安装」可看到下载进度。首次安装按系统提示授予该来源安装权限。中断可重试，取消系统安装会回到原页面。
4. 用设备的实际安装版本核对更新结果，并验证原账号的本地资料可读。旧包尚无更新入口时，首次通过受信任的内测渠道分发。

也可以在 π 的「设置 → 关于 π」中查看实际版本和手动检查更新。手动检查和自动提示共用清单验证、下载与系统安装流程。

## 站内产品消息

产品消息暂缓开放。以下为启用时使用的清单配置与发布步骤。

产品消息使用独立的 HTTPS 清单。默认在更新清单所在目录读取 `product-messages.json`。可使用 `--dart-define=ANDROID_PRODUCT_MESSAGES_URL=https://你的正式地址/product-messages.json` 单独配置。静态托管需直接返回 UTF-8 JSON，客户端读取时无需账号凭据，并要求 HTTPS 无重定向。以下为清单示例。

```json
{
  "messages": [
    {
      "id": "release-1.0.1",
      "title": "π 1.0.1 更新说明",
      "body": "改进了知识库和伴读的使用体验。",
      "published_at": "2026-12-11T10:00:00+08:00",
      "type": "update"
    }
  ]
}
```

- 每次发布更新整份清单。`id` 采用稳定且唯一的字母、数字、点、下划线或连字符，首字符为字母或数字。更正文案时沿用原 ID，撤回时移除条目。已读状态按设备与账号分开保存。
- `published_at` 使用带明确时区和秒数的时间，例如 `2026-12-11T10:00:00+08:00`。`type` 可留空或填 `announcement`，填 `update` 时详情页提供「检查更新」。正文按纯文本显示。
- 清单最多 100 条、256 KiB，标题最多 200 字符、正文最多 12000 字符、ID 最多 96 字符。空清单使用 `{"messages": []}`。读取失败时保留上一次有效结果。
- 安装更新仍以独立的更新清单为准。先完成 APK 与更新清单发布验证，再发布对应的更新说明。
