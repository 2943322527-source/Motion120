# Motion120 v0.2 — 全屏捕获实验

实验项目，不是已实现全局120Hz的产品。V0.1 真机证明本应用 CADisplayLink 可接近120Hz，未证明全局高刷。V0.2 保留 A，改进 B，并加入 C：iOS 27 ScreenCaptureKit 全屏捕获；用户明确同意共享，不读画面、不保存、不编码、不联网、不启用麦克风或摄像头。系统仍有捕获开销和捕获提示。

## 更新现有 GitHub 仓库
解压 ZIP，把 App、Broadcast、project.yml、README.md 上传至现有 Motion120 仓库根目录（同名文件覆盖）。再将 `.github/workflows/build.yml` 更新为本 ZIP 同名文件的全部内容。请确认 `App/CaptureLab.swift` 已上传。不要上传证书或私钥。

Actions 自动触发 xcode-27 构建；若没有触发，选 Build Motion120 unsigned IPA → Run workflow → xcode-27。C 模式需要 iOS 27 SDK；Intel runner 不支持 Xcode 27。可手动选择 macos-26-intel 生成 A/B 备用版，但它没有 C 模式。ARM 云端资源可能排队。成功后在 Artifacts 下载 Motion120-v0.2-unsigned，解压得到 IPA。全能签签名时保留广播扩展，使用有效证书。无需新仓库。

## 真机测试
1. 关闭旧高刷、系统录屏和低电量模式。停止 A 测量、B 广播（如有）。
2. 在 C 选择 128px、120fps，点击开始全屏实验，在系统选择器确认共享整个屏幕。看到捕获已启动后回桌面/设置/知乎滑动约15秒，回来查看累计视频回调、距最近回调秒数。停止。
3. 用 60fps、30fps 分别重复，每次先停止上一次。对比原生及原先小窗方案。若卡顿、发热立刻停止；不要打开敏感界面。可使用系统捕获控制停止。
4. 截图 C 模块并报告哪种模式下桌面实际更顺滑、是否卡顿。捕获回调速率不等于面板刷新率。B 的系统捕获状态不区分录屏/镜像/广播来源。

## 边界
C 的 minimumFrameInterval 是捕获速率上限，不是显示刷新率命令；低分辨率输出不保证系统内部合成负担下降。应用后台运行、系统共享、签名及 SDK 兼容性都需真机验证。未复刻 MotionX 的系统进程注入，不使用原版二进制，不添加绕过系统安全的代码。源代码经过 Linux Swift 语法解析及配置检查，未使用 Xcode 编译或真机验证。

参考：https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
