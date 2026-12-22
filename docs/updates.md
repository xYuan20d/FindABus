# Android 更新与发布

## 日常发布

1. 在仓库根目录编辑 [update.json](../update.json) 的 `title` 和 `changelog`。每条说明写成一个单行字符串。`forceUpdate` 默认为 `false`，只有旧客户端无法继续使用时才设为 `true`。
2. 发布新版本时一起修改 [pubspec.yaml](../pubspec.yaml) 的 `version` 和 [update.json](../update.json) 的 `versionName`、`versionCode`。例如 `1.11.1+18` 对应 `1.11.1` 和整数 `18`。CI 会检查两个源文件一致。每次推到 main 都会发版，若源版本号未改变，CI 将取上次实际发布编号加一作为新编号，公开版以 [updates/update.json](https://github.com/xYuan20d/FindABus/blob/updates/update.json) 为准。下次手动改版本号时请参考已发布的编号。
3. 推送到 main，查看 [Android Release](https://github.com/xYuan20d/FindABus/actions/workflows/android-release.yml)。通过测试后会构建 ARM64 APK，验证包名、版本和原签名，发布到 [Releases](https://github.com/xYuan20d/FindABus/releases)，回读 APK 核对 SHA-256，最后更新 updates 分支。不要手动编辑该分支。已成功发布的同一提交重跑时会跳过。
4. 第一次从旧版升级需要手动安装带更新器的 APK。之后启动或从后台回到应用时异步检查，离线不会阻塞查车。“稍后”下次打开仍提示，“不再显示”只记住本次编号，首页右上角下载按钮可重开弹窗。强制更新不显示跳过选项，签名验证通过后只能更新或退出。需要撤回时发布一个更高编号的修复版本。

## 如何维护 GitHub Secrets

在 [仓库的 Actions Secrets](https://github.com/xYuan20d/FindABus/settings/secrets/actions) 可查看名称、修改或删除。GitHub 不会回显已保存的值。原签名库需要单独离线备份，不能从 GitHub 取回。

本机这三份输入均已被 Git 忽略。

| 本机文件 | 用途 |
|---|---|
| `android/app/findabus-release.keystore` | 与已安装 APK 及高德控制台绑定的原签名。请勿换用其他机器新生成的 debug.keystore。 |
| `secrets.json` | 公交接口配置 SIGN_KEY、DATA_KEY |
| `amap.local.json` | 高德 AMAP_ANDROID_KEY |

以后换配置，在已登录 GitHub CLI 的可信工作目录执行以下命令即可重新写入两个仓库 Secret。

```bash
./tool/configure-actions.sh
```

脚本合并两个 JSON，通过标准输入写入 `FINDABUS_CONFIG_JSON`。签名库用单行 Base64 写入 `ANDROID_KEYSTORE_BASE64`。Base64 本身不提供保密性，不要把它放进 Git、聊天或日志。若只修改公交或高德配置，也可以在网页上单独更新第一个 Secret，值是包含上述三个字段的 JSON 对象。更新后推送新的 main 提交。

此项目沿用历史调试证书以便覆盖安装。限制 main 分支及工作流的写权限。构建参数会进入 APK，只有适合发给所有安装者的客户端参数才可使用。独立服务端凭据不应编入 APK。

## 访问地址和校验

首选 [公告镜像](https://gh-proxy.org/https://raw.githubusercontent.com/xYuan20d/FindABus/updates/update.json)，失败时用 [GitHub 原始文件](https://raw.githubusercontent.com/xYuan20d/FindABus/updates/update.json)。下载地址由应用按固定仓库和已签名的版本信息拼接。以首版为例：

```text
https://v4.gh-proxy.org/https://github.com/xYuan20d/FindABus/releases/download/v1.11.0-17/FindABus-1.11.0-17-arm64.apk
```

下载失败或校验不符时自动尝试 GitHub 原地址。镜像可能缓存较早的公告。应用以当前安装证书验证公告签名，再检查 APK 长度、SHA-256、包名、版本与签名。文件保存在应用私有缓存，无需共享存储权限。点击更新后可能需要允许“安装未知应用”，返回应用即继续调起系统安装界面，按系统提示确认。不会在用户未确认下载时安装。
