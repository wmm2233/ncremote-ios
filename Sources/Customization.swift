import PhotosUI
import SwiftUI
import UIKit

/// 图片缩放：灵动岛小封面、自定义图标都用它
extension UIImage {
    func ncResized(side: CGFloat) -> UIImage? {
        let target = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            let w = size.width, h = size.height
            guard w > 0, h > 0 else { return }
            let scale = max(side / w, side / h)
            let drawSize = CGSize(width: w * scale, height: h * scale)
            let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)
            draw(in: CGRect(origin: origin, size: drawSize))
        }
    }
}

/// 自定义外观：壁纸、透明度、模糊度（存在 App 自己的沙盒里，不依赖 App Group）
@MainActor
final class Customization: ObservableObject {
    @Published var wallpaper: UIImage?
    @Published var wallOpacity: Double {
        didSet { UserDefaults.standard.set(wallOpacity, forKey: Keys.opacity) }
    }
    @Published var wallBlur: Double {
        didSet { UserDefaults.standard.set(wallBlur, forKey: Keys.blur) }
    }

    private enum Keys {
        static let opacity = "ncr.wall.opacity"
        static let blur = "ncr.wall.blur"
        static let file = "wallpaper.jpg"
    }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Keys.file)
    }

    init() {
        let defaults = UserDefaults.standard
        wallOpacity = defaults.object(forKey: Keys.opacity) as? Double ?? 1.0
        wallBlur = defaults.object(forKey: Keys.blur) as? Double ?? 0
        if let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) {
            wallpaper = img
        }
    }

    func setWallpaper(_ data: Data) {
        guard let img = UIImage(data: data) else { return }
        let long = max(img.size.width, img.size.height)
        let shrunk = long > 1600 ? (img.ncResized(side: 1440) ?? img) : img
        wallpaper = shrunk
        if let jpg = shrunk.jpegData(compressionQuality: 0.8) {
            try? jpg.write(to: fileURL)
        }
    }

    func clearWallpaper() {
        wallpaper = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    func wallpaperPreviewB64(side: CGFloat = 800) -> String? {
        guard let wallpaper, let small = wallpaper.ncResized(side: side),
              let jpg = small.jpegData(compressionQuality: 0.7) else { return nil }
        return jpg.base64EncodedString()
    }
}

/// 背景：自定义壁纸（可调透明度/模糊），没设壁纸时回落到深色渐变
struct AppBackground: View {
    @ObservedObject var theme: Customization
    var playing: Bool

    var body: some View {
        ZStack {
            Color.black
            if let img = theme.wallpaper {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: theme.wallBlur)
                    .opacity(theme.wallOpacity)
                    .overlay(Color.black.opacity(0.18))
                    .ignoresSafeArea()
            } else {
                AuroraBackground(playing: playing)
            }
        }
        .ignoresSafeArea()
    }
}

/// 设置页：自定义壁纸（选图 + 透明度 + 模糊度）
struct WallpaperPicker: View {
    @ObservedObject var theme: Customization
    @State private var item: PhotosPickerItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Group {
                    if let img = theme.wallpaper {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .overlay(Image(systemName: "photo").foregroundStyle(.white.opacity(0.5)))
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                PhotosPicker(selection: $item, matching: .images) {
                    Label(theme.wallpaper == nil ? "选择壁纸" : "更换壁纸", systemImage: "photo.on.rectangle")
                        .font(.subheadline)
                }
                Spacer(minLength: 0)
                if theme.wallpaper != nil {
                    Button("清除") { theme.clearWallpaper() }
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("透明度 \(Int(theme.wallOpacity * 100))%")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                Slider(value: $theme.wallOpacity, in: 0.15...1.0)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("模糊度 \(Int(theme.wallBlur))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                Slider(value: $theme.wallBlur, in: 0...40)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: item) { _, newValue in
            guard let newValue else { return }
            Task {
                if let data = try? await newValue.loadTransferable(type: Data.self) {
                    theme.setWallpaper(data)
                }
            }
        }
    }
}

/// 设置页：自定义 App 图标（选图 → 存本地预览 → 传到电脑端，下次打包直接编进 App）
struct CustomIconPicker: View {
    @ObservedObject var service: PlayerService
    @State private var item: PhotosPickerItem?
    @State private var preview: UIImage?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Group {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .overlay(Image(systemName: "app.badge").foregroundStyle(.white.opacity(0.5)))
                    }
                }
                .frame(width: 62, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                PhotosPicker(selection: $item, matching: .images) {
                    Label("选择自定义图标", systemImage: "photo.badge.plus")
                        .font(.subheadline)
                }
                Spacer(minLength: 0)
            }

            Text(message.isEmpty
                 ? "iOS 只能切换到安装包里已有的图标：选好图后会传到电脑端，下次打包自动应用。"
                 : message)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .onChange(of: item) { _, newValue in
            guard let newValue else { return }
            Task {
                guard let data = try? await newValue.loadTransferable(type: Data.self),
                      let img = UIImage(data: data),
                      let square = img.ncResized(side: 1024) else { return }
                preview = square
                let ok = await service.uploadCustomIcon(square)
                message = ok
                    ? "已传到电脑端，下次打包会把它编成可选图标。"
                    : "上传失败：请确认电脑端服务和网络都正常。"
            }
        }
    }
}
