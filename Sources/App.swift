// Build retry trigger (previous run failed before starting: GitHub hosted macOS runner capacity error).
import UIKit
import WebKit
import PhotosUI
import UniformTypeIdentifiers

/// 应用入口：单窗口，直接加载线上 Web 版（https://ql.2kyun.cn）。
/// 不依赖故事板 / SceneDelegate，界面全部由代码构建。
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = Theme.background
        window.rootViewController = WebViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

enum Theme {
    /// 与 Web 端页面底色一致（#f5f7fa），状态栏 / 安全区不留白边
    static let background = UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1)
    /// 品牌蓝（#3b89f5）
    static let brand = UIColor(red: 0.23, green: 0.54, blue: 0.96, alpha: 1)
}

final class WebViewController: UIViewController {
    private static let fallbackURLString = "https://ql.2kyun.cn/"

    private var webView: WKWebView!
    private var progressBar: UIProgressView!
    private var bottomConstraint: NSLayoutConstraint!
    private var progressObservation: NSKeyValueObservation?
    private var errorOverlay: UIView?
    private var downloads: [ObjectIdentifier: (url: URL, filename: String)] = [:]

    /// 要加载的站点地址：优先读取 Info.plist 的 QLStartURL（构建时可用环境变量 QL_START_URL 覆盖）
    private var startURL: URL {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "QLStartURL") as? String,
           let url = URL(string: raw),
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            return url
        }
        return URL(string: Self.fallbackURLString)!
    }

    private var allowedHost: String {
        (startURL.host ?? "ql.2kyun.cn").lowercased()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        .darkContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setupWebView()
        setupProgressBar()
        setupKeyboardObservers()
        webView.load(URLRequest(url: startURL))
    }

    deinit {
        progressObservation?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - 界面搭建

    private func setupWebView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // 持久化 Cookie / localStorage：重启后保持登录态
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.userContentController.add(self, name: "nativeCopyImage")
        config.userContentController.add(self, name: "pickImages")
        config.userContentController.add(self, name: "takePhoto")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.backgroundColor = Theme.background
        webView.isOpaque = true
        view.addSubview(webView)
        self.webView = webView

        // WebView 只占安全区（避开刘海 / 灵动岛与底部横条），安全区外露出的底色与页面一致
        let guide = view.safeAreaLayoutGuide
        bottomConstraint = webView.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: guide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomConstraint,
        ])

        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            self?.updateProgress(Float(webView.estimatedProgress))
        }
    }

    private func setupProgressBar() {
        let bar = UIProgressView(progressViewStyle: .bar)
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.progressTintColor = Theme.brand
        bar.trackTintColor = .clear
        bar.alpha = 0
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 2),
        ])
        progressBar = bar
    }

    private func updateProgress(_ value: Float) {
        progressBar.setProgress(min(max(value, 0), 1), animated: true)
        if value >= 1 {
            UIView.animate(withDuration: 0.25, delay: 0.15, options: []) { [weak self] in
                self?.progressBar.alpha = 0
            }
        } else {
            progressBar.alpha = 1
        }
    }

    // MARK: - 键盘避让：输入框获得焦点时压缩 WebView 高度，保证输入栏始终在键盘上方

    private func setupKeyboardObservers() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let inWindow = view.convert(frame, from: nil)
        let overlap = max(0, view.bounds.maxY - inWindow.minY)
        // WebView 底部对齐安全区底部，键盘高度需要扣掉底部安全区
        let lift = max(0, overlap - view.safeAreaInsets.bottom)
        bottomConstraint.constant = -lift
        animateKeyboard(note)
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        bottomConstraint.constant = 0
        animateKeyboard(note)
    }

    private func animateKeyboard(_ note: Notification) {
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curveRaw = (note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [UIView.AnimationOptions(rawValue: curveRaw << 16), .beginFromCurrentState]
        ) { [weak self] in
            self?.view.layoutIfNeeded()
        }
    }

    // MARK: - 导航工具

    private func isInternal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == allowedHost || host.hasSuffix("." + allowedHost)
    }

    private func openExternally(_ url: URL) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    private func handleLoadFailure(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        // 只有首屏完全没加载出来时才显示错误页；已在聊天页面时网络抖动交给页面自己的 SSE 重连
        let current = webView.url?.absoluteString ?? ""
        if current.isEmpty || current == "about:blank" || current.hasPrefix("about:") {
            showErrorOverlay()
        }
    }

    private func showErrorOverlay() {
        guard errorOverlay == nil else { return }
        let overlay = UIView()
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.backgroundColor = Theme.background

        let title = UILabel()
        title.text = "无法连接到服务器"
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textColor = UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 1)
        title.textAlignment = .center

        let detail = UILabel()
        detail.text = "请检查网络后重试\n\(startURL.absoluteString)"
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = UIColor(red: 0.29, green: 0.33, blue: 0.40, alpha: 1)
        detail.textAlignment = .center
        detail.numberOfLines = 0

        var buttonConfig = UIButton.Configuration.filled()
        buttonConfig.title = "重新加载"
        buttonConfig.baseBackgroundColor = Theme.brand
        buttonConfig.cornerStyle = .medium
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 28, bottom: 10, trailing: 28)
        let button = UIButton(configuration: buttonConfig)
        button.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [title, detail, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(stack)
        view.addSubview(overlay)

        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -24),
        ])
        errorOverlay = overlay
    }

    private func hideErrorOverlay() {
        errorOverlay?.removeFromSuperview()
        errorOverlay = nil
    }

    @objc private func handleRetry() {
        hideErrorOverlay()
        webView.load(URLRequest(url: startURL))
    }

    private func sanitizeFileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "download" : trimmed
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\0").union(.controlCharacters)
        let cleaned = base.components(separatedBy: invalid).joined(separator: "_")
        let limited = String(cleaned.prefix(120))
        return limited.isEmpty ? "download" : limited
    }

    private func notifyNativeCopy(_ success: Bool) {
        let js = "window.__lsltNativeCopyResult && window.__lsltNativeCopyResult(\(success ? "true" : "false"));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
}

// MARK: - 导航策略（站内放行，站外交给系统浏览器，附件走下载）

extension WebViewController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" || scheme == "blob" || scheme == "data" || scheme == "javascript" {
            decisionHandler(.allow)
            return
        }
        if scheme != "http" && scheme != "https" {
            if UIApplication.shared.canOpenURL(url) {
                openExternally(url)
            }
            decisionHandler(.cancel)
            return
        }
        if isInternal(url) {
            decisionHandler(.allow)
            return
        }
        // 站外链接：主窗口导航交给系统浏览器（Safari），子框架直接拦截
        if navigationAction.targetFrame?.isMainFrame ?? true {
            openExternally(url)
        }
        decisionHandler(.cancel)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let http = navigationResponse.response as? HTTPURLResponse {
            let disposition = (http.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased()
            if disposition.contains("attachment") || !navigationResponse.canShowMIMEType {
                decisionHandler(.download)
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        hideErrorOverlay()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        progressBar.alpha = 0
        hideErrorOverlay()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(error)
    }
}

// MARK: - 新窗口 / 外链

extension WebViewController: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" {
            if isInternal(url) {
                webView.load(URLRequest(url: url))
            } else {
                openExternally(url)
            }
        } else if scheme == "mailto" || scheme == "tel" {
            openExternally(url)
        }
        return nil
    }
}

// MARK: - 下载（WKWebView 的 <a download> / blob 下载保存后弹出系统分享面板）

extension WebViewController: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let safeName = sanitizeFileName(suggestedFilename)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LSQingLiaoDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(safeName)")
        downloads[ObjectIdentifier(download)] = (destination, safeName)
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        let controller = UIActivityViewController(activityItems: [item.url], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        present(controller, animated: true, completion: nil)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
    }
}

// MARK: - 原生桥接：复制图片（iOS 剪贴板要求同步手势，这里由原生写入 UIPasteboard 最稳）

extension WebViewController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // 原生相册多选桥：网页点「+ / 图片」时直接弹出系统相册网格（PHPickerViewController）
        if message.name == "pickImages" {
            presentImagePicker()
            return
        }
        // 原生拍照桥：PHPicker 只有相册网格没有相机，网页点菜单「拍照」时走系统相机
        if message.name == "takePhoto" {
            presentCamera()
            return
        }
        guard message.name == "nativeCopyImage",
              let body = message.body as? [String: Any],
              let urlString = body["url"] as? String,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              isInternal(url) else {
            notifyNativeCopy(false)
            return
        }

        // WKWebView 的 Cookie 存在独立存储里，需要取出后拼到原生请求上
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self = self else { return }
            var request = URLRequest(url: url)
            request.timeoutInterval = 25
            let cookieHeader = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            if !cookieHeader.isEmpty {
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }
            URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
                if let data = data,
                   let http = response as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode),
                   data.count <= 80 * 1024 * 1024,
                   let image = UIImage(data: data) {
                    DispatchQueue.main.async {
                        UIPasteboard.general.image = image
                        self?.notifyNativeCopy(true)
                    }
                    return
                }
                DispatchQueue.main.async {
                    self?.notifyNativeCopy(false)
                }
            }.resume()
        }
    }
}

// MARK: - 原生相册多选桥（PHPickerViewController：直接展示系统相册网格，支持多选，无需相册权限弹窗）

private enum NativePickerConfig {
    static let selectionLimit = 9
    static let maxDimension: CGFloat = 2560
    static let maxPNGBytes = 6 * 1024 * 1024
    static let maxGIFBytes = 12 * 1024 * 1024
}

private struct NativePickedImage {
    let name: String
    let mime: String
    let data: Data
}

extension WebViewController: PHPickerViewControllerDelegate {
    private func presentImagePicker() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = NativePickerConfig.selectionLimit
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        (presentedViewController ?? self).present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self else { return }
            if results.isEmpty {
                self.notifyNativePick(["ok": true, "files": []])
                return
            }
            let providers = results.map { $0.itemProvider }
            DispatchQueue.global(qos: .userInitiated).async {
                var files: [[String: String]] = []
                let stamp = Int(Date().timeIntervalSince1970)
                for (index, provider) in providers.enumerated() {
                    if let picked = Self.extractImage(from: provider, index: index, stamp: stamp) {
                        files.append([
                            "name": picked.name,
                            "type": picked.mime,
                            "data": picked.data.base64EncodedString(),
                        ])
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    self?.notifyNativePick(["ok": true, "files": files])
                }
            }
        }
    }

    private static func extractImage(from provider: NSItemProvider, index: Int, stamp: Int) -> NativePickedImage? {
        // GIF 保留动图原样
        if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier),
           let data = loadData(from: provider, typeIdentifier: UTType.gif.identifier),
           data.count <= NativePickerConfig.maxGIFBytes {
            return NativePickedImage(name: "IMG_\(stamp)_\(index + 1).gif", mime: "image/gif", data: data)
        }
        // 较小的 PNG（截图 / 透明图）保留原格式
        if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier),
           let data = loadData(from: provider, typeIdentifier: UTType.png.identifier),
           data.count <= NativePickerConfig.maxPNGBytes {
            return NativePickedImage(name: "IMG_\(stamp)_\(index + 1).png", mime: "image/png", data: data)
        }
        // 其余（HEIC / JPEG / 大 PNG）：统一转 JPEG 并限制最长边，避免过大
        if let image = loadImage(from: provider) {
            let scaled = downscale(image, maxDimension: NativePickerConfig.maxDimension)
            if let jpeg = scaled.jpegData(compressionQuality: 0.86) {
                return NativePickedImage(name: "IMG_\(stamp)_\(index + 1).jpg", mime: "image/jpeg", data: jpeg)
            }
        }
        return nil
    }

    private static func loadData(from provider: NSItemProvider, typeIdentifier: String) -> Data? {
        let semaphore = DispatchSemaphore(value: 0)
        var output: Data?
        provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
            output = data
            semaphore.signal()
        }
        semaphore.wait()
        return output
    }

    private static func loadImage(from provider: NSItemProvider) -> UIImage? {
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        var output: UIImage?
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            output = object as? UIImage
            semaphore.signal()
        }
        semaphore.wait()
        return output
    }

    private static func downscale(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let maxSide = max(size.width, size.height)
        guard maxSide > maxDimension, maxSide > 0 else { return image }
        let ratio = maxDimension / maxSide
        let target = CGSize(width: max(1, floor(size.width * ratio)), height: max(1, floor(size.height * ratio)))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func notifyNativePick(_ payload: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView.evaluateJavaScript(
                "window.__lsltNativePickResult && window.__lsltNativePickResult(\(json));",
                completionHandler: nil
            )
        }
    }
}

// MARK: - 原生拍照（系统相机；PHPicker 只提供相册网格，没有相机入口）

extension WebViewController: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private func presentCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            notifyNativePick(["ok": true, "files": []])
            return
        }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = self
        picker.modalPresentationStyle = .fullScreen
        (presentedViewController ?? self).present(picker, animated: true)
    }

    func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        picker.dismiss(animated: true) { [weak self] in
            guard let self = self else { return }
            guard let image = info[.originalImage] as? UIImage else {
                self.notifyNativePick(["ok": true, "files": []])
                return
            }
            let stamp = Int(Date().timeIntervalSince1970)
            DispatchQueue.global(qos: .userInitiated).async {
                let scaled = Self.downscale(image, maxDimension: NativePickerConfig.maxDimension)
                let data = scaled.jpegData(compressionQuality: 0.86) ?? Data()
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if data.isEmpty {
                        self.notifyNativePick(["ok": true, "files": []])
                    } else {
                        self.notifyNativePick([
                            "ok": true,
                            "files": [[
                                "name": "IMG_\(stamp).jpg",
                                "type": "image/jpeg",
                                "data": data.base64EncodedString(),
                            ]],
                        ])
                    }
                }
            }
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) { [weak self] in
            self?.notifyNativePick(["ok": true, "files": []])
        }
    }
}
