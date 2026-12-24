// Opens one page in a WKWebView (what Chrome and Safari use on iPhone) and reports what it costs:
// page events, web process deaths, and every layer WebKit had to allocate.
import UIKit
import WebKit

let env = ProcessInfo.processInfo.environment
let t0 = Date()
func log(_ s: String) {
    print(String(format: "[%5.1f] %@", Date().timeIntervalSince(t0), s))
    fflush(stdout)
}

final class ProbeVC: UIViewController, WKNavigationDelegate {
    var web: WKWebView!
    var deaths = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .darkGray
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        if let b = env["PROBE_JS"], let d = Data(base64Encoded: b), let s = String(data: d, encoding: .utf8), !s.isEmpty {
            c.userContentController.addUserScript(WKUserScript(source: s, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        web = WKWebView(frame: .zero, configuration: c)
        web.navigationDelegate = self
        view.addSubview(web)
        web.load(URLRequest(url: URL(string: env["PROBE_URL"] ?? "about:blank")!))
        watchLayers()
        // Everything is timed from the end of the page load, so a slow machine does not measure an empty page.
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { self.begin("no finish after 45 s") }
        for m in (env["PROBE_MODE"] ?? "").split(separator: ",").map(String.init) where m.hasPrefix("pos:") { wantY = CGFloat(Double(m.dropFirst(4)) ?? 0) }
    }

    var begun = false
    func begin(_ why: String) {
        guard !begun else { return }
        begun = true
        log("begin (\(why))")
        let last = (env["PROBE_DUMP_AT"] ?? "10").split(separator: ",").compactMap { Double($0) }
        for s in last { DispatchQueue.main.asyncAfter(deadline: .now() + s) { self.dump("t=\(Int(s))") } }
        DispatchQueue.main.asyncAfter(deadline: .now() + (last.max() ?? 10) + 2.5) { log("END deaths=\(self.deaths)") }
        // Modes: "scroll" = flick down the whole page; "pos:Y" = sit at Y (as after a reload);
        // "reload:S" = reload every S seconds, which is what a shopper does after a crash.
        for m in (env["PROBE_MODE"] ?? "").split(separator: ",").map(String.init) {
            if m == "scroll" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.flick() } }
            if m.hasPrefix("reload:"), let s = Double(m.dropFirst(7)) {
                Timer.scheduledTimer(withTimeInterval: s, repeats: true) { _ in log("reload"); self.web.reload() }
            }
        }
    }

    // Ten times a second: how many layers exist and how many megabytes of pixels they hold. The burst
    // right after load lasts under a second, so a dump at a fixed time misses it.
    var peak = (mb: 0.0, painted: 0, total: 0, at: 0.0), series: [String] = [], ticks = 0
    func watchLayers() {
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            var n = 0, p = 0, px = 0.0
            func walk(_ l: CALayer) {
                n += 1
                if l.contents != nil { let s = l.contentsScale; p += 1; px += Double(l.bounds.width * s * l.bounds.height * s) }
                l.sublayers?.forEach(walk)
            }
            walk(self.web.layer)
            let mb = px * 4 / 1048576, t = Date().timeIntervalSince(t0)
            if mb > self.peak.mb { self.peak = (mb, p, n, t) }
            self.ticks += 1
            if self.ticks % 4 == 0 { self.series.append(String(format: "%.1fs:%d/%d/%.0f", t, n, p, mb)) }
        }
    }

    var wantY: CGFloat = 0
    func flick() {
        let sv = web.scrollView
        let maxY = sv.contentSize.height - sv.bounds.height
        guard sv.contentOffset.y < maxY - 5 else { log("bottom"); return }
        sv.setContentOffset(CGPoint(x: 0, y: min(maxY, sv.contentOffset.y + 420)), animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { self.flick() }
    }
    func settle(_ tries: Int = 0) {
        guard wantY > 0, tries < 600 else { return }
        let sv = web.scrollView
        if sv.contentSize.height > wantY + sv.bounds.height { sv.setContentOffset(CGPoint(x: 0, y: wantY), animated: false); log("at y=\(Int(wantY))"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.settle(tries + 1) }
    }

    // Room for a browser's own bars, as in the shopper's screenshot.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        web.frame = CGRect(x: 0, y: 105, width: view.bounds.width, height: view.bounds.height - 105 - 95)
    }

    func webView(_ w: WKWebView, didCommit n: WKNavigation!) { log("commit \(w.url?.absoluteString ?? "")"); settle() }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { log("finished"); begin("finished") }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { log("fail \(e.localizedDescription)") }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { log("fail \(e.localizedDescription)") }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        deaths += 1
        log("WEB PROCESS DIED (\(deaths))")
        if deaths < 6 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { w.reload() } }
    }

    /// Which part of the page owns the layers: one line per section, with the kinds and sizes it is made of.
    func bySection(_ label: String) {
        struct L { var y: Double; var kind: String; var w: Int; var h: Int; var name: String; var painted: Bool }
        var all: [L] = []
        func walk(_ l: CALayer) {
            let r = l.convert(l.bounds, to: web.scrollView.layer)
            let kind = l.delegate.map { String(describing: type(of: $0)) } ?? String(describing: type(of: l))
            all.append(L(y: Double(r.midY), kind: kind, w: Int(l.bounds.width), h: Int(l.bounds.height), name: l.name ?? "", painted: l.contents != nil))
            l.sublayers?.forEach(walk)
        }
        walk(web.layer)
        web.evaluateJavaScript("""
        JSON.stringify([...document.querySelectorAll('#main>*,.top,.tabbar,.wa-fab')].map(e=>{const r=e.getBoundingClientRect();return [Math.round(r.top+scrollY),Math.round(r.height),(e.className||e.tagName).toString().slice(0,34)]}))
        """) { r, _ in
            guard let t = r as? String, let d = t.data(using: .utf8), let secs = try? JSONSerialization.jsonObject(with: d) as? [[Any]] else { return }
            func line(_ who: String, _ ls: [L]) {
                guard ls.count > 5 else { return }
                func top(_ key: (L) -> String, _ n: Int) -> String {
                    Dictionary(grouping: ls, by: key).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }.prefix(n).map { "\($0.0)x\($0.1)" }.joined(separator: " ")
                }
                log("SECTION \(label) \(ls.count) layers, \(ls.filter { $0.painted }.count) painted | \(who) | \(top({ $0.kind }, 5)) | sizes \(top({ "\($0.w)*\($0.h)" }, 9)) | names \(top({ String($0.name.prefix(60)) }, 6))")
            }
            var used = 0
            for s in secs where (s[2] as? String ?? "").contains("sr-only") == false {
                let y = (s[0] as? Double) ?? 0, h = (s[1] as? Double) ?? 0
                let mine = all.filter { $0.y >= y && $0.y < y + h }
                used += mine.count
                line("\(s[2]) at \(Int(y))", mine)
            }
            log("SECTION \(label) all \(all.count), in sections \(used)")
        }
    }

    func dump(_ label: String) {
        log(String(format: "PEAK %@ %.0fMB in %d painted of %d layers at %.1fs", label, peak.mb, peak.painted, peak.total, peak.at))
        log("SERIES total/painted/MB " + series.joined(separator: " ")); series = []
        var n = 0, painted = 0, backdrop = 0, filtered = 0
        var px = 0.0
        var rows: [(Double, String)] = []
        func walk(_ l: CALayer) {
            n += 1
            let cls = String(describing: type(of: l))
            if cls.contains("Backdrop") { backdrop += 1 }
            if let f = l.filters, !f.isEmpty { filtered += 1 }
            if l.contents != nil {
                let s = l.contentsScale
                let a = Double(l.bounds.width * s * l.bounds.height * s)
                painted += 1
                px += a
                let r = l.convert(l.bounds, to: web.scrollView.layer)
                rows.append((a, String(format: "%.1fMB %dx%d @%.1f y=%d x=%d %@", a * 4 / 1048576, Int(l.bounds.width), Int(l.bounds.height), s, Int(r.minY), Int(r.minX), cls)))
            }
            l.sublayers?.forEach(walk)
        }
        walk(web.layer)
        log("LAYERS \(label) total=\(n) painted=\(painted) area=\(String(format: "%.0f", px * 4 / 1048576))MB backdrop=\(backdrop) filtered=\(filtered)")
        if env["PROBE_TOP"] == "1" {
            // Same-size layers in one band of the page are one row of cards: group them.
            var g: [String: (Int, Double)] = [:]
            for (a, s) in rows {
                let p = s.split(separator: " ")
                let y = Int(p[3].dropFirst(2)) ?? 0
                let k = "\(p[1]) y~\(y / 100 * 100)"
                let o = g[k] ?? (0, 0)
                g[k] = (o.0 + 1, o.1 + a * 4 / 1048576)
            }
            for (k, v) in g.sorted(by: { $0.value.1 > $1.value.1 }).prefix(40) { log(String(format: "  %6.1fMB in %3d layers  %@", v.1, v.0, k)) }
        }
        if env["PROBE_TOP"] == "1" { bySection(label) }
        web.evaluateJavaScript("""
        (function(){const a=document.getAnimations?document.getAnimations():[];const im=[...document.images];const done=im.filter(i=>i.complete&&i.naturalWidth);
        const u={};done.forEach(i=>{const s=i.currentSrc;const w=+(/[?&]w=(\\d+)/.exec(s)||[])[1]||i.naturalWidth;u[s]=w*w*(i.naturalHeight/i.naturalWidth)*4});
        return JSON.stringify({nodes:document.querySelectorAll('*').length,height:document.documentElement.scrollHeight,y:Math.round(scrollY),images:im.length,loaded:done.length,unique:Object.keys(u).length,decodedMB:Math.round(Object.values(u).reduce((x,y)=>x+y,0)/1048576),anims:a.length,running:a.filter(x=>x.playState==='running').length,clones:document.querySelectorAll('[data-clone]').length,rv:document.querySelectorAll('.rv:not(.in)').length,ua:navigator.userAgent.slice(0,80)})})()
        """) { r, e in log("PAGE \(label) \(r as? String ?? String(describing: e))") }
    }
}

// iOS 27 refuses to start an app without scenes.
final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ s: UIScene, willConnectTo session: UISceneSession, options o: UIScene.ConnectionOptions) {
        guard let ws = s as? UIWindowScene else { return }
        window = UIWindow(windowScene: ws)
        window!.rootViewController = ProbeVC()
        window!.makeKeyAndVisible()
    }
}

final class App: UIResponder, UIApplicationDelegate {
    func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options o: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: "Default", sessionRole: s.role)
        c.delegateClass = Scene.self
        return c
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(App.self))
