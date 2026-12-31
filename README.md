# LS轻聊 iOS 版（TrollStore / 巨魔 直接安装）

这是一个**原生 WKWebView 外壳**，打开后直接加载线上 Web 版 `https://ql.2kyun.cn/`（和 Windows 桌面端同一思路）：

- 后端、数据库都在服务器上，**手机本地不跑 Rust 服务**；
- 登录态（Cookie）、SSE 实时推送、发图片 / 视频 / 文件、图片灯箱缩放、右键（长按）菜单、置顶等全部与网页版一致；
- 安装包约几百 KB，不依赖电脑，也不需要 Apple 开发者账号或签名证书。

## 安装要求

| 项目 | 要求 |
| --- | --- |
| 设备 | iPhone（arm64，iPhone 6s 及以上） |
| 系统 | **iOS 15.0 及以上**（如你的设备是 iOS 14.x，告诉我，我把最低版本调到 14.0 重新构建） |
| 越狱状态 | **已安装 TrollStore / 巨魔**（TrollStore 2 支持的系统版本） |

> TrollStore 使用 ldid 在设备上重新签名并安装 IPA，所以这里构建的是**未签名（ad-hoc）IPA**，不需要任何证书。

## 通过 GitHub Actions 构建（无需 Mac）

本目录本身就是一个可推送的 GitHub 仓库根目录：

```
Sources/App.swift                 # 全部原生代码（AppDelegate + WKWebView + 桥接）
Resources/Info.plist              # 应用信息、最低系统、站点地址 QLStartURL
Resources/icons/*.png             # 应用图标（由 icon-1024.png 生成）
build-ipa.sh                      # 在 macOS 上编译 / 组装 .app / 打包 IPA
.github/workflows/ios.yml         # GitHub Actions 工作流（macos-15 runner）
```

流程：把本目录推送到 GitHub 仓库 → Actions 中 `ios-ipa` 自动运行（或手动点 **Run workflow**）→ 在运行详情页下载
Artifact `LSQingLiao-ios-ipa`（zip，解压得到 `.ipa`）。

手动触发时还可以在 **Run workflow** 弹窗里填 `start_url` 换服务器地址。

## 本地 Mac 构建（有 Mac 时）

```bash
cd ios
bash build-ipa.sh
# 产物：build/LSQingLiao-ios-1.0.0-b1.ipa
```

## 安装到手机（TrollStore）

1. 把 `.ipa` 传到手机（AirDrop / 微信「文件传输助手」保存到「文件」/ 网盘均可）；
2. 在「文件」App 中点击该 IPA → 分享 → **用 TrollStore 打开**；或者打开 TrollStore → 底部「文件」→ 选择该 IPA；
3. 点击安装，回到桌面即可看到「LS轻聊」图标。

## 已做好的原生适配

- **持久登录**：`WKWebsiteDataStore.default()` 持久化 Cookie / localStorage，杀掉 App 重开仍保持登录；
- **键盘避让**：监听键盘高度调整 WebView 底部约束，输入框不会被键盘挡住；
- **安全区**：WebView 只占安全区，露出底色与页面一致（`#f5f7fa`），不顶状态栏也不被底部横条遮挡；
- **站外链接**：`https://` 以外的域名、`mailto:`、`tel:`、`target=_blank` 一律交给系统浏览器，站内导航正常；
- **下载**：`<a download>` / blob 下载由 `WKDownload` 保存到临时目录后弹出系统分享面板（可「存储到文件」或发给其他 App）；
- **文件选择**：普通浏览器走系统文件选择器（`<input type="file">`）；
- **原生相册多选**：Web 端检测到 `window.webkit.messageHandlers.pickImages` 时，点击「+」或菜单里的「图片」直接弹出原生 `PHPickerViewController`（真正的相册网格，最多 9 张多选、无需相册权限弹窗，效果类似 Telegram）；选完后原生把图片（GIF / 小 PNG 保留原格式，HEIC / 大图压缩为 JPEG、最长边 2560）以 base64 回调 `window.__lsltNativePickResult`，网页再走现有上传流程；「+」旁的小箭头菜单里有「拍照」（原生系统相机 `UIImagePickerController`，拍完同样压缩后回传发送）以及「视频 / 文件」入口；
- **复制图片**：Web 端在检测到 `window.webkit.messageHandlers.nativeCopyImage` 时会把图片地址交给原生，由原生带 Cookie 下载并写入系统剪贴板 `UIPasteboard`（避免 iOS 对异步 Clipboard API 的手势限制），复制后可直接粘贴到微信 / QQ；
- **弱网处理**：首屏加载失败时显示「无法连接到服务器」+「重新加载」按钮；已进入聊天页后网络抖动不打扰，由页面自己的 SSE 自动重连；
- **图标**：桌面显示「LS轻聊」，图标为与网页 / 桌面端一致的蓝色纸飞机。

## 已知限制

- 需要联网使用（和网页版一样），断网只能看到错误提示页；
- 最低 iOS 15.0，不支持 iPad 分屏多任务（`UIDeviceFamily` 仅 iPhone，iPad 上以兼容模式运行）；
- 未做代码签名，只适合 TrollStore / 自签环境，无法直接装到未越狱设备；
- 构建依赖 GitHub Actions 的 macOS runner（私有仓库会消耗 Actions 分钟数，macOS 为 10 倍系数；公开仓库免费）。
