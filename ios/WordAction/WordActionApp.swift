import AVFoundation
import SwiftUI
import WebKit

@main
struct WordActionApp: App {
    var body: some Scene {
        WindowGroup {
            GameView()
                .ignoresSafeArea()
                .statusBarHidden()
        }
    }
}

private struct GameView: UIViewRepresentable {
    func makeCoordinator() -> GameCoordinator { GameCoordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "wordSpeech")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.035, green: 0.055, blue: 0.051, alpha: 1)
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        if #available(iOS 16.4, *) { web.isInspectable = true }
        #endif
        context.coordinator.loadGame(in: web)
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: GameCoordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "wordSpeech", contentWorld: .page)
    }
}

private final class GameCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandlerWithReply, AVSpeechSynthesizerDelegate {
    private var server: GameAssetServer?
    private let voice = AVSpeechSynthesizer()
    private var speaking: (utterance: AVSpeechUtterance, done: (Any?, String?) -> Void)?

    override init() {
        super.init()
        voice.delegate = self
    }

    func loadGame(in web: WKWebView) {
        guard let assets = Bundle.main.resourceURL?.appendingPathComponent("GameAssets"),
              FileManager.default.fileExists(atPath: assets.appendingPathComponent("index.html").path) else {
            displayError("未找到游戏资源。请运行 ios/prepare-game.mjs 后重新构建。", in: web)
            return
        }
        do {
            let server = try GameAssetServer(directory: assets)
            self.server = server
            server.start { [weak self, weak web] result in
                guard let self, let web else { return }
                switch result {
                case .success(let entry): web.load(URLRequest(url: entry))
                case .failure: self.displayError("无法打开本机游戏资源。请关闭 App 后再试。", in: web)
                }
            }
        } catch {
            displayError("无法打开本机游戏资源。请关闭 App 后再试。", in: web)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.host == GameAssetServer.host, url.port == Int(GameAssetServer.port), url.scheme == "http" {
            decisionHandler(.allow)
        } else if url.scheme == "about" || url.scheme == "file" {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            if url.scheme == "https", action.navigationType == .linkActivated {
                UIApplication.shared.open(url)
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled {
            displayError("资源读取失败。请关闭 App 后再试。", in: webView)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        displayError("游戏画面已关闭。", in: webView, canReload: true)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame,
              message.frameInfo.securityOrigin.host == GameAssetServer.host,
              message.frameInfo.securityOrigin.port == Int(GameAssetServer.port),
              let body = message.body as? [String: Any], let action = body["action"] as? String else {
            replyHandler(nil, "无效的读音指令。")
            return
        }
        switch action {
        case "speak":
            guard let word = body["word"] as? String, !word.isEmpty, word.count <= 120 else {
                replyHandler(nil, "无效的单词。")
                return
            }
            stopSpeaking()
            let utterance = AVSpeechUtterance(string: word)
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.82
            speaking = (utterance, replyHandler)
            voice.speak(utterance)
        case "stop":
            stopSpeaking()
            replyHandler(true, nil)
        case "pause":
            voice.pauseSpeaking(at: .immediate)
            replyHandler(true, nil)
        case "resume":
            voice.continueSpeaking()
            replyHandler(true, nil)
        default:
            replyHandler(nil, "无效的读音指令。")
        }
    }

    private func stopSpeaking() {
        let active = speaking
        speaking = nil
        voice.stopSpeaking(at: .immediate)
        active?.done(true, nil)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish(utterance)
    }

    private func finish(_ utterance: AVSpeechUtterance) {
        guard let active = speaking, active.utterance === utterance else { return }
        speaking = nil
        active.done(true, nil)
    }

    private func displayError(_ text: String, in web: WKWebView, canReload: Bool = false) {
        let title = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "学习行动"
        let reload = canReload ? "<p><a href='\(GameAssetServer.entry.absoluteString)'>重新进入行动</a></p>" : ""
        web.loadHTMLString("""
            <!doctype html><html lang="zh-CN"><meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <body style="background:#090e0d;color:#f1f5ed;font:18px system-ui;padding:40px">
            <h1>\(title)</h1><p>\(text)</p>\(reload)</body></html>
            """, baseURL: nil)
    }
}
