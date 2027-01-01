import Foundation
import SwiftUI
import WebKit
import UIKit

// MARK: - 链接解析（抖音 / 快手 / B站分享链接 → 可播放直链）
// 解析在 iPhone 端完成，电视与车机链接投屏共用。
// 路线：B站走官方 pagelist/playurl 接口；抖音/快手先直抓分享页与公开接口，
// 拿不到再用隐藏 WKWebView 以真实浏览器会话打开分享页，钩住页面自己的
// XHR/fetch 响应并扫描 <video> 地址（平台接口常变，多路兜底）。
// 解析失败明确报错，界面保留「仍投原链接」选项，不假装成功。

struct ResolvedLink {
    let url: String          // 可播放直链（或原链接）
    let title: String
    let platform: String     // 抖音 / 快手 / B站 / 直链 / 网页
    let original: String     // 用户粘贴里提取出的原链接
    let parsed: Bool         // 是否经平台解析得到直链
}

enum LinkResolveError: LocalizedError {
    case noURL
    case platform(String)
    var errorDescription: String? {
        switch self {
        case .noURL: return "没找到链接，把分享文字整段粘贴进来试试"
        case .platform(let s): return s
        }
    }
}

enum LinkResolver {
    static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"

    // MARK: 从整段分享文字提取 URL
    static func extractURL(from text: String) -> String? {
        let pattern = #"https?://[^\s<>"'，。；、）】》」』]+"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var u = ns.substring(with: m.range)
        // 去掉尾部标点/括号残留
        while let last = u.last, ".,;:!?)]}\u{FF09}\u{3011}".contains(last) { u.removeLast() }
        return u.isEmpty ? nil : u
    }

    static func platform(of url: String) -> String? {
        let host = (URL(string: url)?.host ?? "").lowercased()
        if host.contains("douyin") || host.contains("iesdouyin") { return "抖音" }
        if host.contains("kuaishou") || host.contains("gifshow") || host.contains("chenzhongtech") { return "快手" }
        if host.contains("bilibili") || host == "b23.tv" { return "B站" }
        return nil
    }

    static func isDirectMedia(_ url: String) -> Bool {
        let lower = url.lowercased()
        let path = (URL(string: url)?.path ?? lower).lowercased()
        return [".m3u8", ".mp4", ".m4v", ".mov", ".mkv", ".webm", ".mp3", ".aac", ".m4a"]
            .contains { path.hasSuffix($0) || lower.contains($0 + "?") }
    }

    /// 主入口：整段分享文字 → ResolvedLink。直链/普通网页原样返回；平台链接解析失败抛错。
    static func resolve(text: String) async throws -> ResolvedLink {
        guard let url = extractURL(from: text) else { throw LinkResolveError.noURL }
        guard let platform = platform(of: url) else {
            let title = URL(string: url)?.lastPathComponent ?? "视频"
            return ResolvedLink(url: url, title: title.isEmpty ? "视频" : title,
                                platform: isDirectMedia(url) ? "直链" : "网页",
                                original: url, parsed: false)
        }
        switch platform {
        case "B站": return try await resolveBilibili(url)
        case "抖音": return try await resolveDouyin(url)
        default: return try await resolveKuaishou(url)
        }
    }

    // MARK: HTTP 工具
    struct FetchResult { let data: Data; let finalURL: String; let status: Int
        var text: String { String(data: data, encoding: .utf8) ?? "" }
        var json: Any? { try? JSONSerialization.jsonObject(with: data) }
    }
    static func fetch(_ url: String, referer: String? = nil, ua: String = mobileUA,
                      timeout: TimeInterval = 12) async throws -> FetchResult {
        guard let u = URL(string: url) else { throw LinkResolveError.platform("链接格式不对：\(url)") }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/json,*/*", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 5
        let session = URLSession(configuration: cfg)
        do {
            let (data, resp) = try await session.data(for: req)
            let http = resp as? HTTPURLResponse
            return FetchResult(data: data, finalURL: resp.url?.absoluteString ?? url,
                               status: http?.statusCode ?? 0)
        } catch {
            throw LinkResolveError.platform("请求失败（\(error.localizedDescription)），检查手机网络后重试")
        }
    }

    // MARK: 候选直链提取/挑选
    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\u002F", with: "/")
         .replacingOccurrences(of: "\\u002f", with: "/")
         .replacingOccurrences(of: "\\/", with: "/")
         .replacingOccurrences(of: "\\u0026", with: "&")
         .replacingOccurrences(of: "&amp;", with: "&")
    }
    static func mediaCandidates(in text: String) -> [String] {
        let t = unescape(text)
        var out: [String] = []
        let patterns = [
            #"https?://[^\s"'<>\\]+?\.(?:mp4|m3u8)(?:\?[^\s"'<>\\]*)?"#,
            #"https?://[^\s"'<>\\]*(?:douyinvod|bytecdn|snssdk|kuaishou|gifshow|chenzhongtech)[^\s"'<>\\]*"#
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            let ns = t as NSString
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                var u = ns.substring(with: m.range)
                while let last = u.last, ".,;:!?)]}\u{FF09}".contains(last) { u.removeLast() }
                if !out.contains(u) { out.append(u) }
            }
        }
        return out
    }
    static func pickCandidate(_ candidates: [String]) -> String? {
        let filtered = candidates.filter { u in
            let l = u.lowercased()
            if l.contains("douyinpic") || l.contains(".jpg") || l.contains(".png")
                || l.contains(".webp") || l.contains("cover") || l.contains("avatar") { return false }
            return l.contains(".mp4") || l.contains(".m3u8") || l.contains("douyinvod")
                || l.contains("/play") || l.contains("video")
        }
        func score(_ u: String) -> Int {
            let l = u.lowercased(); var s = 0
            if l.contains(".mp4") { s += 40 }
            if l.contains(".m3u8") { s += 30 }
            if l.contains("qs=0") { s += 20 }
            if l.contains("1080") { s += 12 } else if l.contains("720") { s += 8 }
            if l.contains("playwm") { s -= 15 }
            if l.contains("download") { s -= 10 }
            return s
        }
        guard let best = filtered.max(by: { score($0) < score($1) }) else { return nil }
        return best.replacingOccurrences(of: "playwm", with: "play")
    }
    static func titleFromJSON(_ obj: Any?) -> String? {
        guard let obj else { return nil }
        var found: String?
        func walk(_ o: Any) {
            if found != nil { return }
            if let d = o as? [String: Any] {
                for key in ["desc", "caption", "title", "part"] {
                    if let v = d[key] as? String, v.count >= 2, v.count < 200,
                       !v.hasPrefix("http") { found = v; return }
                }
                for v in d.values { walk(v); if found != nil { return } }
            } else if let a = o as? [Any] {
                for v in a { walk(v); if found != nil { return } }
            }
        }
        walk(obj)
        return found
    }
    static func titleFromHTML(_ html: String) -> String? {
        for p in [#"property="og:title"\s+content="([^"]+)""#,
                  #"content="([^"]+)"\s+property="og:title""#,
                  #"<title>([^<]+)</title>"#] {
            if let re = try? NSRegularExpression(pattern: p),
               let m = re.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)),
               m.numberOfRanges > 1 {
                let t = (html as NSString).substring(with: m.range(at: 1))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count >= 2 { return t }
            }
        }
        return nil
    }
    static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              m.numberOfRanges > 1 else { return nil }
        return (text as NSString).substring(with: m.range(at: 1))
    }

    // MARK: B站（官方 pagelist + playurl html5 mp4）
    static func resolveBilibili(_ url: String) async throws -> ResolvedLink {
        var pageURL = url
        var bvid = firstMatch(#"(BV[0-9A-Za-z]{10})"#, in: url)
        if bvid == nil {
            // b23.tv 短链：跟随重定向拿 BV
            let r = try await fetch(url, referer: "https://www.bilibili.com")
            pageURL = r.finalURL
            bvid = firstMatch(#"(BV[0-9A-Za-z]{10})"#, in: r.finalURL)
                ?? firstMatch(#"(BV[0-9A-Za-z]{10})"#, in: r.text)
        }
        guard let bv = bvid else {
            throw LinkResolveError.platform("B站解析失败：链接里没找到 BV 号（只支持视频投稿链接）")
        }
        let referer = "https://www.bilibili.com/video/\(bv)"
        let pageIndex = max(1, Int(firstMatch(#"[?&]p=(\d+)"#, in: pageURL) ?? "1") ?? 1)
        let list = try await fetch("https://api.bilibili.com/x/player/pagelist?bvid=\(bv)",
                                   referer: referer, ua: desktopUA)
        guard let root = list.json as? [String: Any], (root["code"] as? Int) == 0,
              let pages = root["data"] as? [[String: Any]], !pages.isEmpty else {
            throw LinkResolveError.platform("B站解析失败：分P接口没返回数据（视频可能已删除/需登录）")
        }
        let page = pages[min(pageIndex - 1, pages.count - 1)]
        guard let cid = page["cid"] as? Int else {
            throw LinkResolveError.platform("B站解析失败：没拿到 cid")
        }
        var title = (page["part"] as? String) ?? ""
        // 标题优先投稿标题（view 接口偶尔被拦，失败不影响取流）
        if let view = try? await fetch("https://api.bilibili.com/x/web-interface/view?bvid=\(bv)",
                                       referer: referer, ua: desktopUA),
           let vroot = view.json as? [String: Any],
           let data = vroot["data"] as? [String: Any],
           let t = data["title"] as? String, !t.isEmpty {
            title = pages.count > 1 && !(page["part"] as? String ?? "").isEmpty
                ? "\(t) · \(page["part"] as? String ?? "")" : t
        }
        if title.isEmpty { title = "B站视频 \(bv)" }
        var lastErr = ""
        for qn in [80, 64, 32] {
            let api = "https://api.bilibili.com/x/player/playurl?bvid=\(bv)&cid=\(cid)&qn=\(qn)&fnval=1&platform=html5&high_quality=1"
            guard let r = try? await fetch(api, referer: referer, ua: desktopUA),
                  let root = r.json as? [String: Any] else { continue }
            if (root["code"] as? Int) != 0 {
                lastErr = (root["message"] as? String) ?? "code=\(root["code"] ?? "?")"
                continue
            }
            let data = root["data"] as? [String: Any]
            let durl = (data?["durl"] as? [[String: Any]]) ?? []
            if let first = durl.first, let u = first["url"] as? String, u.hasPrefix("http") {
                return ResolvedLink(url: u, title: title, platform: "B站",
                                    original: url, parsed: true)
            }
            lastErr = "接口没给 mp4 直链"
        }
        throw LinkResolveError.platform("B站解析失败：\(lastErr.isEmpty ? "取流接口无返回" : lastErr)（大会员/付费视频无法解析）")
    }

    // MARK: 抖音（分享页直抓 → iteminfo → 隐藏网页会话）
    static func resolveDouyin(_ url: String) async throws -> ResolvedLink {
        var title: String?
        var candidates: [String] = []
        var awemeID: String?
        if let page = try? await fetch(url, referer: "https://www.douyin.com/") {
            title = titleFromHTML(page.text)
            candidates += mediaCandidates(in: page.text)
            awemeID = firstMatch(#"/(?:video|note)/(\d{10,})"#, in: page.finalURL)
                ?? firstMatch(#"(?:modal_id|aweme_id|item_ids?)=(\d{10,})"#, in: page.finalURL)
                ?? firstMatch(#"/(?:video|note)/(\d{10,})"#, in: page.text)
        }
        if pickCandidate(candidates) == nil, let id = awemeID {
            let apis = [
                "https://www.iesdouyin.com/web/api/v2/aweme/iteminfo/?item_ids=\(id)",
                "https://www.douyin.com/aweme/v1/web/aweme/detail/?aweme_id=\(id)&aid=6383&device_platform=webapp"
            ]
            for api in apis {
                if let r = try? await fetch(api, referer: "https://www.douyin.com/"), !r.data.isEmpty {
                    candidates += mediaCandidates(in: r.text)
                    if title == nil { title = titleFromJSON(r.json) }
                    if pickCandidate(candidates) != nil { break }
                }
            }
        }
        if let direct = pickCandidate(candidates) {
            return ResolvedLink(url: direct, title: cleanTitle(title, fallback: "抖音视频"),
                                platform: "抖音", original: url, parsed: true)
        }
        // 兜底：真实浏览器会话打开分享页，抓页面自己的请求与 <video>
        let scraped = await WebScraper.scrape(url: url)
        if let direct = pickCandidate(scraped.urls) {
            return ResolvedLink(url: direct,
                                title: cleanTitle(scraped.title ?? title, fallback: "抖音视频"),
                                platform: "抖音", original: url, parsed: true)
        }
        throw LinkResolveError.platform("抖音解析失败：页面没给出视频直链（可能需登录/已删除/平台改版），可点「仍投原链接」用浏览器打开")
    }

    // MARK: 快手（分享页 INITIAL_STATE 直抓 → 隐藏网页会话）
    static func resolveKuaishou(_ url: String) async throws -> ResolvedLink {
        var title: String?
        var candidates: [String] = []
        if let page = try? await fetch(url, referer: "https://www.kuaishou.com/") {
            title = titleFromHTML(page.text)
            candidates += mediaCandidates(in: page.text)
            // INITIAL_STATE 里的 videoUrl/photoUrl 字段优先
            for key in ["videoUrl", "photoUrl", "mainUrl"] {
                if let v = firstMatch(#""\#(key)"\s*:\s*"(https?://[^"]+)""#, in: unescape(page.text)) {
                    candidates.insert(v, at: 0)
                }
            }
            if title == nil {
                title = firstMatch(#""caption"\s*:\s*"([^"]{2,120})""#, in: page.text)
            }
        }
        if let direct = pickCandidate(candidates) {
            return ResolvedLink(url: direct, title: cleanTitle(title, fallback: "快手视频"),
                                platform: "快手", original: url, parsed: true)
        }
        let scraped = await WebScraper.scrape(url: url)
        if let direct = pickCandidate(scraped.urls) {
            return ResolvedLink(url: direct,
                                title: cleanTitle(scraped.title ?? title, fallback: "快手视频"),
                                platform: "快手", original: url, parsed: true)
        }
        throw LinkResolveError.platform("快手解析失败：页面没给出视频直链（可能需登录/已删除/平台改版），可点「仍投原链接」用浏览器打开")
    }

    static func cleanTitle(_ t: String?, fallback: String) -> String {
        var s = (t ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - 抖音", "_抖音", " - 快手", "_快手", "_哔哩哔哩_bilibili"] {
            if s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)) }
        }
        return s.isEmpty ? fallback : String(s.prefix(80))
    }
}

// MARK: - 隐藏 WKWebView 抓取（真实浏览器会话）
final class WebScraper: NSObject, WKScriptMessageHandler {
    struct Result { let urls: [String]; let title: String? }
    private var webView: WKWebView?
    private var captured: [String] = []
    private var continuation: CheckedContinuation<Result, Never>?
    private var finished = false

    static func scrape(url: String, timeout: TimeInterval = 16) async -> Result {
        await MainActor.run { WebScraper() }.run(url: url, timeout: timeout)
    }

    @MainActor
    private func run(url: String, timeout: TimeInterval) async -> Result {
        guard let u = URL(string: url) else { return Result(urls: [], title: nil) }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let hook = WKUserScript(source: Self.hookJS, injectionTime: .atDocumentStart,
                                forMainFrameOnly: false)
        config.userContentController.addUserScript(hook)
        config.userContentController.add(self, name: "linkcap")
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700),
                           configuration: config)
        wv.customUserAgent = LinkResolver.mobileUA
        wv.alpha = 0.01
        wv.isUserInteractionEnabled = false
        webView = wv
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first?.windows.first(where: { $0.isKeyWindow }) {
            window.addSubview(wv)
        }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.setValue(LinkResolver.mobileUA, forHTTPHeaderField: "User-Agent")
        wv.load(req)
        return await withCheckedContinuation { cont in
            continuation = cont
            Task { @MainActor in
                let deadline = Date().addingTimeInterval(timeout)
                var title: String?
                while Date() < deadline, !finished {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if finished { break }
                    if let scan = await self.scanPage() {
                        title = scan.title ?? title
                        let all = captured.flatMap { LinkResolver.mediaCandidates(in: $0) } + scan.urls
                        if LinkResolver.pickCandidate(all) != nil {
                            finish(Result(urls: all, title: title)); return
                        }
                    }
                }
                let all = captured.flatMap { LinkResolver.mediaCandidates(in: $0) }
                finish(Result(urls: all, title: title))
            }
        }
    }

    @MainActor
    private func scanPage() async -> Result? {
        guard let wv = webView else { return nil }
        let js = #"""
        (function(){var urls=[];document.querySelectorAll('video,source').forEach(function(e){if(e.src)urls.push(e.src);if(e.currentSrc)urls.push(e.currentSrc);});
        try{var html=document.documentElement.innerHTML;var m=html.match(/https?:[^"'<> ]+?\.(?:mp4|m3u8)[^"'<> ]*/g);if(m)urls=urls.concat(m.slice(0,60));}catch(e){}
        var t='';var og=document.querySelector('meta[property="og:title"]');if(og)t=og.content||'';if(!t)t=document.title||'';
        return JSON.stringify({title:t,urls:urls});})()
        """#
        guard let raw = try? await wv.evaluateJavaScript(js),
              let s = raw as? String,
              let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]
        else { return nil }
        return Result(urls: (obj["urls"] as? [String]) ?? [],
                      title: obj["title"] as? String)
    }

    @MainActor
    private func finish(_ result: Result) {
        guard !finished else { return }
        finished = true
        webView?.stopLoading()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "linkcap")
        webView?.removeFromSuperview()
        webView = nil
        continuation?.resume(returning: result)
        continuation = nil
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        if let s = message.body as? String, captured.count < 12 {
            captured.append(String(s.prefix(1_500_000)))
        }
    }

    private static let hookJS = #"""
    (function(){function send(t){try{if(t&&(t.indexOf('play_addr')>=0||t.indexOf('videoUrl')>=0||t.indexOf('photoUrl')>=0||t.indexOf('.mp4')>=0||t.indexOf('.m3u8')>=0)){window.webkit.messageHandlers.linkcap.postMessage(t.slice(0,1500000));}}catch(e){}}
    var of=window.fetch;if(of){window.fetch=function(){return of.apply(this,arguments).then(function(r){try{r.clone().text().then(send);}catch(e){}return r;});};}
    var oo=XMLHttpRequest.prototype.open,os=XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open=function(m,u){this.__u=u;return oo.apply(this,arguments);};
    XMLHttpRequest.prototype.send=function(){var x=this;x.addEventListener('load',function(){try{send(x.responseText);}catch(e){}});return os.apply(this,arguments);};})();
    """#
}

// MARK: - 历史记录编码（标题 + 直链，兼容旧版纯 URL）
enum CastHistoryCodec {
    static func encode(title: String, url: String) -> String {
        let t = title.replacingOccurrences(of: "\t", with: " ")
                     .replacingOccurrences(of: "\n", with: " ")
        return t.isEmpty ? url : "\(t)\t\(url)"
    }
    static func decode(_ entry: String) -> (title: String, url: String) {
        let parts = entry.split(separator: "\t", maxSplits: 1).map(String.init)
        if parts.count == 2 { return (parts[0], parts[1]) }
        return ("", entry)
    }
}

// MARK: - 投屏解析状态助手（三处链接投屏共用）
@MainActor
final class LinkCastHelper: ObservableObject {
    @Published var resolving = false
    @Published var message = ""
    @Published var errorText = ""
    @Published var pendingOriginal: String?

    func cast(text: String, action: @escaping (ResolvedLink) -> Void) {
        guard !resolving else { return }
        errorText = ""; message = ""; pendingOriginal = nil
        guard let extracted = LinkResolver.extractURL(from: text) else {
            errorText = LinkResolveError.noURL.errorDescription ?? "没找到链接"
            return
        }
        if let platform = LinkResolver.platform(of: extracted) {
            resolving = true
            message = "正在解析\(platform)链接…"
        }
        Task {
            do {
                let resolved = try await LinkResolver.resolve(text: text)
                resolving = false
                message = resolved.parsed
                    ? "已解析\(resolved.platform)：\(resolved.title)"
                    : ""
                action(resolved)
            } catch {
                resolving = false
                message = ""
                errorText = error.localizedDescription
                pendingOriginal = extracted
            }
        }
    }
}

struct LinkResolveStatusView: View {
    @ObservedObject var helper: LinkCastHelper
    var onCastOriginal: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if helper.resolving {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(helper.message).font(.footnote).foregroundStyle(.secondary)
                }
            } else if !helper.message.isEmpty {
                Text(helper.message).font(.footnote).foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !helper.errorText.isEmpty {
                Text(helper.errorText).font(.footnote).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if let original = helper.pendingOriginal {
                    Button("仍投原链接") { onCastOriginal(original) }
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
