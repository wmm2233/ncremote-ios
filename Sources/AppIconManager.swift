import SwiftUI
import UIKit

/// 备用图标管理：iOS 的 setAlternateIconName 会在 App 内切换桌面图标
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
        Option(key: "AltDark", title: "暗金", preview: "IconPreviewDark"),
        Option(key: "AltPink", title: "粉霞", preview: "IconPreviewPink"),
        Option(key: "AltDoodle", title: "手绘原稿", preview: "IconPreviewDoodle")
    ]

    static var currentKey: String {
        UIApplication.shared.alternateIconName ?? ""
    }

    static var supported: Bool {
        UIApplication.shared.supportsAlternateIcons
    }

    /// 切换图标；系统会弹一次“已更改图标”的提示，这是 iOS 的正常行为
    @MainActor
    static func apply(_ key: String) async throws {
        guard supported else { throw IconError.unsupported }
        let target: String? = key.isEmpty ? nil : key
        guard UIApplication.shared.alternateIconName != target else { return }
        try await UIApplication.shared.setAlternateIconName(target)
    }

    enum IconError: LocalizedError {
        case unsupported

        var errorDescription: String? {
            switch self {
            case .unsupported: return "当前系统不支持更换图标"
            }
        }
    }
}

/// 设置页里的图标选择器
struct AppIconPicker: View {
    @State private var current: String = AppIcons.currentKey
    @State private var message: String = ""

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
                                .frame(width: 62, height: 62)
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
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            if !message.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.vertical, 4)
    }

    private func choose(_ option: AppIcons.Option) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { @MainActor in
            do {
                try await AppIcons.apply(option.key)
                current = AppIcons.currentKey
                message = "已切换为「\(option.title)」"
            } catch {
                message = "切换失败：\(error.localizedDescription)"
            }
        }
    }
}
