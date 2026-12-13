// Native Amazon browser for the Auditor app, ported from the earlier SwiftUI
// web-view app. Opened from Flutter over the "auditor/amazon_sync" channel
// (see AmazonSyncPlugin.swift); captured pages go to /api/v1/amazon/captures.
import SwiftUI
import WebKit

/// An Amazon login with its own cookie jar, so two Amazon accounts can stay signed in side by side.
struct AmazonLogin: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
}

@MainActor
final class AmazonLogins: ObservableObject {
    private let key = "amazonLogins"
    @Published var all: [AmazonLogin] { didSet { save() } }
    @Published var selectedID: UUID? { didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: key + ".selected") } }

    init() {
        let data = UserDefaults.standard.data(forKey: key)
        all = data.flatMap { try? JSONDecoder().decode([AmazonLogin].self, from: $0) } ?? []
        selectedID = UserDefaults.standard.string(forKey: key + ".selected").flatMap(UUID.init) ?? all.first?.id
        if all.isEmpty { add(name: "Account 1") }
    }

    var selected: AmazonLogin? { all.first { $0.id == selectedID } ?? all.first }

    func add(name: String) {
        let login = AmazonLogin(id: UUID(), name: name)
        all.append(login)
        selectedID = login.id
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
    }
}

enum AmazonPage: String, CaseIterable {
    case payments = "Your Payments", orders = "Orders", giftCard = "Gift Card"

    var url: URL {
        switch self {
        case .payments: URL(string: "https://www.amazon.com/cpe/yourpayments/transactions")!
        case .orders: URL(string: "https://www.amazon.com/your-orders/orders")!
        case .giftCard: URL(string: "https://www.amazon.com/gp/css/gc/balance")!
        }
    }
}

/// Drives the Amazon web view: captures each page, sends it to Auditor, and pages on.
@MainActor
final class AmazonSyncer: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var log: [String] = []
    @Published var running = false
    @Published var canGoBack = false
    private(set) var web: WKWebView!
    private var stopRequested = false

    // Desktop pages: they list more per page and are what Auditor's readers expect.
    private static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"

    func makeWebView(for login: AmazonLogin) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: login.id)
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = Self.desktopUA
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        self.web = web
        web.load(URLRequest(url: AmazonPage.payments.url))
        return web
    }

    func open(_ page: AmazonPage) { web.load(URLRequest(url: page.url)) }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { canGoBack = webView.canGoBack }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { canGoBack = webView.canGoBack }

    func stop() { stopRequested = true }

    /// `all`: keep paging (and walk back through order-history years) even past pages
    /// Auditor already has. Otherwise stop at the first page with nothing new.
    func sync(all: Bool, account: String, server: AuditorServer) async {
        running = true
        stopRequested = false
        defer { running = false }
        var years: [URL]?
        var pages = 0

        while !stopRequested, pages < 80 {
            await waitForLoad()
            guard let url = web.url?.absoluteString,
                  let html = try? await web.evaluateJavaScript("document.documentElement.outerHTML") as? String else {
                return note("Couldn't read this page.")
            }
            let reply: [String: Any]
            do { reply = try await server.postCapture(account: account, url: url, html: html) }
            catch { return note("Couldn't reach Auditor: \(error.localizedDescription)") }
            pages += 1

            if let error = reply["error"] as? String, !error.isEmpty { return note("Error: \(error)") }
            let kind = reply["kind"] as? String ?? "other"
            let found = reply["found"] as? Int ?? 0
            let new = reply["new"] as? Int ?? 0
            note("\(label(kind)) page \(pages): \(found) found, \(new) new")

            if kind == "other" { return note("Auditor doesn't read this page. Open Your Payments, Orders or Gift Card.") }
            if found == 0 { return note("Nothing found here. Are you signed in?") }
            if !all && new == 0 { return note("Up to date.") }

            if await clickNext() { continue }

            if all && kind == "orders" {
                if years == nil { years = await orderYears() }
                if let next = years?.first {
                    years?.removeFirst()
                    note("Moving to \(next.query?.replacingOccurrences(of: "timeFilter=year-", with: "") ?? "older orders")…")
                    web.load(URLRequest(url: next))
                    continue
                }
            }
            return note("Reached the last page.")
        }
        if stopRequested { note("Stopped.") }
    }

    /// Sends this login's Amazon cookies to Auditor so the server can fetch new
    /// orders and payments on its own. Skipped until Amazon is signed in.
    func saveSession(account: String, server: AuditorServer) async {
        guard let web else { return }
        let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
            .filter { $0.domain.hasSuffix("amazon.com") }
        guard cookies.contains(where: { ["at-main", "sess-at-main", "x-main"].contains($0.name) }) else { return }

        let iso = ISO8601DateFormatter()
        let payload: [[String: String]] = cookies.map { c in
            var item = ["name": c.name, "value": c.value, "domain": c.domain, "path": c.path]
            if let expires = c.expiresDate { item["expires_at"] = iso.string(from: expires) }
            return item
        }
        do {
            try await server.postSession(account: account, cookies: payload, userAgent: Self.desktopUA)
            if !sessionNoted { note("Auto-sync on: Auditor checks Amazon every 15 minutes."); sessionNoted = true }
        } catch {
            note("Couldn't turn on auto-sync: \(error.localizedDescription)")
        }
    }
    private var sessionNoted = false

    private func note(_ line: String) {
        log.append(line)
        if log.count > 50 { log.removeFirst(log.count - 50) }
    }

    private func label(_ kind: String) -> String {
        ["payments": "Your Payments", "orders": "Orders", "gift_card": "Gift card"][kind] ?? "Page"
    }

    private func waitForLoad() async {
        for _ in 0..<60 where web.isLoading { try? await Task.sleep(for: .milliseconds(250)) }
        try? await Task.sleep(for: .milliseconds(1200))   // let late scripts fill the page
    }

    private func pageMarker() async -> String {
        let js = "location.href + '|' + (document.body ? document.body.innerText.length + ':' + document.body.innerText.slice(0, 400) : '')"
        return (try? await web.evaluateJavaScript(js) as? String) ?? ""
    }

    /// Clicks the page's "Next" control and waits until the page actually changes.
    private func clickNext() async -> Bool {
        let before = await pageMarker()
        let js = """
        (() => {
          const off = el => el.disabled || el.closest('.a-disabled, [aria-disabled="true"]');
          const pag = document.querySelector('ul.a-pagination li.a-last:not(.a-disabled) a');
          if (pag) { pag.click(); return true; }
          const label = el => (el.innerText || el.value || el.getAttribute('aria-label') || '').trim();
          const next = [...document.querySelectorAll('a, button, input[type=submit], span.a-button-text')]
            .find(el => /^next( page)?\\s*[→›>]?$/i.test(label(el)) && !off(el));
          if (!next) return false;
          const target = next.matches('span') ? (next.closest('.a-button')?.querySelector('input, button') || next) : next;
          target.click();
          return true;
        })()
        """
        guard (try? await web.evaluateJavaScript(js) as? Bool) == true else { return false }
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(250))
            if web.isLoading { continue }
            if await pageMarker() != before { return true }
        }
        return false
    }

    private func orderYears() async -> [URL] {
        let js = """
        [...document.querySelectorAll('select[name="timeFilter"] option, #time-filter option')]
          .map(o => o.value).filter(v => /^year-\\d{4}$/.test(v))
        """
        let values = (try? await web.evaluateJavaScript(js) as? [String]) ?? []
        let current = web.url?.query ?? ""
        return values.filter { !current.contains($0) }.compactMap {
            URL(string: "https://www.amazon.com/your-orders/orders?timeFilter=\($0)")
        }
    }
}

private struct AmazonWebView: UIViewRepresentable {
    let syncer: AmazonSyncer
    let login: AmazonLogin
    func makeUIView(context: Context) -> WKWebView { syncer.makeWebView(for: login) }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct AmazonBrowser: View {
    let server: AuditorServer
    let onDone: () -> Void
    @StateObject private var logins = AmazonLogins()
    @StateObject private var syncer = AmazonSyncer()
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("Done") {
                    syncer.stop()
                    if let login = logins.selected {
                        let syncer = syncer, server = server
                        Task { await syncer.saveSession(account: login.name, server: server) }
                    }
                    onDone()
                }
                Spacer()
                Menu {
                    ForEach(logins.all) { login in
                        Button { logins.selectedID = login.id } label: {
                            if login.id == logins.selected?.id { Label(login.name, systemImage: "checkmark") } else { Text(login.name) }
                        }
                    }
                    Divider()
                    Button("Add Amazon account…") { newName = "Account \(logins.all.count + 1)"; naming = true }
                } label: {
                    Label(logins.selected?.name ?? "Amazon", systemImage: "person.crop.circle").font(.subheadline.weight(.semibold))
                }
                Spacer()
                Button { syncer.web?.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!syncer.canGoBack)
                Button { syncer.web?.reload() } label: { Image(systemName: "arrow.clockwise") }
            }
            .padding(.horizontal).padding(.vertical, 10)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(AmazonPage.allCases, id: \.self) { page in
                        Button(page.rawValue) { syncer.open(page) }.buttonStyle(.bordered).controlSize(.small)
                    }
                }.padding(.horizontal)
            }
            .padding(.bottom, 8)

            if let login = logins.selected {
                AmazonWebView(syncer: syncer, login: login).id(login.id)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if syncer.running {
                        ProgressView()
                        Text("Syncing…").font(.subheadline)
                        Spacer()
                        Button("Stop") { syncer.stop() }.buttonStyle(.bordered)
                    } else {
                        Button { run(all: false) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                            .buttonStyle(.borderedProminent)
                        Button("All Pages") { run(all: true) }.buttonStyle(.bordered)
                        Spacer()
                    }
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(syncer.log.enumerated()), id: \.offset) { i, line in
                                Text(line).font(.caption.monospaced()).foregroundStyle(.secondary).id(i)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 64)
                    .onChange(of: syncer.log.count) { _, n in proxy.scrollTo(n - 1) }
                }
            }
            .padding()
            .background(.bar)
        }
        .alert("Name this Amazon account", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Add") { if !newName.trimmingCharacters(in: .whitespaces).isEmpty { logins.add(name: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each account gets its own Amazon sign-in. Use a name like \"Arun\" or \"Lavanya\".")
        }
    }

    private func run(all: Bool) {
        guard let login = logins.selected else { return }
        Task {
            await syncer.sync(all: all, account: login.name, server: server)
            await syncer.saveSession(account: login.name, server: server)
        }
    }
}
