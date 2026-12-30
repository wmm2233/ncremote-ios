import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusLine: NSMenuItem!
    private let publicBase = "https://wmm2233-mac-2026.loca.lt"
    private let token = "E4S2_8w2JBke"
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "潇潇乐") {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageOnly
            } else {
                button.title = "潇"
            }
            button.toolTip = "潇潇乐 Mac 服务"
        }
        buildMenu()
        refreshStatus()
        timer = Timer.scheduledTimer(timeInterval: 5, target: self, selector: #selector(refreshStatus), userInfo: nil, repeats: true)
    }

    private func buildMenu() {
        let menu = NSMenu()
        statusLine = NSMenuItem(title: "正在检查服务…", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        menu.addItem(makeItem("打开公网控制页", #selector(openPublic)))
        menu.addItem(makeItem("复制公网地址", #selector(copyPublic)))
        menu.addItem(makeItem("复制公网地址（不含口令）", #selector(copyPublicBase)))
        menu.addItem(makeItem("复制局域网地址", #selector(copyLAN)))
        menu.addItem(makeItem("复制访问口令", #selector(copyToken)))
        menu.addItem(.separator())

        menu.addItem(makeItem("重启服务", #selector(restartServices), key: "r"))
        menu.addItem(makeItem("关闭服务（停止本地与公网）", #selector(stopServices)))
        menu.addItem(makeItem("重启网易云（GLFriend 兼容模式）", #selector(restartNetease)))
        menu.addItem(.separator())

        menu.addItem(makeItem("查看服务日志", #selector(openLogs)))
        menu.addItem(makeItem("打开安装目录", #selector(openDataDir)))
        menu.addItem(.separator())
        menu.addItem(makeItem("退出菜单栏控制台", #selector(quit)))
        statusItem.menu = menu
    }

    private func makeItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func run(_ path: String, _ args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    private func userAgentPath(_ name: String) -> String {
        let home = NSHomeDirectory()
        return "\(home)/Library/LaunchAgents/\(name).plist"
    }

    private func label(_ name: String) -> String {
        "gui/\(getuid())/\(name)"
    }

    private func bootstrapOrKick(_ name: String, _ labelName: String) {
        let path = userAgentPath(name)
        if FileManager.default.fileExists(atPath: path) {
            _ = run("/bin/launchctl", ["bootout", label(labelName)])
            _ = run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", path])
            _ = run("/bin/launchctl", ["enable", label(labelName)])
            _ = run("/bin/launchctl", ["kickstart", "-k", label(labelName)])
        }
    }

    private func startNetease() {
        _ = run("/usr/bin/pkill", ["-x", "NeteaseMusic"])
        _ = run("/usr/bin/open", ["-a", "/Applications/NeteaseMusic.app", "--args",
                                 "--enable-angle-features=disableBlendFuncExtended",
                                 "--use-angle=global",
                                 "--remote-debugging-port=9222"])
    }

    @objc private func refreshStatus() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let out = self?.run("/usr/bin/curl", ["-fsS", "--max-time", "2", "http://127.0.0.1:8000/api/health"]) ?? ""
            let ok = out.contains("\"ok\":true")
            DispatchQueue.main.async {
                self?.statusLine.title = ok ? "● 服务运行中" : "○ 服务未运行"
                self?.statusItem.button?.toolTip = ok ? "潇潇乐 Mac 服务运行中" : "潇潇乐 Mac 服务未运行"
            }
        }
    }

    private func copy(_ value: String, _ name: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        statusLine.title = "已复制：\(name)"
    }

    @objc private func openPublic() {
        if let url = URL(string: "\(publicBase)/?t=\(token)") { NSWorkspace.shared.open(url) }
    }

    @objc private func copyPublic() {
        copy("\(publicBase)/?t=\(token)", "公网地址")
    }

    @objc private func copyPublicBase() {
        copy(publicBase, "公网地址（不含口令）")
    }

    @objc private func copyLAN() {
        let en0 = run("/usr/sbin/ipconfig", ["getifaddr", "en0"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let en1 = run("/usr/sbin/ipconfig", ["getifaddr", "en1"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let ip = !en0.isEmpty ? en0 : (!en1.isEmpty ? en1 : "127.0.0.1")
        copy("http://\(ip):8000/?t=\(token)", "局域网地址")
    }

    @objc private func copyToken() {
        copy(token, "访问口令")
    }

    @objc private func restartServices() {
        bootstrapOrKick("com.wmm.ncremote.server", "com.wmm.ncremote.server")
        bootstrapOrKick("com.wmm.ncremote.tunnel", "com.wmm.ncremote.tunnel")
        startNetease()
        statusLine.title = "正在重启服务…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.refreshStatus() }
    }

    @objc private func stopServices() {
        for name in ["com.wmm.ncremote.server", "com.wmm.ncremote.tunnel"] {
            _ = run("/bin/launchctl", ["bootout", label(name)])
        }
        statusLine.title = "服务已关闭（网易云仍在播放）"
    }

    @objc private func restartNetease() {
        startNetease()
        statusLine.title = "已重启网易云"
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.refreshStatus() }
    }

    @objc private func openLogs() {
        let home = NSHomeDirectory()
        let path = "\(home)/Library/Logs"
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
        let log = "\(home)/Library/Logs/XiaoLongMusic-server.log"
        if FileManager.default.fileExists(atPath: log) {
            NSWorkspace.shared.open(URL(fileURLWithPath: log))
        }
    }

    @objc private func openDataDir() {
        let path = "\(NSHomeDirectory())/Library/Application Support/XiaoLongMusic"
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
