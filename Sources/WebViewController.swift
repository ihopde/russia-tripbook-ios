import UIKit
import WebKit

/// 行程书外壳：WKWebView 通过本地 HTTP 服务（固定端口 127.0.0.1）加载打包好的 index.html。
///
/// - 页面里的「原生提醒」桥：window.TripNotify（sync / status / openSettings）由这里注入，转发给 TripNotify；
/// - 小票照片：页面里的 `<input type="file" accept="image/*">` 由 WKWebView 自动弹出系统菜单（拍照 / 相册 / 文件）；
/// - 点通知进来切到交通页；外链交给系统浏览器；内存不足进程被回收后自动重载。
final class WebViewController: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {

    private let port: UInt16
    private var webView: WKWebView!
    private var pageLoaded = false
    private var pendingPage: String?
    private var lastStatusSent = ""

    private let bg = UIColor(red: 0.957, green: 0.961, blue: 0.973, alpha: 1) // #F4F5F8

    init(port: UInt16) {
        self.port = port
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    private var startURL: URL? {
        URL(string: "http://127.0.0.1:\(port)/index.html")
    }

    /// 页面加载前注入：把安卓/原生共用的 window.TripNotify 接口映射到 WKWebView 的消息桥
    private static let bridgeJS = """
    (function () {
      var H = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.TripNotify;
      if (!H) return;
      window.__nativeNotifyStatus = window.__nativeNotifyStatus || '{}';
      window.TripNotify = {
        sync: function (json) { try { H.postMessage({ m: 'sync', json: String(json) }); } catch (e) {} },
        status: function () { return window.__nativeNotifyStatus || '{}'; },
        openSettings: function (what) { try { H.postMessage({ m: 'openSettings', what: String(what) }); } catch (e) {} }
      };
    })();
    """

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = bg

        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        cfg.websiteDataStore = WKWebsiteDataStore.default()
        let ucc = cfg.userContentController
        ucc.add(self, name: "TripNotify")
        ucc.addUserScript(WKUserScript(source: WebViewController.bridgeJS,
                                       injectionTime: .atDocumentStart,
                                       forMainFrameOnly: true))

        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = bg
        webView.scrollView.backgroundColor = bg
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        TripNotify.shared.onOpenPage = { [weak self] page in
            self?.openPage(page)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(handleStatusChanged(_:)),
                                               name: TripNotify.statusChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshStatus),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        TripNotify.shared.requestAuthorizationIfNeeded()

        if let url = startURL {
            webView.load(URLRequest(url: url))
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "TripNotify")
    }

    // MARK: - 原生提醒桥

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "TripNotify", let body = message.body as? [String: Any] else { return }
        let method = body["m"] as? String ?? ""
        if method == "sync" {
            let json = body["json"] as? String ?? "[]"
            TripNotify.shared.sync(json: json) { [weak self] status in
                DispatchQueue.main.async {
                    self?.applyNativeStatus(status)
                }
            }
        } else if method == "openSettings" {
            DispatchQueue.main.async {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                }
            }
        }
    }

    @objc private func handleStatusChanged(_ note: Notification) {
        if let json = note.object as? String {
            applyNativeStatus(json)
        }
    }

    @objc private func refreshStatus() {
        TripNotify.shared.fetchStatus { [weak self] json in
            DispatchQueue.main.async {
                self?.applyNativeStatus(json)
            }
        }
    }

    /// 把系统提醒状态写给页面；只有状态变化时才调 __refreshNativeNotify（避免 sync→refresh→sync 循环）
    private func applyNativeStatus(_ json: String) {
        guard pageLoaded, json != lastStatusSent, let wv = webView else { return }
        lastStatusSent = json
        let js = "window.__nativeNotifyStatus=\(jsString(json));"
            + "if(window.__refreshNativeNotify){window.__refreshNativeNotify();}"
        wv.evaluateJavaScript(js, completionHandler: nil)
    }

    private func jsString(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s], options: []),
           let arr = String(data: data, encoding: .utf8), arr.count >= 2 {
            return String(arr.dropFirst().dropLast())
        }
        return "\"{}\""
    }

    // MARK: - 通知点击跳转

    private func openPage(_ page: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.openPage(page) }
            return
        }
        guard page.range(of: "^[a-z0-9/_-]+$", options: .regularExpression) != nil else { return }
        if pageLoaded {
            webView.evaluateJavaScript("location.hash='#/\(page)'", completionHandler: nil)
        } else {
            pendingPage = page
        }
    }

    private func applyPendingPage() {
        if let p = pendingPage {
            pendingPage = nil
            openPage(p)
        }
        if let p = TripNotify.shared.consumePendingPage() {
            openPage(p)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "http" || scheme == "https" {
            if url.host == "127.0.0.1" || url.host == "localhost" {
                decisionHandler(.allow)
            } else {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
            }
            return
        }
        if scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
            return
        }
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        applyPendingPage()
        refreshStatus()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageLoaded = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageLoaded = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageLoaded = false
        if let url = startURL {
            webView.load(URLRequest(url: url))
        }
    }
}
