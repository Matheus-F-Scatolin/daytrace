import Foundation
import Testing
@testable import WorklensCore

private struct NoScripting: BrowserURLScripting {
    var mode: String?
    func frontTabURL(bundleID: String, script: String) -> String? { nil }
    func frontWindowMode(bundleID: String, script: String) -> String? { mode }
}

/// `readable` is a Mac with Accessibility; without it only the page's own title is there.
private func decision(
    _ title: String, in bundleID: String, readable: Bool = true, mode: String? = nil,
    config: Config = .defaults()
) -> PrivacyDecision {
    let resolved = ForegroundContextCollector.resolve(
        bundleID: bundleID, header: readable ? AXHeader(pid: 7, windowTitle: title) : nil,
        windowListTitle: { title }, config: config, scripting: NoScripting(mode: mode)
    )
    let context = ForegroundContext(
        bundleID: bundleID, windowTitle: resolved.windowTitle, policySite: resolved.policySite,
        isPrivateWindow: resolved.isPrivateWindow
    )
    return PrivacyPolicy(config: config).decision(for: context)
}

@Suite("Private browser windows")
struct PrivateWindowTests {
    @Test("a private window is never captured, whichever browser and language", arguments: [
        ("com.google.Chrome", "New Tab - Google Chrome (Incognito)"),
        ("com.google.Chrome", "Example Domain - Google Chrome (Incognito)"),
        ("com.google.Chrome", "New Incognito Tab - Google Chrome (Incognito)"),
        ("com.google.Chrome", "Example Domain - Google Chrome (Janela anônima)"),
        ("org.mozilla.firefox", "Example Domain — Mozilla Firefox Private Browsing"),
        ("org.mozilla.firefox", "Example Domain — Mozilla Firefox (Private Browsing)"),
        ("com.brave.Browser", "Example Domain - Brave (Private)"),
        ("com.microsoft.edgemac", "Example Domain - Microsoft Edge (InPrivate)"),
        ("com.microsoft.edgemac", "Bing - InPrivate - Microsoft Edge"),
        ("com.apple.Safari", "Example Domain, Private Browsing"),
        ("com.apple.Safari", "Example Domain — Navegação Privada"),
        // Read off real Chrome windows on 2026-12-29, one per language.
        ("com.google.Chrome", "Erro de rede - Google Chrome (Modo anônimo)"),
        ("com.google.Chrome", "ネットワーク エラー - Google Chrome（シークレット モード）"),
        ("com.google.Chrome", "网络错误 - Google Chrome（无痕）"),
        ("com.google.Chrome", "خطأ في الشبكة - Google Chrome (التصفح المتخفي)"),
        ("com.google.Chrome", "Netzwerkfehler - Google Chrome (anonym)"),
        ("com.google.Chrome", "Example Domain - Google Chrome (Guest)"),
        ("com.brave.Browser", "Example Domain - Brave Browser (Private)"),
        ("org.mozilla.firefox", "Example Domain — Navegação privativa"),
        ("org.mozilla.firefox", "Mozilla Firefox — Private Browsing"),
    ])
    func privateWindowIsBlocked(bundleID: String, title: String) {
        #expect(decision(title, in: bundleID).isRedacted)
    }

    @Test("an ordinary window stays captured", arguments: [
        ("com.google.Chrome", "Example Domain - Google Chrome"),
        ("com.google.Chrome", "Example Domain - Google Chrome - Ana (Work)"),
        ("com.google.Chrome", "Report (final) - Google Chrome"),
        ("com.google.Chrome", "Get - Google Chrome (beta) - Google Chrome"),
        ("com.google.Chrome", "What is InPrivate mode? - Google Chrome"),
        ("com.microsoft.edgemac", "InPrivate explained - Microsoft Edge"),
        ("org.mozilla.firefox", "Navegação privada: um guia — Mozilla Firefox"),
        ("com.apple.Safari", "Example Domain"),
        ("com.apple.dt.Xcode", "Example - Google Chrome (Incognito)"),
    ])
    func ordinaryWindowIsAllowed(bundleID: String, title: String) {
        // Without the title patterns, which would match some of these page titles on their own.
        var config = Config.defaults()
        config.blockedTitlePatterns = []
        #expect(decision(title, in: bundleID, config: config) == .allow)
    }

    @Test("your own title patterns cannot let a private window through")
    func ownPatternsDoNotReplaceTheRule() {
        var config = Config.defaults()
        config.blockedTitlePatterns = ["Payroll"]
        let decision = decision(
            "Example Domain - Google Chrome (Incognito)", in: "com.google.Chrome", config: config
        )
        #expect(decision.skipReason == .blockedPrivateWindow)
    }

    @Test("without Accessibility the browser is asked, and only the browser")
    func asksTheBrowserWithoutAccessibility() {
        let chrome = "com.google.Chrome"
        #expect(decision("Example", in: chrome, readable: false, mode: "incognito").isRedacted)
        #expect(decision("Example", in: chrome, readable: false, mode: "normal") == .allow)
        #expect(decision("Example", in: chrome, readable: false, mode: nil) == .allow)
        // With Accessibility the title already answered, so nothing is sent to the browser.
        #expect(decision("Example - Google Chrome", in: chrome, mode: "incognito") == .allow)
    }

    @Test("the mark is never stored, and never part of what counts as a change")
    func markStaysOutOfRows() throws {
        let plain = ForegroundContext(bundleID: "com.google.Chrome", windowTitle: "Example")
        var marked = plain
        marked.isPrivateWindow = true
        #expect(marked.signature == plain.signature)
        let json = try JSONEncoder().encode(marked)
        #expect(!String(decoding: json, as: UTF8.self).contains("rivate"))
        #expect(try JSONDecoder().decode(ForegroundContext.self, from: json).isPrivateWindow == false)
    }
}
