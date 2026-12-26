import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var server: AssetHTTPServer?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let bg = UIColor(red: 0.957, green: 0.961, blue: 0.973, alpha: 1) // #F4F5F8

        // 启动本地 HTTP 服务（固定端口），把 bundle 里的 www 目录供给 WKWebView
        var port: UInt16 = AssetHTTPServer.ports[0]
        if let www = Bundle.main.url(forResource: "www", withExtension: nil) {
            let s = AssetHTTPServer(root: www)
            server = s
            port = s.start()
        }

        let win = UIWindow(windowScene: windowScene)
        win.backgroundColor = bg
        win.rootViewController = WebViewController(port: port)
        window = win
        win.makeKeyAndVisible()
    }
}
