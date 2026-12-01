# Motion120 v0.1 — 第一轮实验

目标：iPhone 14 Pro Max，普通签名，非越狱，无画中画。不是已经实现全局 120Hz 的产品。

## Windows 云端编译
1. 解压 ZIP，打开 https://github.com/new 创建名为 Motion120 的仓库（公开仓库标准 runner 通常免费；私有仓库可能计费，先查看额度）。不要上传证书、私钥或描述文件。
2. 把解压后的 `App`、`Broadcast`、`project.yml` 和 `README.md` 上传到仓库根目录。将 `.github/workflows/build.yml` 一并上传；若网页未上传隐藏目录，在仓库 Add file → Create new file，文件名写 `.github/workflows/build.yml`，复制 ZIP 内同名文件内容并提交。
3. 打开 Actions → Build Motion120 unsigned IPA → Run workflow（若 push 已启动，直接查看运行记录）。构建成功后在运行页面底部 Artifacts 下载 Motion120-v0.1-unsigned，解压得到 IPA。
4. 将 IPA 导入全能签，使用现有有效证书签名。需保留并正确签名内嵌 `PlugIns/MotionCapture.appex`，扩展 ID 应为主 App ID 加 `.capture`。不要强制删除扩展或仅签主程序。第三方证书/签名工具未必支持此扩展，安装或广播失败应记录报错，不要关闭系统安全机制。

## 真机测试
- A：打开工具，先在默认模式测量，再打开 120/120/120 请求，滑动测试列表。结果是本应用回调频率，不等于面板实际刷新率。
- B：停止 A 测量，确认原有高刷小窗和系统录屏已关闭。点击 B 的系统广播按钮，选择 Motion120 轻量捕获，开始广播后回桌面，测试设置、知乎等。与原生、现有小窗高刷对照。不要打开包含敏感信息的页面；系统捕获提示是正常现象。用控制中心停止广播。若明显卡顿或发热，立即停止。
- 回报：能否安装、能否启动广播、桌面/设置/知乎滑动感觉是否改善，是否发热、卡顿。A 测试的回调频率及 P95 可选。

## 原版对应关系与边界
原 DEB com.hx.120 v2.2 的 MotionX.dylib 为 arm64e，依赖 libsubstrate，注入 SpringBoard、backboardd、replayd 等。静态检查发现 CADisplayLink、setPreferredFrameRateRange:、CADynamicFrameRateSource、SBProMotionPolicy、FigScreenCaptureController 等字符串及 120 的整数和浮点常数。A 使用公开 API 独立复现本应用的帧率请求；B 用 ReplayKit 广播扩展探索捕获状态，不移植系统 Hook，也不能设置全局捕获帧率或分辨率。B 不复制、保留、编码、写盘、联网或读取缓冲内容，系统自身仍会捕获并传递样本。

源代码独立编写，未包含原插件二进制。未在 macOS Xcode 或真机编译/运行验证；构建工作流需实际运行才有 IPA。普通签名不能获得系统注入权限，本工程不能保证全局 120Hz。若签名工具改变 bundle ID，须同时正确处理扩展 ID。
