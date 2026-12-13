// Agent tools: what Ivennbee can do on the Mac when the AI asks for it.
// The chat page decides which calls need the user's OK; this file only carries them out.
import Cocoa
import Carbon
import ApplicationServices

enum AgentTools {
    /// Points per screenshot pixel, from the last look_at_screen (used to map click coordinates).
    static var shotScale: CGFloat = 1

    // MARK: entry point
    static func run(_ name: String, _ a: [String: Any], done: @escaping ([String: Any]) -> Void) {
        func ok(_ s: String) { done(["text": s]) }
        switch name {
        case "open_url":
            guard var s = a["url"] as? String else { return ok("error: url missing") }
            if !s.contains("://") { s = "https://" + s }
            guard let u = URL(string: s) else { return ok("error: bad url") }
            NSWorkspace.shared.open(u)
            after(1.5) { ok("opened \(s) in the default browser") }
        case "open_app":
            guard let n = a["name"] as? String else { return ok("error: name missing") }
            shell("open -a \(quote(n))", timeout: 15) { out, code in ok(code == 0 ? "opened \(n)" : "error: \(out)") }
        case "fetch_page":
            guard let s = a["url"] as? String, let u = URL(string: s.contains("://") ? s : "https://" + s) else { return ok("error: bad url") }
            fetchText(u) { ok($0) }
        case "browser_page":
            browserPage { ok($0) }
        case "browser_js":
            guard let js = a["code"] as? String else { return ok("error: code missing") }
            browserJS(js) { ok($0) }
        case "look_at_screen":
            screenshot { done($0) }
        case "click":
            guard ensureAccessibility(done) else { return }
            let x = num(a["x"]), y = num(a["y"])
            click(CGPoint(x: x * shotScale, y: y * shotScale), count: (a["double"] as? Bool) == true ? 2 : 1)
            after(0.6) { ok("clicked at (\(Int(x)), \(Int(y)))") }
        case "type_text":
            guard ensureAccessibility(done) else { return }
            typeText((a["text"] as? String) ?? "")
            after(0.4) { ok("typed text") }
        case "press_key":
            guard ensureAccessibility(done) else { return }
            let k = (a["key"] as? String) ?? ""
            ok(pressKey(k) ? "pressed \(k)" : "error: unknown key \(k)")
        case "scroll":
            guard ensureAccessibility(done) else { return }
            let dy = Int32(num(a["amount"], 5)) * ((a["direction"] as? String) == "up" ? 1 : -1)
            CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            after(0.4) { ok("scrolled") }
        case "run_shell":
            shell((a["command"] as? String) ?? "", timeout: 60) { out, code in ok("exit \(code)\n\(out)") }
        case "applescript":
            osa((a["script"] as? String) ?? "") { ok($0) }
        default:
            ok("error: unknown tool \(name)")
        }
    }

    // MARK: helpers
    static func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    static func num(_ v: Any?, _ d: Double = 0) -> CGFloat { CGFloat((v as? NSNumber)?.doubleValue ?? Double(v as? String ?? "") ?? d) }
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func clip(_ s: String, _ n: Int = 12000) -> String { s.count > n ? String(s.prefix(n)) + "\n…(cut)" : s }

    static func ensureAccessibility(_ done: ([String: Any]) -> Void) -> Bool {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(opts) { return true }
        done(["text": "error: Ivennbee needs Accessibility permission to click and type. Ask the user to allow Ivennbee in System Settings → Privacy & Security → Accessibility, then try again."])
        return false
    }

    static func shell(_ cmd: String, timeout: Double, done: @escaping (String, Int32) -> Void) {
        DispatchQueue.global().async {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", cmd]
            p.standardOutput = pipe; p.standardError = pipe
            do { try p.run() } catch { DispatchQueue.main.async { done("error: \(error.localizedDescription)", -1) }; return }
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit(); killer.cancel()
            let out = clip(String(data: data, encoding: .utf8) ?? "", 8000)
            DispatchQueue.main.async { done(out, p.terminationStatus) }
        }
    }

    static func osa(_ script: String, done: @escaping (String) -> Void) {
        DispatchQueue.global().async {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            p.standardOutput = pipe; p.standardError = pipe
            try? p.run(); p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async { done(clip(out.trimmingCharacters(in: .whitespacesAndNewlines))) }
        }
    }

    // MARK: web
    static func fetchText(_ u: URL, done: @escaping (String) -> Void) {
        var r = URLRequest(url: u, timeoutInterval: 20)
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, resp, err in
            var out: String
            if let err { out = "error: \(err.localizedDescription)" }
            else {
                let html = String(data: d ?? Data(), encoding: .utf8) ?? String(data: d ?? Data(), encoding: .isoLatin1) ?? ""
                out = "status \((resp as? HTTPURLResponse)?.statusCode ?? 0)\n" + clip(htmlToText(html))
            }
            DispatchQueue.main.async { done(out) }
        }.resume()
    }
    static func htmlToText(_ h: String) -> String {
        var s = h
        for pat in ["(?is)<script.*?</script>", "(?is)<style.*?</style>", "(?is)<noscript.*?</noscript>", "(?s)<!--.*?-->"] {
            s = s.replacingOccurrences(of: pat, with: " ", options: .regularExpression)
        }
        // keep link targets so the agent can follow them
        s = s.replacingOccurrences(of: "(?is)<a [^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>", with: "$2 [$1]", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<(br|/p|/div|/li|/h[1-6]|/tr)[^>]*>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (e, c) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] { s = s.replacingOccurrences(of: e, with: c) }
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: browser (Chrome first, then Safari)
    static func browserApp() -> String? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            if front == "com.google.Chrome" { return "Google Chrome" }
            if front == "com.apple.Safari" { return "Safari" }
        }
        if running.contains("com.google.Chrome") { return "Google Chrome" }
        if running.contains("com.apple.Safari") { return "Safari" }
        return nil
    }
    static func jsLiteral(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
    }
    static func browserJS(_ js: String, done: @escaping (String) -> Void) {
        guard let b = browserApp() else { return done("error: no Chrome or Safari window is open. Use open_url first.") }
        let lit = jsLiteral(js)
        let script = b == "Safari"
            ? "tell application \"Safari\" to do JavaScript \"\(lit)\" in current tab of front window"
            : "tell application \"Google Chrome\" to execute active tab of front window javascript \"\(lit)\""
        osa(script) { out in
            if out.contains("-1719") || out.contains("Invalid index") {
                done("error: \(b) has no open window. Use open_url first.")
            } else if out.contains("JavaScript") && (out.contains("turned off") || out.contains("not allowed") || out.contains("Allow JavaScript")) {
                done("error: \(b) blocks scripts from apps. Ask the user to turn on " +
                     (b == "Safari" ? "Safari → Settings → Advanced → Show features for web developers, then Develop → Allow JavaScript from Apple Events."
                                    : "Chrome → View → Developer → Allow JavaScript from Apple Events."))
            } else { done(out.isEmpty ? "ok (no result)" : out) }
        }
    }
    static func browserPage(done: @escaping (String) -> Void) {
        guard let b = browserApp() else { return done("error: no Chrome or Safari window is open.") }
        let info = b == "Safari"
            ? "tell application \"Safari\" to return (URL of current tab of front window) & linefeed & (name of current tab of front window)"
            : "tell application \"Google Chrome\" to return (URL of active tab of front window) & linefeed & (title of active tab of front window)"
        osa(info) { head in
            if head.contains("-1719") || head.contains("Invalid index") { return done("error: \(b) has no open window. Use open_url first.") }
            browserJS("(function(){var t=document.body?document.body.innerText:'';var l=[...document.querySelectorAll('a[href],button,input,textarea,select')].slice(0,120).map(function(e,i){var r=e.getBoundingClientRect();return (e.tagName.toLowerCase())+(e.type?'['+e.type+']':'')+' \"'+((e.innerText||e.value||e.placeholder||e.getAttribute('aria-label')||'').trim().slice(0,60))+'\"'+(e.href?' -> '+e.href:'')}).join('\\n');return t.slice(0,9000)+'\\n\\n--- links & controls ---\\n'+l})()") { body in
                done("browser: \(b)\n\(head)\n\n\(body)")
            }
        }
    }

    // MARK: screen
    static func screenshot(done: @escaping ([String: Any]) -> Void) {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            return done(["text": "error: Ivennbee needs Screen Recording permission to see the screen. Ask the user to allow Ivennbee in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen Ivennbee."])
        }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("ivb-look-\(UUID().uuidString).png")
        shell("/usr/sbin/screencapture -x -m -C -t png \(quote(f.path))", timeout: 15) { _, _ in
            defer { try? FileManager.default.removeItem(at: f) }
            guard let img = NSImage(contentsOf: f), let screen = NSScreen.main else { return done(["text": "error: screenshot failed"]) }
            let W: CGFloat = 1280
            let pts = screen.frame.size
            let H = (W * pts.height / pts.width).rounded()
            shotScale = pts.width / W
            let small = NSImage(size: NSSize(width: W, height: H))
            small.lockFocus(); img.draw(in: NSRect(x: 0, y: 0, width: W, height: H)); small.unlockFocus()
            guard let t = small.tiffRepresentation, let rep = NSBitmapImageRep(data: t),
                  let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return done(["text": "error: encode failed"]) }
            done(["text": "screenshot of the main display, \(Int(W))x\(Int(H)) pixels (top-left is 0,0). Use these pixel coordinates for click.",
                  "image": "data:image/jpeg;base64," + jpg.base64EncodedString()])
        }
    }

    // MARK: input events
    static func click(_ p: CGPoint, count: Int) {
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(80_000)
        for i in 1...count {
            for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                e?.post(tap: .cghidEventTap)
                usleep(30_000)
            }
        }
    }
    static func typeText(_ s: String) {
        let src = CGEventSource(stateID: .hidSystemState)
        for ch in s {
            let u = Array(String(ch).utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
                e?.post(tap: .cghidEventTap)
            }
            usleep(12_000)
        }
    }
    static let keyCodes: [String: Int] = [
        "return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete,
        "backspace": kVK_Delete, "escape": kVK_Escape, "esc": kVK_Escape, "up": kVK_UpArrow, "down": kVK_DownArrow,
        "left": kVK_LeftArrow, "right": kVK_RightArrow, "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G,
        "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N,
        "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U,
        "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5,
        "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
    ]
    /// "cmd+l", "return", "shift+tab", "cmd+shift+t"
    static func pressKey(_ combo: String) -> Bool {
        var flags: CGEventFlags = []
        var key = ""
        for part in combo.lowercased().split(separator: "+").map(String.init) {
            switch part {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: key = part
            }
        }
        guard let code = keyCodes[key] else { return false }
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            usleep(20_000)
        }
        return true
    }
}
