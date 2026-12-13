// Ivennbee: a personal always-on-top bee buddy for macOS.
// Click it to open a floating AI chat (OpenRouter / Groq free tiers).
// Drag to move. Right-click for menu (choose your photo, new chat, quit).
// Ctrl+Option+Space toggles the chat from anywhere.
import Cocoa
import WebKit
import Carbon
import ServiceManagement

let appName = "Ivennbee"

// MARK: - Bee sprite (original design)
let sprite: [String] = [
    "..O........O..",
    "...O......O...",
    "....OOOOOO....",
    "...OYYYYYYO...",
    "..OYYYYYYYYO..",
    "..OYEEYYEEYO..",
    "..OYEPYYEPYO..",
    "..OYCYYYYCYO..",
    "..OYYYOOYYYO..",
    "..OSSSSSSSSO..",
    "..OYYYYYYYYO..",
    "..OSSSSSSSSO..",
    "...OYYYYYYO...",
    "....OOOOOO....",
    ".......O......",
]
func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
            blue: CGFloat(v & 0xff) / 255, alpha: a)
}
let palette: [Character: NSColor] = [
    "O": hex(0x2b1d0e), "Y": hex(0xffc93c), "S": hex(0x3d2a14),
    "E": hex(0xffffff), "P": hex(0x2b1d0e), "C": hex(0xff8a8a),
]

func avatarURL() -> URL {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(appName, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("avatar.png")
}

func isCutout(_ img: NSImage) -> Bool {
    guard let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t), r.hasAlpha else { return false }
    let w = r.pixelsWide - 1, h = r.pixelsHigh - 1
    let pts = [(0, 0), (w, 0), (0, h / 3), (w, h / 3)]
    return pts.allSatisfy { (r.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 1) < 0.1 }
}
let figureSize = NSSize(width: 190, height: 184)
let beeSize = NSSize(width: 120, height: 112)

// MARK: - API key in the macOS Keychain
enum KeyStore {
    static func q(_ p: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "ivennbee.\(p)", kSecAttrAccount as String: "api-key"]
    }
    static func get(_ p: String = "openrouter") -> String {
        var query = q(p); query[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
    static func set(_ k: String, _ p: String = "openrouter") {
        SecItemDelete(q(p) as CFDictionary)
        guard !k.isEmpty else { return }
        var add = q(p); add[kSecValueData as String] = Data(k.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
    // one-time move of a key saved by the old chat page
    static func migrate() {
        guard let s = UserDefaults.standard.string(forKey: "litechat") else { return }
        if get().isEmpty, let d = s.data(using: .utf8),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let keys = j["keys"] as? [String: String], let k = keys["openrouter"], !k.isEmpty { set(k) }
        UserDefaults.standard.removeObject(forKey: "litechat")
    }
}

let providers: [(id: String, title: String, keyHint: String, keyURL: String)] = [
    ("openrouter", "Muse Ember (OpenRouter)", "sk-or-…", "openrouter.ai/keys"),
    ("gemini", "Gemini Flash (Google)", "AIza…", "aistudio.google.com/apikey"),
]
var currentProvider: String {
    get { UserDefaults.standard.string(forKey: "provider") ?? "openrouter" }
    set { UserDefaults.standard.set(newValue, forKey: "provider") }
}
func providerTitle(_ id: String) -> String { providers.first { $0.id == id }?.title ?? id }

// MARK: - Buddy view
final class BuddyView: NSView {
    var frameNo = 0
    var thinking = false
    var photo: NSImage?
    var figure = false
    var useLayers = false            // live app: photo moves as a GPU layer, no per-frame redraw
    let imgView = NSImageView()
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    // Place the photo in its own layer-backed image view (live app only).
    func configureFigure() {
        if useLayers, figure, let img = photo {
            let H = bounds.height - 22
            let W = H * img.size.width / img.size.height
            imgView.image = img
            imgView.imageScaling = .scaleProportionallyUpOrDown
            imgView.wantsLayer = true
            imgView.frame = NSRect(x: (bounds.width - W) / 2, y: bounds.height - 12 - H, width: W, height: H)
            if imgView.superview == nil { addSubview(imgView) }
        } else {
            imgView.removeFromSuperview()
        }
        needsDisplay = true
    }

    // Called each tick. Returns true if the view itself needs a redraw.
    func tickFigure() -> Bool {
        guard useLayers, figure, let layer = imgView.layer else { return true }
        if !layer.affineTransform().isIdentity { layer.setAffineTransform(.identity) }
        return thinking   // photo mascot stays still; only the typing bubble animates
    }
    private var lastMouse = NSPoint.zero, dragged = false
    var onClick: (() -> Void)?
    var onMoved: (() -> Void)?
    var menuProvider: (() -> NSMenu)?
    override var isFlipped: Bool { true }

    var bobY: CGFloat { // smooth-ish bob, faster when thinking
        let period = thinking ? 4.0 : 10.0
        return CGFloat((3 + 3 * sin(Double(frameNo) / period * 2 * .pi)).rounded())
    }
    var wingsUp: Bool { frameNo % 2 == 0 }
    var blinking: Bool { frameNo % 40 == 0 || frameNo % 40 == 1 }

    func drawWings(cx: CGFloat, top: CGFloat, span: CGFloat, k: CGFloat = 1) {
        let h: CGFloat = (wingsUp ? 26 : 14) * k
        let y = top + (wingsUp ? 0 : 8 * k)
        hex(0xd6f0ff, 0.85).setFill()
        hex(0x2b1d0e).setStroke()
        for dir in [-1.0, 1.0] as [CGFloat] {
            let x = dir < 0 ? cx - span - 22 * k : cx + span - 6 * k
            let p = NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 28 * k, height: h))
            p.fill(); p.lineWidth = 2; p.stroke()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let cx = bounds.midX
        let oy = bobY
        if let img = photo, figure {
            if useLayers { drawFigureExtras(cx: cx) } else { drawFigure(img, cx: cx) }
            return
        }
        // shadow
        NSColor(white: 0, alpha: 0.18).setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - 26, y: bounds.height - 10, width: 52, height: 6)).fill()

        if let img = photo {
            let d: CGFloat = 66
            let r = NSRect(x: cx - d / 2, y: oy + 18, width: d, height: d)
            drawWings(cx: cx, top: oy + 16, span: d / 2 - 4)
            // antennae
            hex(0x2b1d0e).setStroke(); hex(0x2b1d0e).setFill()
            for dir in [-1.0, 1.0] as [CGFloat] {
                let a = NSBezierPath()
                a.move(to: NSPoint(x: cx + dir * 12, y: oy + 22))
                a.curve(to: NSPoint(x: cx + dir * 20, y: oy + 4),
                        controlPoint1: NSPoint(x: cx + dir * 12, y: oy + 12),
                        controlPoint2: NSPoint(x: cx + dir * 18, y: oy + 8))
                a.lineWidth = 2.5; a.stroke()
                NSBezierPath(ovalIn: NSRect(x: cx + dir * 20 - 4, y: oy + 1, width: 8, height: 8)).fill()
            }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: r).addClip()
            // aspect-fill
            let s = max(d / img.size.width, d / img.size.height)
            let w = img.size.width * s, h = img.size.height * s
            img.draw(in: NSRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            let ring = NSBezierPath(ovalIn: r.insetBy(dx: 1.5, dy: 1.5))
            ring.lineWidth = 4; hex(0xffc93c).setStroke(); ring.stroke()
            // stinger
            hex(0x2b1d0e).setFill()
            let st = NSBezierPath()
            st.move(to: NSPoint(x: cx - 5, y: r.maxY - 1)); st.line(to: NSPoint(x: cx + 5, y: r.maxY - 1))
            st.line(to: NSPoint(x: cx, y: r.maxY + 8)); st.close(); st.fill()
            return
        }

        let s: CGFloat = 5
        let ox = cx - 7 * s
        drawWings(cx: cx, top: oy + 3 * s, span: 5 * s)
        for (y, row) in sprite.enumerated() {
            for (x, ch) in row.enumerated() {
                var c = ch
                if blinking && (y == 5 || y == 6) && (c == "E" || c == "P") { c = (y == 6) ? "O" : "Y" }
                guard let col = palette[c] else { continue }
                col.setFill()
                NSRect(x: ox + CGFloat(x) * s, y: oy + 6 + CGFloat(y) * s, width: s, height: s).fill()
            }
        }
    }
    // Tiny version of the pixel bee, centred on p.
    func drawMiniBee(at p: NSPoint, facingRight: Bool, scale s: CGFloat) {
        let w = 14 * s, h = CGFloat(sprite.count) * s
        let ox = p.x - w / 2, oy = p.y - h / 2
        drawWings(cx: p.x, top: oy + 2 * s, span: 4 * s, k: s / 4)
        for (y, row) in sprite.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let col = palette[ch] else { continue }
                col.setFill()
                let xx = facingRight ? x : 13 - x
                NSRect(x: (ox + CGFloat(xx) * s).rounded(), y: (oy + CGFloat(y) * s).rounded(),
                       width: ceil(s), height: ceil(s)).fill()
            }
        }
    }

    // Two-lobed bee wings pivoting at the shoulders, flapping between two angles.
    func drawFigureWings(W: CGFloat, H: CGFloat) {
        let flap: CGFloat = wingsUp ? 50 : 20
        for dir in [-1.0, 1.0] as [CGFloat] {
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by: dir * W * 0.2, yBy: -H * 0.68)
            t.scaleX(by: dir, yBy: 1)
            t.rotate(byDegrees: -flap)
            t.concat()
            for (len, th, off) in [(50.0, 24.0, -2.0), (34.0, 16.0, 13.0)] as [(CGFloat, CGFloat, CGFloat)] {
                let wing = NSBezierPath(ovalIn: NSRect(x: 0, y: off - th / 2, width: len, height: th))
                hex(0xd6f0ff, 0.78).setFill(); wing.fill()
                hex(0x2b1d0e, 0.85).setStroke(); wing.lineWidth = 1.8; wing.stroke()
                let vein = NSBezierPath()
                vein.move(to: NSPoint(x: 4, y: off)); vein.line(to: NSPoint(x: len * 0.8, y: off))
                hex(0x9cc9e6).setStroke(); vein.lineWidth = 1; vein.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    // Full-body cutout photo: bob, sway, breathe, flapping bee wings behind the shoulders.
    func drawFigure(_ img: NSImage, cx: CGFloat) {
        let t = Double(frameNo)
        let speed = thinking ? 0.45 : 1.0
        let H = bounds.height - 22
        let W = H * img.size.width / img.size.height
        let lift = CGFloat((4 + 4 * sin(t * speed / 12 * 2 * .pi)).rounded())
        let ang = CGFloat(3 * sin(t * speed / 20 * 2 * .pi))
        let breathe = CGFloat(0.018 * sin(t / 9 * 2 * .pi))
        let sw = 86 - lift * 2.5
        NSColor(white: 0, alpha: 0.2).setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - sw / 2, y: bounds.height - 10, width: sw, height: 7)).fill()


        NSGraphicsContext.saveGraphicsState()
        let tr = NSAffineTransform()
        tr.translateX(by: cx, yBy: bounds.height - 8 - lift)
        tr.rotate(byDegrees: ang)
        tr.scaleX(by: 1 - breathe / 2, yBy: 1 + breathe)
        tr.concat()
        img.draw(in: NSRect(x: -W / 2, y: -H, width: W, height: H), from: .zero, operation: .sourceOver,
                 fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()

        drawBubble()
    }

    func drawFigureExtras(cx: CGFloat) {
        NSColor(white: 0, alpha: 0.2).setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - 40, y: bounds.height - 10, width: 80, height: 7)).fill()
        drawBubble()
    }

    func drawBubble() {
        if thinking { // little "typing" bubble
            let r = NSRect(x: bounds.maxX - 46, y: 4, width: 40, height: 22)
            NSColor.white.setFill(); hex(0x2b1d0e).setStroke()
            let b = NSBezierPath(roundedRect: r, xRadius: 11, yRadius: 11); b.lineWidth = 1.5; b.fill(); b.stroke()
            for i in 0..<3 {
                let on = (frameNo / 3) % 3 == i
                hex(0x2b1d0e, on ? 1 : 0.35).setFill()
                NSBezierPath(ovalIn: NSRect(x: r.minX + 9 + CGFloat(i) * 9, y: r.midY - 2.5, width: 5, height: 5)).fill()
            }
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { lastMouse = NSEvent.mouseLocation; dragged = false }
    override func mouseDragged(with e: NSEvent) {
        guard let w = window else { return }
        let p = NSEvent.mouseLocation
        let dx = p.x - lastMouse.x, dy = p.y - lastMouse.y
        if abs(dx) + abs(dy) > 1 { dragged = true }
        w.setFrameOrigin(NSPoint(x: w.frame.origin.x + dx, y: w.frame.origin.y + dy))
        lastMouse = p
    }
    override func mouseUp(with e: NSEvent) { if dragged { onMoved?() } else { onClick?() } }
    override func rightMouseDown(with e: NSEvent) {
        if let m = menuProvider?() { NSMenu.popUpContextMenu(m, with: e, for: self) }
    }
}

// MARK: - App
final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, NSWindowDelegate, WKUIDelegate {
    static var shared: AppDelegate?
    var buddyWin: NSPanel!
    var buddy: BuddyView!
    var chat: NSPanel?
    var web: WKWebView?
    var hotKey: EventHotKeyRef?
    var lastThinking = false

    func applicationDidFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        KeyStore.migrate()
        // start at login: on by default the first time the app runs from Applications
        if !UserDefaults.standard.bool(forKey: "loginSetupDone"), Bundle.main.bundlePath.hasPrefix("/Applications/") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "loginSetupDone")
        }
        if CommandLine.arguments.contains("--loginstatus") {
            print("login item status:", SMAppService.mainApp.status.rawValue, "(1 = enabled)"); exit(0)
        }
        setupMenu()

        let startPhoto = NSImage(contentsOf: avatarURL())
        let startFigure = startPhoto.map(isCutout) ?? false
        let size = startFigure ? figureSize : beeSize
        let vf = NSScreen.main!.visibleFrame
        var origin = NSPoint(x: vf.maxX - size.width - 20, y: vf.minY + 20)
        if let s = UserDefaults.standard.string(forKey: "buddyOrigin") {
            let p = NSPointFromString(s)
            if NSScreen.screens.contains(where: { $0.frame.contains(p) }) { origin = p }
        }
        buddyWin = NSPanel(contentRect: NSRect(origin: origin, size: size),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        buddyWin.isOpaque = false
        buddyWin.backgroundColor = .clear
        buddyWin.hasShadow = false
        buddyWin.level = .floating
        buddyWin.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        buddy = BuddyView(frame: NSRect(origin: .zero, size: size))
        buddy.toolTip = "\(appName) — click to chat, right-click for options"
        buddy.photo = startPhoto
        buddy.figure = startFigure
        buddy.useLayers = true
        buddy.wantsLayer = true
        buddy.onClick = { [weak self] in self?.toggleChat() }
        buddy.onMoved = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(NSStringFromPoint(self.buddyWin.frame.origin), forKey: "buddyOrigin")
            if self.chat?.isVisible == true { self.placeChat() }
        }
        buddy.menuProvider = { [weak self] in self?.contextMenu() ?? NSMenu() }
        buddyWin.contentView = buddy
        buddy.configureFigure()
        buddyWin.orderFrontRegardless()

        // animation: wing flap every tick (~8 fps keeps CPU near zero)
        Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.buddy.frameNo += 1
            if self.buddy.tickFigure() || self.lastThinking != self.buddy.thinking { self.buddy.needsDisplay = true }
            self.lastThinking = self.buddy.thinking
        }
        registerHotKey()

        // Test hook: `--livesnap out.png` renders the live layer tree at a few moments, then quits.
        if let i = CommandLine.arguments.firstIndex(of: "--livesnap"), i + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[i + 1]
            var shots: [CGImage] = []
            for (n, delay) in [0.6, 1.3, 2.0].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    let sz = self.buddy.bounds.size
                    let cs = CGColorSpaceCreateDeviceRGB()
                    let ctx = CGContext(data: nil, width: Int(sz.width * 2), height: Int(sz.height * 2), bitsPerComponent: 8,
                                        bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    ctx.setFillColor(CGColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: sz.width * 2, height: sz.height * 2))
                    ctx.scaleBy(x: 2, y: 2)
                    if self.buddy.layer?.isGeometryFlipped == true || self.buddy.isFlipped { ctx.translateBy(x: 0, y: sz.height); ctx.scaleBy(x: 1, y: -1) }
                    self.buddy.layer?.render(in: ctx)
                    shots.append(ctx.makeImage()!)
                    if n == 2 {
                        let W = shots[0].width, H = shots[0].height
                        let all = CGContext(data: nil, width: W * 3, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        for (k, im) in shots.enumerated() { all.draw(im, in: CGRect(x: k * W, y: 0, width: W, height: H)) }
                        let rep = NSBitmapImageRep(cgImage: all.makeImage()!)
                        try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
                        exit(0)
                    }
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        buddyWin.orderFrontRegardless(); showChat(); return false
    }

    func setupMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        NSApp.mainMenu = main
    }

    func contextMenu() -> NSMenu {
        let m = NSMenu()
        func item(_ t: String, _ a: Selector) { let i = m.addItem(withTitle: t, action: a, keyEquivalent: ""); i.target = self }
        item((chat?.isVisible == true) ? "Hide chat" : "Open chat", #selector(toggleChatAction))
        item("New chat", #selector(newChat))
        let modelItem = m.addItem(withTitle: "Model", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for pr in providers {
            let i = sub.addItem(withTitle: pr.title, action: #selector(pickProvider(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = pr.id
            i.state = pr.id == currentProvider ? .on : .off
        }
        modelItem.submenu = sub
        for pr in providers {
            let i = m.addItem(withTitle: "Set \(pr.id == "gemini" ? "Gemini" : "OpenRouter") key…", action: #selector(askKeyFor(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = pr.id
        }
        m.addItem(.separator())
        let aa = m.addItem(withTitle: "Let agent act without asking", action: #selector(toggleAutoApprove), keyEquivalent: "")
        aa.target = self; aa.state = UserDefaults.standard.bool(forKey: "autoApprove") ? .on : .off
        let li = m.addItem(withTitle: "Start at login", action: #selector(toggleLogin), keyEquivalent: "")
        li.target = self; li.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(.separator())
        item("Choose my photo…", #selector(choosePhoto))
        if buddy.photo != nil { item("Use bee mascot", #selector(clearPhoto)) }
        m.addItem(.separator())
        m.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return m
    }
    @objc func toggleChatAction() { toggleChat() }
    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        do { if svc.status == .enabled { try svc.unregister() } else { try svc.register() } }
        catch {
            let a = NSAlert(); a.messageText = "Couldn't change the login setting"
            a.informativeText = "Add Ivennbee in System Settings → General → Login Items instead.\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true); a.runModal()
        }
    }
    @objc func pickProvider(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        currentProvider = id
        web?.evaluateJavaScript("setProvider(\(jsString(id)))")
        if KeyStore.get(id).isEmpty { askKey(id, sendAfter: false) }
    }
    // MARK: agent tools (JS awaits the reply)
    func userContentController(_ uc: WKUserContentController, didReceive msg: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        if msg.name == "voice" { Voice.handle((msg.body as? String) ?? "cancel") { replyHandler($0, nil) }; return }
        guard msg.name == "tool", let b = msg.body as? [String: Any], let name = b["name"] as? String else {
            replyHandler(["text": "error: bad tool call"], nil); return
        }
        let args = b["args"] as? [String: Any] ?? [:]
        // screen tools: step out of the way so the screenshot/click hits the real app, not our windows
        let aside: Set<String> = ["look_at_screen", "click", "type_text", "press_key", "scroll"]
        if aside.contains(name) {
            chat?.orderOut(nil); buddyWin.orderOut(nil); NSApp.deactivate()
        }
        AgentTools.after(aside.contains(name) ? 0.35 : 0) {
            AgentTools.run(name, args) { res in
                if aside.contains(name) { self.chat?.orderFrontRegardless(); self.buddyWin.orderFrontRegardless() }
                replyHandler(res, nil)
            }
        }
    }
    @objc func toggleAutoApprove() {
        let v = !UserDefaults.standard.bool(forKey: "autoApprove")
        UserDefaults.standard.set(v, forKey: "autoApprove")
        web?.evaluateJavaScript("window.__IB.autoApprove = \(v)")
    }

    @objc func askKeyFor(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { askKey(id, sendAfter: false) }
    }
    @objc func newChat() { showChat(); web?.evaluateJavaScript("newChat()") }
    @objc func choosePhoto() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.message = "Pick a photo for \(appName)"
        guard p.runModal() == .OK, let url = p.url, let img = NSImage(contentsOf: url) else { return }
        // store a small square-ish copy so the app stays light
        let target: CGFloat = 360
        let s = target / max(img.size.width, img.size.height)
        let small = NSImage(size: NSSize(width: img.size.width * s, height: img.size.height * s))
        small.lockFocus()
        img.draw(in: NSRect(origin: .zero, size: small.size))
        small.unlockFocus()
        if let tiff = small.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: avatarURL())
        }
        applyPhoto(NSImage(contentsOf: avatarURL()) ?? small)
    }
    @objc func clearPhoto() { try? FileManager.default.removeItem(at: avatarURL()); applyPhoto(nil) }
    func applyPhoto(_ img: NSImage?) {
        buddy.photo = img
        buddy.figure = img.map(isCutout) ?? false
        let sz = buddy.figure ? figureSize : beeSize
        let f = buddyWin.frame
        buddyWin.setFrame(NSRect(x: f.maxX - sz.width, y: f.minY, width: sz.width, height: sz.height), display: true)
        buddy.frame = NSRect(origin: .zero, size: sz)
        buddy.configureFigure()
        UserDefaults.standard.set(NSStringFromPoint(buddyWin.frame.origin), forKey: "buddyOrigin")
        buddy.needsDisplay = true
        if chat?.isVisible == true { placeChat() }
    }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { AppDelegate.shared?.toggleChat() }
            return noErr
        }, 1, &spec, nil, nil)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey),
                            EventHotKeyID(signature: 0x4956_4E42, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    }

    // MARK: chat panel
    func makeChat() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 500),
                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.title = appName
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.isOpaque = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = false
        p.minSize = NSSize(width: 300, height: 320)
        p.backgroundColor = .clear
        let host: NSView
        if #available(macOS 26.0, *) {            // Liquid Glass: clear, no tint
            let g = NSGlassEffectView(frame: p.contentView!.bounds)
            g.style = .clear
            g.cornerRadius = 18
            let inner = NSView(frame: g.bounds)
            g.contentView = inner
            p.contentView = g
            host = inner
        } else {                                   // older macOS: neutral frosted blur
            let blur = NSVisualEffectView(frame: p.contentView!.bounds)
            blur.material = .underWindowBackground
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 18
            blur.layer?.masksToBounds = true
            p.contentView = blur
            host = blur
        }
        p.delegate = self

        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "needKey")
        cfg.userContentController.add(self, name: "busy")
        cfg.userContentController.add(self, name: "screenshot")
        cfg.userContentController.add(self, name: "copy")
        cfg.userContentController.add(self, name: "agentDone")
        cfg.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "tool")
        cfg.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "voice")
        cfg.userContentController.addUserScript(WKUserScript(
            source: "window.__IB = {provider: \(jsString(currentProvider)), keys: {openrouter: \(jsString(KeyStore.get("openrouter"))), gemini: \(jsString(KeyStore.get("gemini")))}, autoApprove: \(UserDefaults.standard.bool(forKey: "autoApprove"))};",
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let w = WKWebView(frame: host.bounds, configuration: cfg)
        w.autoresizingMask = [.width, .height]
        w.setValue(false, forKey: "drawsBackground")
        w.uiDelegate = self
        host.autoresizesSubviews = true
        host.addSubview(w)
        if let url = Bundle.main.url(forResource: "chat", withExtension: "html"),
           let html = try? String(contentsOf: url, encoding: .utf8) {
            w.loadHTMLString(html, baseURL: URL(string: "https://ivennbee.local/"))
        }
        chat = p; web = w
    }

    func placeChat() {
        guard let p = chat else { return }
        let b = buddyWin.frame
        let vf = (buddyWin.screen ?? NSScreen.main!).visibleFrame
        var x = b.midX - p.frame.width + 30
        var y = b.maxY + 4
        if y + p.frame.height > vf.maxY { y = b.minY - p.frame.height - 4 }
        if y < vf.minY { y = vf.minY; x = b.minX - p.frame.width - 8 }
        if x < vf.minX { x = b.maxX + 8 }
        x = min(max(x, vf.minX), vf.maxX - p.frame.width)
        y = min(max(y, vf.minY), vf.maxY - p.frame.height)
        p.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func showChat() {
        if chat == nil { makeChat() }
        placeChat()
        NSApp.activate(ignoringOtherApps: true)
        chat!.makeKeyAndOrderFront(nil)
        web?.evaluateJavaScript("document.getElementById('q').focus()")
    }
    func toggleChat() {
        if chat?.isVisible == true { chat!.orderOut(nil) } else { showChat() }
    }

    func jsString(_ s: String) -> String {
        (try? String(data: JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }
    // <input type=file> needs a native open panel in WKWebView
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let op = NSOpenPanel()
        op.allowsMultipleSelection = parameters.allowsMultipleSelection
        op.canChooseDirectories = false
        op.beginSheetModal(for: chat!) { r in completionHandler(r == .OK ? op.urls : nil) }
    }

    // Hide the chat, let the user drag-select an area (Space = pick a window, Esc = cancel), then attach it.
    func takeScreenshot() {
        guard let p = chat else { return }
        let wasBuddy = buddyWin.isVisible
        p.orderOut(nil); buddyWin.orderOut(nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ivennbee-shot-\(Int(Date().timeIntervalSince1970)).png")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) {
            let t = Process()
            t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            t.arguments = ["-i", "-x", file.path]
            try? t.run(); t.waitUntilExit()
            let data = try? Data(contentsOf: file)
            try? FileManager.default.removeItem(at: file)
            DispatchQueue.main.async {
                if wasBuddy { self.buddyWin.orderFrontRegardless() }
                self.showChat()
                guard let d = data, !d.isEmpty else { return }
                let url = "data:image/png;base64," + d.base64EncodedString()
                self.web?.evaluateJavaScript("addFile(\(self.jsString(url)), 'screenshot.png')")
            }
        }
    }

    func askKey(_ id: String, sendAfter: Bool) {
        let pr = providers.first { $0.id == id } ?? providers[0]
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "\(pr.id == "gemini" ? "Gemini" : "OpenRouter") API key"
        a.informativeText = "Get a free key at \(pr.keyURL). Paste it once: it is saved in your Mac's Keychain and never shown."
        let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        f.placeholderString = KeyStore.get(id).isEmpty ? pr.keyHint : "•••••••• (saved, paste to replace)"
        a.accessoryView = f
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let k = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        KeyStore.set(k, id)
        web?.evaluateJavaScript("setKey(\(jsString(id)), \(jsString(k)))" + (sendAfter ? "; document.getElementById('f').requestSubmit()" : ""))
    }

    func userContentController(_ uc: WKUserContentController, didReceive msg: WKScriptMessage) {
        if msg.name == "needKey" { askKey((msg.body as? String) ?? currentProvider, sendAfter: true) }
        if msg.name == "screenshot" { takeScreenshot() }
        if msg.name == "agentDone" { showChat() }
        if msg.name == "copy", let t = msg.body as? String {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
        }
        if msg.name == "busy", let b = msg.body as? Bool { buddy.thinking = b }
    }
}

// Test hook: `Ivennbee --tool <name> '<json args>'` runs one agent tool and prints the result.
if let i = CommandLine.arguments.firstIndex(of: "--tool"), i + 1 < CommandLine.arguments.count {
    let name = CommandLine.arguments[i + 1]
    let raw = i + 2 < CommandLine.arguments.count ? CommandLine.arguments[i + 2] : "{}"
    let args = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
    AgentTools.run(name, args) { res in
        print((res["text"] as? String) ?? "")
        if let img = res["image"] as? String { print("[image data: \(img.count) chars]") }
        exit(0)
    }
    RunLoop.main.run()
}

// Build hook: `Ivennbee --icon out.png photo.png` renders a 1024px app icon (photo on a blue rounded square).
if let i = CommandLine.arguments.firstIndex(of: "--icon"), i + 2 < CommandLine.arguments.count,
   let img = NSImage(contentsOfFile: CommandLine.arguments[i + 2]) {
    let N = 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: N, pixelsHigh: N, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // macOS icon grid: 824px rounded square centred in 1024
    let box = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: box, xRadius: 185, yRadius: 185)
    let sh = NSShadow(); sh.shadowColor = NSColor(white: 0, alpha: 0.3); sh.shadowBlurRadius = 24; sh.shadowOffset = NSSize(width: 0, height: -10)
    NSGraphicsContext.saveGraphicsState(); sh.set(); hex(0x0a84ff).setFill(); shape.fill(); NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [hex(0x5ac8fa), hex(0x0a84ff), hex(0x0040dd)])!.draw(in: shape, angle: -70)
    // soft glass highlight
    NSGraphicsContext.saveGraphicsState(); shape.addClip()
    NSColor(white: 1, alpha: 0.14).setFill()
    NSBezierPath(ovalIn: NSRect(x: 40, y: 560, width: 944, height: 520)).fill()
    // photo: upper body, bottom-aligned, slightly larger than the box so it reads well when small
    let crop = NSRect(x: 0, y: img.size.height * 0.38, width: img.size.width, height: img.size.height * 0.62)
    let h: CGFloat = 760, w = h * crop.width / crop.height
    img.draw(in: NSRect(x: 512 - w / 2, y: 100, width: w, height: h), from: crop, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.35).setStroke(); shape.lineWidth = 4; shape.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

// Test hook: `Ivennbee --snapshot out.png [photo.png]` renders 3 animation frames side by side and exits.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    let frames = [0, 7, 13, 20]
    let snapPhoto = i + 2 < CommandLine.arguments.count ? NSImage(contentsOfFile: CommandLine.arguments[i + 2]) : nil
    let snapFigure = snapPhoto.map(isCutout) ?? false
    let size = snapFigure ? figureSize : beeSize
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * frames.count * 2,
                               pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size.width * CGFloat(frames.count), height: size.height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    hex(0xeef1f5).setFill(); NSRect(origin: .zero, size: rep.size).fill()
    for (k, f) in frames.enumerated() {
        let v = BuddyView(frame: NSRect(origin: .zero, size: size))
        v.frameNo = f
        v.photo = snapPhoto; v.figure = snapFigure; v.thinking = (k == 3)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(k) * size.width, y: size.height); ctx.scaleBy(x: 1, y: -1)
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        v.draw(v.bounds)
        NSGraphicsContext.current = prev
        ctx.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
