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
