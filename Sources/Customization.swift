import CoreImage
import ImageIO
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

/// 自定义外观：壁纸、透明度、模糊度
/// 关键点：图片一律按 1024 缩略图解码 + CoreImage 预渲染模糊，视图里不再用实时 blur，
/// 避免大图进 SwiftUI 渲染管线把内存/GPU 打爆（上一版就是这么崩的）
@MainActor
final class Customization: ObservableObject {
    /// 已经模糊好的展示图（视图里只做 opacity，不再 blur）
    @Published private(set) var display: UIImage?
    @Published var wallOpacity: Double {
        didSet { UserDefaults.standard.set(wallOpacity, forKey: Keys.opacity) }
    }
    @Published var wallBlur: Double {
        didSet { UserDefaults.standard.set(wallBlur, forKey: Keys.blur); scheduleRender() }
    }

    private enum Keys {
        static let opacity = "ncr.wall.opacity"
        static let blur = "ncr.wall.blur"
        static let file = "wallpaper.jpg"
        static let guardCount = "ncr.wall.guard"
        static let guardAt = "ncr.wall.guardAt"
    }

    private var source: UIImage?
    private var renderTask: Task<Void, Never>?
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Keys.file)
    }

    init() {
        let defaults = UserDefaults.standard
        wallOpacity = defaults.object(forKey: Keys.opacity) as? Double ?? 1.0
        wallBlur = defaults.object(forKey: Keys.blur) as? Double ?? 0
        crashGuard()
        // 解码走缩略图，绝不把原图整张读进内存
        source = Self.downsampled(fileURL, maxPixel: 1024)
        if let source {
            display = Self.blurred(source, radius: wallBlur)
        }
    }

    /// 连续两次启动间隔极短，说明上次是崩溃退出：为了能进 App，自动清掉壁纸
    private func crashGuard() {
        let defaults = UserDefaults.standard
        let count = defaults.integer(forKey: Keys.guardCount)
        let last = defaults.object(forKey: Keys.guardAt) as? Date ?? .distantPast
        let quick = Date().timeIntervalSince(last) < 15
        let next = quick ? count + 1 : 1
        defaults.set(next, forKey: Keys.guardCount)
        defaults.set(Date(), forKey: Keys.guardAt)
        if next >= 2 {
            defaults.set(0, forKey: Keys.guardCount)
            try? FileManager.default.removeItem(at: fileURL)
            defaults.set(0.0, forKey: Keys.blur)
            defaults.set(1.0, forKey: Keys.opacity)
        }
    }

    func setWallpaper(_ data: Data) {
        guard let img = Self.downsampled(data, maxPixel: 1024) else { return }
        source = img
        if let jpg = img.jpegData(compressionQuality: 0.82) {
            let tmp = fileURL.appendingPathExtension("tmp")
            try? jpg.write(to: tmp)
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.moveItem(at: tmp, to: fileURL)
        }
        display = Self.blurred(img, radius: wallBlur)
    }

    func clearWallpaper() {
        source = nil
        display = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    func wallpaperPreviewB64(side: CGFloat = 768) -> String? {
        guard let source, let small = source.ncResized(side: side),
              let jpg = small.jpegData(compressionQuality: 0.7) else { return nil }
        return jpg.base64EncodedString()
    }

    // MARK: - 渲染

    private func scheduleRender() {
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self, let source = self.source else { return }
            let radius = self.wallBlur
            let image = Self.blurred(source, radius: radius)
            self.display = image
        }
    }

    private static func downsampled(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return downsampled(src, maxPixel: maxPixel)
    }

    private static func downsampled(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return downsampled(src, maxPixel: maxPixel)
    }

    private static func downsampled(_ src: CGImageSource, maxPixel: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    private static func blurred(_ image: UIImage, radius: Double) -> UIImage? {
        guard radius > 0.5, let ci = CIImage(image: image) else { return image }
        let output = ci.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: ci.extent)
        guard let cg = ciContext.createCGImage(output, from: ci.extent) else { return image }
        return UIImage(cgImage: cg)
    }
}

/// 背景：自定义壁纸（已预渲染）+ 没壁纸时回落到深色渐变
struct AppBackground: View {
    @ObservedObject var theme: Customization
    var playing: Bool

    var body: some View {
        ZStack {
            Color.black
            if let img = theme.display {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .opacity(theme.wallOpacity)
                    .ignoresSafeArea()
            } else {
                AuroraBackground(playing: playing)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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
                    if let img = theme.display {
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
                    Label(theme.display == nil ? "选择壁纸" : "更换壁纸", systemImage: "photo.on.rectangle")
                        .font(.subheadline)
                }
                Spacer(minLength: 0)
                if theme.display != nil {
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
                Slider(value: $theme.wallBlur, in: 0...40, step: 1)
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

/// 设置页：自定义 App 图标（选图 → 本地预览 → 传到电脑端，下次打包编进 App）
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
                 ? "iOS 只能切换到安装包里已有的图标：选好图会传到电脑端，下次打包自动应用。"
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
