// 潇潇乐 · Mac 控制台（原生 AppKit，风格对齐 Windows/iOS 深色界面）
// GitHub 登录区已做完整：未登录 / 等待授权（验证码+已复制+取消） / 已登录（账号 + 设备列表 + 自定义设备名 + 退出）
import Cocoa

let BG = NSColor(calibratedRed: 0.082, green: 0.063, blue: 0.129, alpha: 1)
let CARD = NSColor(calibratedRed: 0.114, green: 0.090, blue: 0.169, alpha: 1)
let CARD_SOFT = NSColor(calibratedRed: 0.145, green: 0.114, blue: 0.212, alpha: 1)
let BORDER = NSColor(calibratedRed: 0.290, green: 0.220, blue: 0.369, alpha: 1)
let TEXT = NSColor(calibratedRed: 0.957, green: 0.945, blue: 0.980, alpha: 1)
let MUTED = NSColor(calibratedRed: 0.714, green: 0.663, blue: 0.788, alpha: 1)
let MUTED2 = NSColor(calibratedRed: 0.553, green: 0.498, blue: 0.639, alpha: 1)
let ACCENT = NSColor(calibratedRed: 0.659, green: 0.420, blue: 1.000, alpha: 1)
let GREEN = NSColor(calibratedRed: 0.290, green: 0.871, blue: 0.502, alpha: 1)
let AMBER = NSColor(calibratedRed: 0.984, green: 0.749, blue: 0.141, alpha: 1)
let RED = NSColor(calibratedRed: 0.984, green: 0.443, blue: 0.522, alpha: 1)
let BLUE = NSColor(calibratedRed: 0.380, green: 0.647, blue: 1.000, alpha: 1)

let NETEASE_APP = "/Applications/NeteaseMusic.app"
let GLFRIEND_APP = "/Applications/GLFriend.app"
let DEFAULT_CENTER = "https://xiaolongmusic.xlcreation.cn"
// GLFriend v1.02 的做法：强制 OpenGL/ANGLE，绕开 AMD 核显崩溃
let GLFRIEND_ARGS = ["--enable-angle-features=disableBlendFuncExtended", "--use-angle=global"]

func fmt(_ seconds: Double) -> String {
    let s = max(0, Int(seconds))
    return String(format: "%d:%02d", s / 60, s % 60)
}

func clipText(_ text: String, _ limit: Int) -> String {
    if text.count <= limit { return text }
    return String(text.prefix(limit - 1)) + "…"
}

struct AppState {
    var song = ""
    var artist = ""
    var current = 0.0
    var total = 0.0
    var playing = false
    var connected = false
    var publicURL = ""
    var version = ""
    var error = ""
}

struct DeviceItem {
    var name: String
    var address: String
    var kind: String
    var id: Int = 0
}

final class ConsoleView: NSView {
    var state = AppState()
    var toast = ""
    var toastUntil = Date.distantPast
    var hits: [(NSRect, String)] = []
    var config: [String: Any] = [:]
    var token = ""              // 本机服务口令
    var session = ""            // GitHub 账号 token
    var loginName = ""
    var devices: [DeviceItem] = []
    var loggingIn = false
    var userCode = ""
    var loginCancelled = false
    var glfriendOn = false
    var uploadIPOn = true
    var port = 8000
    var lastHeight: CGFloat = 0
    let demoMode = ProcessInfo.processInfo.environment["XLGUI_DEMO"] ?? ""
    var base: String { return "http://127.0.0.1:\(port)" }
    var serverDir: String = ""
    var sessionPath: String { return serverDir + "/console_session.txt" }
    var center: String {
        let raw = (config["account_base"] as? String) ?? DEFAULT_CENTER
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    override var isFlipped: Bool { return true }
    override var acceptsFirstResponder: Bool { return true }

    // ---------- 配置 ----------
    func loadConfig() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [serverDir, home + "/Library/Application Support/XiaoLongMusic/server"]
        for dir in candidates where !dir.isEmpty {
            let cfgPath = dir + "/config.json"
            if let data = FileManager.default.contents(atPath: cfgPath),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                config = obj
                serverDir = dir
                break
            }
        }
        if let p = config["port"] as? Int { port = p }
        else if let p = config["port"] as? NSNumber { port = p.intValue }
        if let t = try? String(contentsOfFile: serverDir + "/access_token.txt", encoding: .utf8) {
            token = t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let s = try? String(contentsOfFile: sessionPath, encoding: .utf8) {
            session = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let g = config["netease_glfriend"] as? Bool { glfriendOn = g }
        else if let g = config["netease_glfriend"] as? NSNumber { glfriendOn = g.boolValue }
        if let u = config["upload_public_ip"] as? Bool { uploadIPOn = u }
        else if let u = config["upload_public_ip"] as? NSNumber { uploadIPOn = u.boolValue }
    }

    func startPolling() {
        loadConfig()
        if demoMode == "login" {
            loggingIn = true
            userCode = "E0C0-C4D4"
            needsDisplay = true
        }
        if demoMode == "in" {
            session = "demo"
            loginName = "wmm2233"
            devices = [
                DeviceItem(name: "潇龙的MacBook Pro", address: "https://xiaolongmusic.xlcreation.cn", kind: "mac"),
                DeviceItem(name: "潇龙的workstation", address: "http://192.168.1.51:8000", kind: "windows"),
                DeviceItem(name: "潇龙的 iPhone", address: "https://xiaolongmusic.xlcreation.cn", kind: "ios"),
                DeviceItem(name: "潇龙的 Watch", address: "跟随 iPhone", kind: "watch"),
            ]
            needsDisplay = true
        }
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in self.refresh() }
        Timer.scheduledTimer(withTimeInterval: 45, repeats: true) { _ in self.refreshAccount() }
        refresh()
        refreshAccount()
    }

    // ---------- 状态 ----------
    func refresh() {
        DispatchQueue.global().async {
            var st = AppState()
            if let data = self.get("/api/state", timeout: 6),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                st.song = obj["song"] as? String ?? ""
                st.artist = obj["artist"] as? String ?? ""
                st.current = (obj["current"] as? NSNumber)?.doubleValue ?? 0
                st.total = (obj["total"] as? NSNumber)?.doubleValue ?? 0
                st.playing = obj["playing"] as? Bool ?? false
                st.connected = obj["connected"] as? Bool ?? false
                st.publicURL = obj["public_url"] as? String ?? ""
                st.version = obj["version"] as? String ?? ""
            } else {
                st.error = "服务未连通"
            }
            DispatchQueue.main.async {
                self.state = st
                self.needsDisplay = true
            }
        }
    }

    func kindRank(_ kind: String) -> Int {
        switch kind.lowercased() {
        case "mac", "macos": return 0
        case "windows", "win": return 1
        case "ios", "iphone": return 2
        case "watch", "watchos": return 3
        case "android": return 4
        default: return 5
        }
    }

    func refreshAccount() {
        if demoMode == "in" { return }
        guard !session.isEmpty else {
            DispatchQueue.main.async {
                self.loginName = ""
                self.devices = []
                self.needsDisplay = true
            }
            return
        }
        DispatchQueue.global().async {
            var login = ""
            if let d = self.centerRequest("/auth/me", tok: self.session),
               let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let user = obj["user"] as? [String: Any] {
                login = (user["github_login"] as? String) ?? (user["login"] as? String) ?? ""
            }
            var items: [DeviceItem] = []
            if !login.isEmpty, let d = self.centerRequest("/api/devices", tok: self.session),
               let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let list = obj["devices"] as? [[String: Any]] {
                for item in list {
                    let name = (item["name"] as? String) ?? ""
                    if name.isEmpty { continue }
                    let addr = (item["base_url"] as? String) ?? (item["ip"] as? String) ?? ""
                    let kind = (item["device_type"] as? String) ?? ""
                    let did = (item["id"] as? NSNumber)?.intValue ?? 0
                    items.append(DeviceItem(name: name, address: addr, kind: kind, id: did))
                }
                items.sort { a, b in
                    let ra = self.kindRank(a.kind), rb = self.kindRank(b.kind)
                    if ra != rb { return ra < rb }
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
            }
            DispatchQueue.main.async {
                if !login.isEmpty {
                    self.loginName = login
                } else if self.loginName.isEmpty {
                    self.loginName = "GitHub 账号"
                }
                self.devices = items
                self.needsDisplay = true
            }
        }
    }

    // ---------- HTTP ----------
    func request(_ urlString: String, method: String = "GET", acceptJSON: Bool = true,
                 timeout: Double = 8) -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.httpMethod = method
        if acceptJSON { req.setValue("application/json", forHTTPHeaderField: "Accept") }
        if method == "POST" {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("{}".utf8)
        }
        let sem = DispatchSemaphore(value: 0)
        var out: Data?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            out = data
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 2)
        return out
    }

    func centerRequest(_ path: String, tok: String = "", timeout: Double = 10,
                       method: String = "GET", body: [String: Any]? = nil) -> Data? {
        guard let url = URL(string: center + path) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        if !tok.isEmpty {
            req.setValue(tok, forHTTPHeaderField: "X-Auth-Token")
            req.setValue("Bearer " + tok, forHTTPHeaderField: "Authorization")
        }
        let sem = DispatchSemaphore(value: 0)
        var out: Data?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            out = data
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 2)
        return out
    }

    func get(_ path: String, timeout: Double = 8) -> Data? { return getWithToken(path, tok: token, timeout: timeout) }

    func getWithToken(_ path: String, tok: String, timeout: Double = 8) -> Data? {
        let sep = path.contains("?") ? "&" : "?"
        return request(base + path + sep + "t=" + tok, timeout: timeout)
    }

    func postLocal(_ path: String, json: [String: Any]? = nil) -> Data? {
        let sep = path.contains("?") ? "&" : "?"
        guard let url = URL(string: base + path + sep + "t=" + token) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: json ?? [:])
        let sem = DispatchSemaphore(value: 0)
        var out: Data?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            out = data
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 17)
        return out
    }

    func show(_ message: String) {
        DispatchQueue.main.async {
            self.toast = message
            self.toastUntil = Date().addingTimeInterval(6)
            self.needsDisplay = true
        }
    }

    // ---------- 动作 ----------
    func doAction(_ key: String) {
        if key.hasPrefix("device:") {
            let idx = Int(key.replacingOccurrences(of: "device:", with: "")) ?? -1
            if idx >= 0 && idx < devices.count {
                let d = devices[idx]
                if !d.address.isEmpty { copyToPasteboard(d.address) }
                show("已复制 \(d.name) 的地址")
            }
            return
        }
        switch key {
        case "prev": _ = postLocal("/api/prev"); show("上一首")
        case "play": _ = postLocal("/api/playpause"); show(state.playing ? "已暂停" : "继续播放")
        case "next": _ = postLocal("/api/next"); show("下一首")
        case "open": openExternal(publicURL())
        case "copy":
            copyToPasteboard(publicURL())
            show("访问地址已复制")
        case "netease": restartNetease()
        case "glfriendToggle": toggleGLFriend()
        case "uploadIPToggle": toggleUploadIP()
        case "glfriendPanel": openApp(GLFRIEND_APP)
        case "update": checkUpdate()
        case "github": loginGitHub()
        case "cancelLogin": cancelLogin()
        case "logout": logout()
        case "refreshDevices": refreshAccount(); show("正在刷新设备列表…")
        case "copyCode": copyToPasteboard(userCode); show("验证码已复制")
        case "deleteDevice": break
        case "rename": renameDevice()
        default: break
        }
    }

    func copyToPasteboard(_ value: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
    }

    func publicURL() -> String {
        if !state.publicURL.isEmpty { return state.publicURL }
        if !serverDir.isEmpty, let t = try? String(contentsOfFile: serverDir + "/address.txt", encoding: .utf8) {
            let first = t.split(separator: "\n").first.map(String.init) ?? ""
            if !first.isEmpty { return first.trimmingCharacters(in: .whitespaces) }
        }
        return base + "/?t=" + token
    }

    func openApp(_ path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            show("没装：\(path)")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", path]
        try? p.run()
    }

    func openExternal(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }

    // ---------- GitHub 登录 ----------
    func loginGitHub() {
        if loggingIn { openExternal("https://github.com/login/device"); return }
        loggingIn = true
        loginCancelled = false
        userCode = ""
        show("正在向 GitHub 申请登录码…")
        needsDisplay = true
        DispatchQueue.global().async {
            guard let data = self.centerRequest("/auth/github?format=json", timeout: 60),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self.finishLogin(message: "连不上账号中心，检查网络")
                return
            }
            guard obj["device_flow"] as? Bool == true,
                  let code = obj["user_code"] as? String,
                  let uri = obj["verification_uri"] as? String,
                  let flow = obj["flow"] as? String else {
                self.finishLogin(message: "账号中心未开启设备流登录")
                return
            }
            let interval = max(5, (obj["interval"] as? NSNumber)?.intValue ?? 5)
            DispatchQueue.main.async {
                self.userCode = code
                self.copyToPasteboard(code)
                self.toast = "验证码 \(code) 已复制，浏览器里粘贴授权"
                self.toastUntil = Date().addingTimeInterval(20)
                self.needsDisplay = true
            }
            self.openExternal(uri)
            let deadline = Date().addingTimeInterval(600)
            while Date() < deadline {
                if self.loginCancelled { return }
                Thread.sleep(forTimeInterval: Double(interval))
                if self.loginCancelled { return }
                guard let pd = self.centerRequest("/auth/github/device/poll?flow=" + flow, timeout: 40),
                      let pj = try? JSONSerialization.jsonObject(with: pd) as? [String: Any] else { continue }
                let status = (pj["status"] as? String) ?? ""
                if status == "ok", let newToken = pj["token"] as? String, !newToken.isEmpty {
                    self.session = newToken
                    try? newToken.write(toFile: self.sessionPath, atomically: true, encoding: .utf8)
                    DispatchQueue.main.async {
                        self.loggingIn = false
                        self.userCode = ""
                        if self.loginName.isEmpty { self.loginName = "GitHub 账号" }
                        self.toast = "GitHub 登录成功"
                        self.toastUntil = Date().addingTimeInterval(8)
                        self.needsDisplay = true
                    }
                    self.refreshAccount()
                    return
                }
                if status == "expired" { break }
            }
            self.finishLogin(message: "授权超时了，再点一次 GitHub 登录")
        }
    }

    func finishLogin(message: String) {
        DispatchQueue.main.async {
            self.loggingIn = false
            self.userCode = ""
            self.show(message)
        }
    }

    func cancelLogin() {
        loginCancelled = true
        loggingIn = false
        userCode = ""
        show("已取消 GitHub 登录")
        needsDisplay = true
    }

    func deleteDevice(_ device: DeviceItem) {
        guard device.id > 0, !session.isEmpty else { show("缺少设备 ID"); return }
        let data = centerRequest("/api/devices/delete", tok: session, timeout: 15,
                                 method: "POST", body: ["device_id": device.id])
        if let data = data,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           obj["ok"] as? Bool == true {
            show("已从账号移除：" + device.name)
            refreshAccount()
        } else {
            show("移除设备失败，请重试")
        }
        needsDisplay = true
    }

    func logout() {
        session = ""
        loginName = ""
        devices = []
        try? FileManager.default.removeItem(atPath: sessionPath)
        show("已退出 GitHub 登录")
        needsDisplay = true
    }

    func toggleUploadIP() {
        uploadIPOn.toggle()
        config["upload_public_ip"] = uploadIPOn
        if !serverDir.isEmpty {
            let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
            try? data?.write(to: URL(fileURLWithPath: serverDir + "/config.json"), options: .atomic)
        }
        show(uploadIPOn ? "已开启：上报公网地址" : "已关闭：不上报公网地址")
        needsDisplay = true
    }

    // ---------- 自定义设备名 ----------
    func renameDevice() {
        let alert = NSAlert()
        alert.messageText = "自定义设备名"
        alert.informativeText = "这个名字会显示在手机 / 手表的设备列表里。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = (config["device_name"] as? String) ?? (Host.current().localizedName ?? "Mac 电脑")
        alert.accessoryView = field
        if alert.runModal() != .alertFirstButtonReturn { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        config["device_name"] = name
        if let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: serverDir + "/config.json"))
        }
        show("设备名已改为 \(name)，正在同步…")
        needsDisplay = true
        DispatchQueue.global().async {
            let payload: [String: Any] = [
                "name": name,
                "device_name": name,
                "base_url": self.publicURL(),
                "token": self.token,
                "auth_mode": "token",
                "device_type": "mac",
                "force_name": true,
            ]
            if let d = self.postLocal("/api/devices/register", json: payload),
               let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               obj["ok"] as? Bool == true {
                self.show("设备名已同步：\(name)")
            } else {
                self.show("本机已改名，账号中心同步失败（公网未开启时正常）")
            }
            self.refreshAccount()
        }
    }

    func toggleGLFriend() {
        glfriendOn.toggle()
        config["netease_glfriend"] = glfriendOn
        if let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: serverDir + "/config.json"))
        }
        needsDisplay = true
        show(glfriendOn ? "已开启 GLFriend 参数（OpenGL）" : "已关闭 GLFriend 参数")
    }

    func restartNetease() {
        show("正在用调试模式重启网易云…")
        DispatchQueue.global().async {
            let kill = Process()
            kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            kill.arguments = ["-x", "NeteaseMusic"]
            try? kill.run()
            kill.waitUntilExit()
            Thread.sleep(forTimeInterval: 2.2)
            var args = ["-n", "-a", NETEASE_APP, "--args", "--remote-debugging-port=9222"]
            if self.glfriendOn { args += GLFRIEND_ARGS }
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = args
            do {
                try open.run()
            } catch {
                self.show("启动网易云失败：\(error.localizedDescription)")
                return
            }
            Thread.sleep(forTimeInterval: 7)
            var ok = false
            if let d = self.request("http://127.0.0.1:9222/json/version", acceptJSON: false, timeout: 4), !d.isEmpty { ok = true }
            if ok {
                self.show(self.glfriendOn ? "网易云已启动（带 GLFriend 参数）" : "网易云已启动（调试端口 9222）")
            } else {
                self.show("调试口没起来，检查网易云是否允许调试")
            }
        }
    }

    func checkUpdate() {
        show("正在检查更新…")
        let ver = state.version.isEmpty ? "0.0" : state.version
        DispatchQueue.global().async {
            guard let data = self.request(self.center + "/api/app/latest?platform=mac&version=" + ver, timeout: 10),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self.show("检查更新失败（网络或账号中心不可达）")
                return
            }
            if obj["update"] as? Bool == true {
                let v = obj["version"] as? String ?? ""
                self.show("发现新版本 \(v)，正在打开下载页")
                self.openExternal(obj["url"] as? String ?? self.center)
            } else {
                self.show("已是最新版本")
            }
        }
    }

    // ---------- 绘制 ----------
    func text(_ s: String, _ rect: NSRect, size: CGFloat, color: NSColor, bold: Bool = false,
              align: NSTextAlignment = .left, mono: Bool = false, limit: Int = 0) {
        let para = NSMutableParagraphStyle()
        para.alignment = align
        para.lineBreakMode = .byTruncatingTail
        let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
                        : NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: para]
        let shown = limit > 0 ? clipText(s, limit) : s
        (shown as NSString).draw(in: rect, withAttributes: attrs)
    }

    func card(_ rect: NSRect, fill: NSColor = CARD, radius: CGFloat = 16) {
        let p = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        fill.setFill()
        p.fill()
        BORDER.setStroke()
        p.lineWidth = 1
        p.stroke()
    }

    func spinner(_ center: NSPoint, radius: CGFloat, color: NSColor) {
        let p = NSBezierPath()
        p.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 270)
        p.lineWidth = 2
        color.setStroke()
        p.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        BG.setFill()
        bounds.fill()
        hits.removeAll()
        let w = bounds.width

        // 品牌行
        let logoRect = NSRect(x: 18, y: 18, width: 56, height: 56)
        ACCENT.setFill()
        NSBezierPath(roundedRect: logoRect, xRadius: 15, yRadius: 15).fill()
        text("♪", logoRect.offsetBy(dx: 0, dy: 12), size: 24, color: .white, bold: true, align: .center, mono: true)
        text("潇潇乐", NSRect(x: 86, y: 18, width: 180, height: 22), size: 18, color: TEXT, bold: true)
        text("MAC 控制台", NSRect(x: 86, y: 44, width: 180, height: 16), size: 10, color: MUTED2, bold: true)

        let dot = state.connected ? GREEN : AMBER
        dot.setFill()
        NSBezierPath(ovalIn: NSRect(x: w - 78, y: 22, width: 9, height: 9)).fill()
        text(state.connected ? "已连接" : "未连接", NSRect(x: w - 258, y: 16, width: 172, height: 18),
             size: 12, color: dot, bold: true, align: .right)
        let ver = state.version.isEmpty ? "0.2.5beta" : state.version
        text("v" + ver, NSRect(x: w - 258, y: 36, width: 172, height: 16), size: 10, color: MUTED2, align: .right)

        var y: CGFloat = 88

        // ===== GitHub 登录卡 =====
        let logged = !session.isEmpty
        if loggingIn {
            card(NSRect(x: 18, y: y, width: w - 36, height: 168))
            spinner(NSPoint(x: 36, y: y + 26), radius: 6, color: BLUE)
            text("等待 GitHub 授权…", NSRect(x: 48, y: y + 16, width: 220, height: 18), size: 12, color: BLUE, bold: true)
            if !userCode.isEmpty {
                let copyRect = NSRect(x: 18, y: y + 42, width: w - 36, height: 30)
                text("GitHub 验证码：" + userCode, NSRect(x: 34, y: y + 50, width: 240, height: 18),
                     size: 12, color: TEXT, bold: true, mono: true)
                text("（已复制）", NSRect(x: w - 96, y: y + 50, width: 62, height: 18), size: 10, color: MUTED2, align: .right)
                hits.append((copyRect, "copyCode"))
            } else {
                text("GitHub 验证码：获取中…", NSRect(x: 34, y: y + 50, width: 240, height: 18),
                     size: 12, color: MUTED, mono: true)
            }
            text("在浏览器输入验证码并授权后，回到这里会自动登录",
                 NSRect(x: 34, y: y + 76, width: w - 68, height: 16), size: 10, color: MUTED2, limit: 40)
            let cancelRect = NSRect(x: 18, y: y + 98, width: w - 36, height: 30)
            text("取消登录", NSRect(x: 34, y: y + 106, width: 120, height: 18), size: 12, color: RED, bold: true)
            hits.append((cancelRect, "cancelLogin"))
            text("首次登录会自动注册；登录一次后自动续用，Watch 跟随 iPhone 登录态。",
                 NSRect(x: 34, y: y + 134, width: w - 68, height: 26), size: 9, color: MUTED2, limit: 60)
            y += 168 + 10
        } else if logged {
            let devCount = devices.count
            let cardH = 54 + CGFloat(devCount) * 34 + 40
            card(NSRect(x: 18, y: y, width: w - 36, height: cardH))
            text("GitHub 登录", NSRect(x: 34, y: y + 12, width: 180, height: 14), size: 10, color: MUTED2, bold: true)
            text("✓", NSRect(x: 34, y: y + 30, width: 16, height: 18), size: 13, color: GREEN, bold: true)
            text("GitHub：" + loginName, NSRect(x: 52, y: y + 30, width: 200, height: 18),
                 size: 12, color: TEXT, bold: true, limit: 22)
            let outRect = NSRect(x: w - 112, y: y + 26, width: 78, height: 24)
            text("退出登录", NSRect(x: w - 106, y: y + 30, width: 72, height: 18), size: 11, color: RED, align: .right)
            hits.append((outRect, "logout"))
            var dy = y + 54
            text(devCount == 0 ? "我的设备（暂无，点右侧刷新）" : "我的设备 · \(devCount) 台",
                 NSRect(x: 34, y: dy, width: 230, height: 14), size: 10, color: MUTED2, bold: true)
            let refreshRect = NSRect(x: w - 128, y: dy - 5, width: 94, height: 22)
            text("刷新", NSRect(x: w - 104, y: dy - 1, width: 70, height: 16), size: 10, color: ACCENT,
                 bold: true, align: .right)
            hits.append((refreshRect, "refreshDevices"))
            dy += 18
            for (i, d) in devices.enumerated() {
                let rowRect = NSRect(x: 30, y: dy, width: w - 60, height: 32)
                card(rowRect, fill: CARD_SOFT, radius: 8)
                text(d.name, NSRect(x: 40, y: dy + 4, width: w - 150, height: 16), size: 11, color: TEXT,
                     bold: true, limit: 20)
                text(d.address.isEmpty ? d.kind : d.address, NSRect(x: 40, y: dy + 19, width: w - 150, height: 12),
                     size: 8, color: MUTED2, mono: true, limit: 40)
                let removeRect = NSRect(x: w - 104, y: dy + 6, width: 66, height: 22)
                text("移除", removeRect, size: 10, color: RED, align: .right)
                hits.append((removeRect, "deleteDevice:\(i)"))
                hits.append((rowRect, "device:\(i)"))
                dy += 34
            }
            let renameRect = NSRect(x: 30, y: dy + 4, width: w - 60, height: 30)
            card(renameRect, fill: CARD_SOFT, radius: 8)
            text("自定义本机设备名…", NSRect(x: 40, y: dy + 12, width: 160, height: 16), size: 11, color: MUTED)
            text((config["device_name"] as? String) ?? "", NSRect(x: w - 160, y: dy + 12, width: 120, height: 16),
                 size: 10, color: MUTED2, align: .right, limit: 16)
            hits.append((renameRect, "rename"))
            y += cardH + 10
        } else {
            card(NSRect(x: 18, y: y, width: w - 36, height: 104))
            text("GitHub 登录", NSRect(x: 34, y: y + 12, width: 180, height: 14), size: 10, color: MUTED2, bold: true)
            let loginRect = NSRect(x: 18, y: y + 32, width: w - 36, height: 30)
            text("使用 GitHub 登录", NSRect(x: 34, y: y + 40, width: 220, height: 18), size: 12, color: BLUE, bold: true)
            text("登录", NSRect(x: w - 100, y: y + 40, width: 66, height: 18), size: 10, color: MUTED2, align: .right)
            hits.append((loginRect, "github"))
            text("首次登录会自动注册；登录一次后自动续用，登录后自动获取你的全部设备。",
                 NSRect(x: 34, y: y + 68, width: w - 68, height: 26), size: 9, color: MUTED2, limit: 60)
            y += 104 + 10
        }

        // ===== 当前歌曲 =====
        card(NSRect(x: 18, y: y, width: w - 36, height: 128))
        text(state.song.isEmpty ? "还没有在播放" : state.song,
             NSRect(x: 34, y: y + 16, width: w - 68, height: 26), size: 16, color: TEXT, bold: true)
        text(state.artist.isEmpty ? "等待网易云" : state.artist,
             NSRect(x: 34, y: y + 44, width: w - 68, height: 20), size: 12, color: MUTED)
        let ratio = state.total > 0 ? min(1, max(0, state.current / state.total)) : 0
        let barY = y + 76
        CARD_SOFT.setFill()
        NSBezierPath(roundedRect: NSRect(x: 34, y: barY, width: w - 68, height: 6), xRadius: 3, yRadius: 3).fill()
        if ratio > 0 {
            ACCENT.setFill()
            NSBezierPath(roundedRect: NSRect(x: 34, y: barY, width: (w - 68) * ratio, height: 6),
                         xRadius: 3, yRadius: 3).fill()
        }
        text(fmt(state.current), NSRect(x: 34, y: barY + 16, width: 60, height: 14), size: 10, color: MUTED2, mono: true)
        text(state.total > 0 ? fmt(state.total) : "-0:00",
             NSRect(x: w - 94, y: barY + 16, width: 60, height: 14), size: 10, color: MUTED2, align: .right, mono: true)
        let phase = !state.connected ? "网易云未连接" : (state.playing ? "正在播放" : "已暂停")
        text(phase, NSRect(x: 34, y: y + 110, width: w - 68, height: 14), size: 10, color: MUTED2, align: .center)
        y += 128 + 10

        // ===== 播放控制 =====
        let cy = y + 31
        let buttons: [(String, CGFloat, CGFloat, String, NSColor, NSColor, CGFloat)] = [
            ("prev", 132, 48, "⏮", CARD_SOFT, BORDER, 18),
            ("play", 196, 62, state.playing ? "❚❚" : "▶", ACCENT, ACCENT, 20),
            ("next", 260, 48, "⏭", CARD_SOFT, BORDER, 18),
        ]
        for (key, x, d, glyph, fill, stroke, glyphSize) in buttons {
            let r = NSRect(x: x - d / 2, y: cy - d / 2, width: d, height: d)
            fill.setFill()
            let path = NSBezierPath(ovalIn: r)
            path.fill()
            stroke.setStroke()
            path.lineWidth = 1
            path.stroke()
            text(glyph, NSRect(x: r.minX, y: r.midY - glyphSize / 2 - 1, width: d, height: glyphSize + 6),
                 size: glyphSize, color: key == "play" ? .white : TEXT, bold: true, align: .center, mono: true)
            hits.append((r, key))
        }
        y += 66

        // ===== 地址卡 =====
        card(NSRect(x: 18, y: y, width: w - 36, height: 78))
        text("公网地址", NSRect(x: 34, y: y + 10, width: 200, height: 14), size: 10, color: MUTED2, bold: true)
        text(publicURL(), NSRect(x: 34, y: y + 29, width: w - 100, height: 18), size: 11, color: TEXT, mono: true, limit: 42)
        text("本机 " + base + "/?t=" + token, NSRect(x: 34, y: y + 49, width: w - 100, height: 14),
             size: 9, color: MUTED2, mono: true, limit: 46)
        y += 78 + 10

        // ===== 动作行 =====
        let rows: [(String, String, String)] = [
            ("open", "打开手机端页面", "浏览器里看遥控界面"),
            ("copy", "复制访问地址", "含访问口令"),
            ("netease", "重启网易云 · 调试模式", "端口 9222"),
            ("glfriendToggle", "GLFriend 参数（OpenGL）", glfriendOn ? "已开启" : "已关闭"),
            ("uploadIPToggle", "上传公网 IP", uploadIPOn ? "已开启" : "已关闭"),
            ("update", "检查更新", "账号中心"),
        ]
        for (key, label, hint) in rows {
            let r = NSRect(x: 18, y: y, width: w - 36, height: 40)
            card(r, fill: CARD_SOFT, radius: 12)
            text(label, NSRect(x: 34, y: y + 12, width: 210, height: 18), size: 12, color: TEXT, bold: true)
            let hintColor: NSColor = (key == "glfriendToggle") ? (glfriendOn ? GREEN : MUTED2) : (key == "uploadIPToggle" ? (uploadIPOn ? GREEN : MUTED2) : MUTED2)
            text(hint, NSRect(x: w - 190, y: y + 13, width: 154, height: 16), size: 10,
                 color: hintColor, bold: key == "glfriendToggle" || key == "uploadIPToggle", align: .right)
            hits.append((r, key))
            y += 46
        }

        if FileManager.default.fileExists(atPath: GLFRIEND_APP) {
            let r = NSRect(x: 18, y: y, width: w - 36, height: 32)
            card(r, fill: CARD, radius: 10)
            text("打开 GLFriend 面板（手动选网易云）", NSRect(x: 34, y: y + 8, width: 260, height: 16),
                 size: 11, color: MUTED)
            hits.append((r, "glfriendPanel"))
            y += 38
        }

        if Date() < toastUntil && !toast.isEmpty {
            card(NSRect(x: 18, y: y + 4, width: w - 36, height: 34), fill: CARD_SOFT, radius: 10)
            text(toast, NSRect(x: 30, y: y + 15, width: w - 60, height: 16), size: 11, color: MUTED,
                 align: .center, limit: 40)
            y += 42
        }

        // 窗口高度跟随内容
        let need = y + 16
        if abs(need - lastHeight) > 1 {
            lastHeight = need
            DispatchQueue.main.async {
                guard let win = self.window else { return }
                var frame = win.frame
                let current = win.contentRect(forFrameRect: frame).height
                let delta = need - current
                if abs(delta) > 1 {
                    frame.size.height += delta
                    frame.origin.y -= delta
                    win.setFrame(frame, display: true)
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        for (rect, key) in hits where rect.contains(p) {
            doAction(key)
            return
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var view: ConsoleView!
    var statusItem: NSStatusItem!
    var statusLine: NSMenuItem!
    var statusTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        prepareServerResources()
        setupWindow()
        setupStatusBar()
        view.startPolling()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSApp.activate(ignoringOtherApps: true)
            self.window.orderFrontRegardless()
        }
    }

    private func supportDir() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + "/Library/Application Support/XiaoLongMusic"
    }

    private func prepareServerResources() {
        let fm = FileManager.default
        let support = supportDir()
        let serverDir = support + "/server"
        try? fm.createDirectory(atPath: serverDir, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: support + "/lt-mac", withIntermediateDirectories: true)
        guard let res = Bundle.main.resourceURL else { return }
        let resServer = res.appendingPathComponent("server").path
        let copyNames = ["server.py", "auth_system.py", "gui.py", "lyrics_cache.json"]
        var serverChanged = false
        for name in copyNames {
            let src = resServer + "/" + name
            let dst = serverDir + "/" + name
            guard fm.fileExists(atPath: src) else { continue }
            let srcData = try? Data(contentsOf: URL(fileURLWithPath: src))
            let dstData = try? Data(contentsOf: URL(fileURLWithPath: dst))
            if srcData != nil && srcData != dstData {
                try? fm.removeItem(atPath: dst)
                try? fm.copyItem(atPath: src, toPath: dst)
                serverChanged = true
            }
        }
        for name in ["config.json", "access_token.txt", ".env.example"] {
            let src = resServer + "/" + name
            let dst = serverDir + "/" + name
            if fm.fileExists(atPath: src) && !fm.fileExists(atPath: dst) {
                try? fm.copyItem(atPath: src, toPath: dst)
            }
        }
        let ltDst = support + "/lt-mac"
        if fm.fileExists(atPath: res.appendingPathComponent("lt-mac").path) &&
            !fm.fileExists(atPath: ltDst + "/node_modules") {
            try? fm.removeItem(atPath: ltDst)
            try? fm.copyItem(atPath: res.appendingPathComponent("lt-mac").path, toPath: ltDst)
        }
        if fm.fileExists(atPath: res.appendingPathComponent("run-tunnel.sh").path) {
            try? fm.removeItem(atPath: support + "/run-tunnel.sh")
            try? fm.copyItem(atPath: res.appendingPathComponent("run-tunnel.sh").path, toPath: support + "/run-tunnel.sh")
        }
        let la = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/LaunchAgents"
        let plist = la + "/com.wmm.ncremote.server.plist"
        if !fm.fileExists(atPath: plist), let installer = Bundle.main.path(forResource: "install", ofType: "command") {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [installer]
            try? p.run()
        } else if serverChanged {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["kickstart", "-k", "gui/\(getuid())/com.wmm.ncremote.server"]
            try? p.run()
        }
        ensureServiceRunning()
    }

    private func ensureServiceRunning() {
        let health = URL(string: "http://127.0.0.1:8000/api/health")
        var req = URLRequest(url: health!)
        req.timeoutInterval = 1.0
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            ok = ((resp as? HTTPURLResponse)?.statusCode ?? 0) == 200
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 2)
        guard !ok else { return }
        for label in ["com.wmm.ncremote.server", "com.wmm.ncremote.tunnel"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["kickstart", "-k", "gui/\(getuid())/\(label)"]
            try? p.run()
        }
    }

    private func setupWindow() {
        let rect = NSRect(x: 0, y: 0, width: 392, height: 760)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "潇潇乐 · Mac 控制台"
        window.backgroundColor = BG
        window.isReleasedWhenClosed = false
        window.center()
        view = ConsoleView(frame: rect)
        view.wantsLayer = true
        window.contentView = view
        view.serverDir = supportDir() + "/server"
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "潇潇乐") {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageOnly
            } else {
                button.title = "潇"
            }
            button.toolTip = "潇潇乐"
        }
        let menu = NSMenu()
        statusLine = NSMenuItem(title: "正在检查服务…", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(makeItem("显示控制台", #selector(showConsole), "o"))
        menu.addItem(.separator())
        menu.addItem(makeItem("播放 / 暂停", #selector(playPause)))
        menu.addItem(makeItem("上一首", #selector(prevTrack)))
        menu.addItem(makeItem("下一首", #selector(nextTrack)))
        menu.addItem(.separator())
        menu.addItem(makeItem("复制公网地址", #selector(copyPublicURL)))
        menu.addItem(makeItem("打开手机端页面", #selector(openPublicURL)))
        menu.addItem(.separator())
        menu.addItem(makeItem("重启本机服务", #selector(restartService)))
        menu.addItem(makeItem("退出潇潇乐", #selector(quitApp), "q"))
        statusItem.menu = menu
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshStatusBar()
        }
        refreshStatusBar()
    }

    private func makeItem(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func refreshStatusBar() {
        guard let statusLine = statusLine, let view = view else { return }
        let s = view.state
        if s.song.isEmpty {
            statusLine.title = s.error.isEmpty ? "还没有在播放" : "服务未连接"
        } else {
            let icon = s.playing ? "▶" : "⏸"
            statusLine.title = "\(icon) \(clipText(s.song, 18))"
        }
        statusItem.button?.toolTip = s.song.isEmpty ? "潇潇乐" : "潇潇乐 · \(s.song)"
    }

    @objc private func showConsole() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func playPause() { view.doAction("play"); refreshStatusBar() }
    @objc private func prevTrack() { view.doAction("prev") }
    @objc private func nextTrack() { view.doAction("next") }
    @objc private func copyPublicURL() {
        let url = view.publicURL()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url, forType: .string)
        view.show("公网地址已复制")
    }
    @objc private func openPublicURL() { view.doAction("open") }
    @objc private func restartService() {
        for label in ["com.wmm.ncremote.server", "com.wmm.ncremote.tunnel"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["kickstart", "-k", "gui/\(getuid())/\(label)"]
            try? p.run()
        }
        view.show("正在重启本机服务…")
    }
    @objc private func quitApp() { NSApp.terminate(nil) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { return false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showConsole() }
        return true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
