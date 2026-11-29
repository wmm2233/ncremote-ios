import SwiftUI
import UIKit

/// 备用图标管理。
///
/// iOS 26 对备用图标做了更严格的名称解析：传给 `setAlternateIconName` 的名字必须能和
/// `CFBundleAlternateIcons` 里的条目、以及 Assets.xcassets 里的图标集名称对上。
/// 旧版本用的是自定义短名（AltDark），在 iOS 26.1 上会出现“点了没反应”，甚至让后续
/// 调用卡住。这里统一改用图标集全名（AppIconAltDark），并且调用前先检查 Info.plist，
/// 绝不把不存在的名字交给系统。
enum AppIcons {
    struct Option: Identifiable, Hashable {
        /// 空字符串代表默认图标
        let key: String
        let title: String
        let preview: String

        var id: String { key }
        var alternateName: String? { key.isEmpty ? nil : key }
    }

    static let options: [Option] = [
        Option(key: "", title: "紫夜 · 默认", preview: "IconPreviewDefault"),
        Option(key: "AppIconAltDark", title: "暗金", preview: "IconPreviewDark"),
        Option(key: "AppIconAltPink", title: "粉霞", preview: "IconPreviewPink"),
        Option(key: "AppIconAltDoodle", title: "手绘原稿", preview: "IconPreviewDoodle")
    ]

    /// Info.plist 里真正注册过的备用图标名
    static var registeredNames: Set<String> {
        guard let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any],
              let alternates = icons["CFBundleAlternateIcons"] as? [String: Any] else {
            return []
        }
        return Set(alternates.keys)
    }

    static var supported: Bool {
        UIApplication.shared.supportsAlternateIcons
    }

    /// 系统当前图标；把旧的短名映射回新名字
    static var currentKey: String {
        guard let name = UIApplication.shared.alternateIconName else { return "" }
        if options.contains(where: { $0.key == name }) { return name }
        if let option = options.first(where: { $0.key == "AppIcon" + name }) { return option.key }
        if let option = options.first(where: { $0.key.hasSuffix(name) }) { return option.key }
        return name
    }

    /// 把工程里使用的名字解析成系统认识的名字
    static func resolvedName(for key: String) -> String? {
        guard !key.isEmpty else { return nil }
        let names = registeredNames
        if names.contains(key) { return key }
        // 兼容旧包：CFBundleAlternateIcons 里只有 AltDark 这种短名
        let short = key.replacingOccurrences(of: "AppIcon", with: "")
        if names.contains(short) { return short }
        // 兼容另一种生成方式：只注册了 AppIconXxx
        if names.contains("AppIcon" + key) { return "AppIcon" + key }
        return nil
    }

    /// 切换图标。系统会弹一次“已更改图标”的提示，这是 iOS 的正常行为。
    @MainActor
    static func apply(_ key: String) async throws {
        guard supported else { throw IconError.unsupported }

        let target: String?
        if key.isEmpty {
            target = nil
        } else {
            guard let name = resolvedName(for: key) else {
                throw IconError.notInBundle(key)
            }
            target = name
        }

        guard UIApplication.shared.alternateIconName != target else { return }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            UIApplication.shared.setAlternateIconName(target) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    enum IconError: LocalizedError {
        case unsupported
        case notInBundle(String)

        var errorDescription: String? {
            switch self {
            case .unsupported:
                return "当前系统不支持更换图标（请确认 Info.plist 里已注册备用图标）"
            case .notInBundle(let name):
                return "安装包里没有「\(name)」这个图标，请重新安装最新版本"
            }
        }
    }
}

/// 设置页里的图标选择器
struct AppIconPicker: View {
    @State private var current: String = ""
    @State private var message: String = ""
    @State private var busy = false

    private var available: Bool {
        !AppIcons.registeredNames.isEmpty && AppIcons.supported
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ForEach(AppIcons.options) { option in
                    Button {
                        choose(option)
                    } label: {
                        VStack(spacing: 6) {
                            Image(option.preview)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 62, height: 62)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(current == option.key ? Color.amAccent : Color.white.opacity(0.18),
                                                      lineWidth: current == option.key ? 2 : 1)
                                )
                            Text(option.title)
                                .font(.caption2)
                                .foregroundStyle(current == option.key ? Color.amAccent : Color.white.opacity(0.55))
                        }
                        .opacity(busy ? 0.55 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)

            if !available {
                Text("这个安装包没有注册备用图标，请用最新 Actions 构建的 ipa 覆盖安装。")
                    .font(.caption2)
                    .foregroundStyle(.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            } else if !message.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(message.hasPrefix("已") ? Color.white.opacity(0.55) : Color.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("切换后系统会弹一次提示；桌面图标稍等一两秒就会变。")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { current = AppIcons.currentKey }
    }

    private func choose(_ option: AppIcons.Option) {
        guard !busy else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        busy = true
        message = ""

        Task { @MainActor in
            defer { busy = false }
            do {
                try await AppIcons.apply(option.key)
                // 系统写入 alternateIconName 有极短延迟，稍等一下再读
                try? await Task.sleep(nanoseconds: 250_000_000)
                current = AppIcons.currentKey
                message = "已切换为「\(option.title)」"
            } catch {
                current = AppIcons.currentKey
                message = "切换失败：\(error.localizedDescription)"
            }
        }
    }
}
