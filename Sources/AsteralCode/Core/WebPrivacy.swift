import Foundation
import WebKit

/// Cookie refusal for every web view in Asteral Code (Preview, Duo's browser, design captures, artifacts):
/// - nothing is stored on disk (non-persistent data store);
/// - third-party cookies are blocked outright (a WebKit content rule);
/// - cookie and consent banners are declined automatically: a script clicks "Reject all" (or its equivalent in
///   common languages and consent platforms, Google's included) whenever one appears, in every frame.
@MainActor
enum WebPrivacy {
    private static var rules: WKContentRuleList?
    private static var compiling = false
    /// Controllers created before the rule list was ready; they get it as soon as it is.
    private static let waiting = NSHashTable<WKUserContentController>.weakObjects()

    /// Call before creating the web view (after setting any custom user content controller).
    static func apply(to config: WKWebViewConfiguration) {
        config.websiteDataStore = .nonPersistent()
        let controller = config.userContentController
        controller.addUserScript(WKUserScript(source: declineScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        if let rules { controller.add(rules) } else { waiting.add(controller); compile() }
    }

    /// Compiles the rule list once; the compiled file stays in `data/code/webkit-rules`.
    static func compile() {
        guard rules == nil, !compiling else { return }
        compiling = true
        let folder = CodePaths.dir(CodePaths.data.appendingPathComponent("webkit-rules", isDirectory: true))
        guard let store = WKContentRuleListStore(url: folder) else { compiling = false; return }
        let json = #"[{"trigger":{"url-filter":".*","load-type":["third-party"]},"action":{"type":"block-cookies"}}]"#
        store.compileContentRuleList(forIdentifier: "asteral-no-third-party-cookies", encodedContentRuleList: json) { list, _ in
            Task { @MainActor in
                compiling = false
                guard let list else { return }
                rules = list
                for c in waiting.allObjects { c.add(list) }
                waiting.removeAllObjects()
            }
        }
    }

    /// Finds a consent banner's decline button and clicks it. Only buttons inside something that talks about
    /// cookies or consent (or on a consent page, or a known consent platform's own button) are touched, so
    /// ordinary "Decline" buttons on a page are left alone.
    static let declineScript = #"""
    (() => {
      if (window.__asteralNoCookies) return; window.__asteralNoCookies = true;
      const known = ['#onetrust-reject-all-handler', '#didomi-notice-disagree-button', '#CybotCookiebotDialogBodyButtonDecline',
        '#CybotCookiebotDialogBodyLevelButtonLevelOptinDeclineAll', '[data-testid="uc-deny-all-button"]', '#truste-consent-required',
        '#axeptio_btn_dismiss', '.cky-btn-reject', '.cmplz-deny', '.osano-cm-denyAll', '.cm-btn-decline', '.iubenda-cs-reject-btn',
        '[data-tid="banner-decline"]', 'button.sp_choice_type_REJECT_ALL', '.fc-cta-do-not-consent', '#tarteaucitronAllDenied2',
        '.js-cookie-consent-reject', '[data-cookiebanner="reject_button"]'];
      const phrases = ['reject all', 'reject all cookies', 'reject cookies', 'reject', 'decline all', 'decline', 'decline cookies',
        'deny all', 'deny', 'refuse all', 'refuse', 'only necessary', 'only necessary cookies', 'only essential cookies',
        'necessary cookies only', 'use necessary cookies only', 'essential cookies only', 'reject non-essential',
        'continue without accepting', 'do not consent', 'disagree', 'i do not accept',
        'tout refuser', 'refuser tout', 'refuser', 'tout rejeter', 'rejeter', 'continuer sans accepter', 'refuser les cookies',
        'alle ablehnen', 'ablehnen', 'nur notwendige', 'nur notwendige cookies', 'nur erforderliche cookies',
        'rechazar todo', 'rechazar todas', 'rechazar', 'rifiuta tutto', 'rifiuta', 'alles weigeren', 'weigeren',
        'rejeitar tudo', 'rejeitar', 'odrzuć wszystkie', 'hylkää kaikki', 'hylkää', 'avvisa alla', 'afvis alle', 'avslå alle',
        'avvis alle', 'отклонить все'];
      const context = /cookie|consent|gdpr|rgpd|privacy|confidentialit|datenschutz|evästee|cookies/i;
      const consentPage = /^consent\./.test(location.hostname);
      const norm = s => (s || '').replace(/\s+/g, ' ').trim().toLowerCase().replace(/[.!]$/, '');
      let clicks = 0;
      const inConsent = el => {
        if (consentPage) return true;
        for (let n = el, i = 0; n && i < 10; n = n.parentElement, i++) {
          const tag = (n.id || '') + ' ' + (typeof n.className === 'string' ? n.className : '');
          if (/cookie|consent|cmp|gdpr|privacy/i.test(tag)) return true;
          if (i >= 2 && n.innerText && n.innerText.length < 6000 && context.test(n.innerText)) return true;
        }
        return false;
      };
      const visible = el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
      const tryDecline = () => {
        if (clicks >= 3) return;
        for (const sel of known) {
          const el = document.querySelector(sel);
          if (el && visible(el) && !el.__asteralClicked) { el.__asteralClicked = true; el.click(); clicks++; return; }
        }
        const candidates = document.querySelectorAll('button, [role="button"], input[type="button"], input[type="submit"], a');
        for (const el of candidates) {
          if (el.__asteralClicked || !visible(el)) continue;
          const t = norm(el.innerText || el.value || el.getAttribute('aria-label'));
          if (!t || t.length > 60 || !phrases.includes(t)) continue;
          if (!inConsent(el)) continue;
          el.__asteralClicked = true; el.click(); clicks++; return;
        }
      };
      tryDecline();
      const obs = new MutationObserver(() => tryDecline());
      obs.observe(document.documentElement, { childList: true, subtree: true });
      let n = 0; const timer = setInterval(() => { tryDecline(); if (++n > 20) { clearInterval(timer); obs.disconnect(); } }, 750);
    })();
    """#
}
