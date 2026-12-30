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
        format.opaque = false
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

extension UIImage {
    /// 按目标尺寸居中裁剪（aspect fill），避免异常分辨率/比例撑乱背景布局。
    func ncAspectFill(_ target: CGSize) -> UIImage? {
        guard target.width > 0, target.height > 0, size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            let scale = max(target.width / size.width, target.height / size.height)
            let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
            draw(in: CGRect(x: (target.width - drawSize.width) / 2,
                            y: (target.height - drawSize.height) / 2,
                            width: drawSize.width, height: drawSize.height))
        }
    }
}

/// 自定义外观：壁纸、透明度、模糊度。
///
/// 关键点：
/// - 图片一律按缩略图解码（最长边 1400），视图里不再实时 blur，避免大图把内存打爆；
/// - 之前那套「连续两次快速启动就删壁纸」的自愈逻辑会误伤正常用户（退出再进壁纸就没了），
///   这里去掉，改为解码失败时安静回落到默认背景，并保留手动「恢复默认」按钮。
@MainActor
final class Customization: ObservableObject {
    /// 已经模糊好的展示图（视图里只做 opacity，不再 blur）
    @Published private(set) var display: UIImage?
    @Published private(set) var hasWallpaper = false
    @Published var wallOpacity: Double {
        didSet { UserDefaults.standard.set(wallOpacity, forKey: Keys.opacity) }
    }
    @Published var wallBlur: Double {
        didSet {
            UserDefaults.standard.set(wallBlur, forKey: Keys.blur)
            scheduleRender()
        }
    }

    private enum Keys {
        static let opacity = "ncr.wall.opacity"
        static let blur = "ncr.wall.blur"
        static let file = "wallpaper.jpg"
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
        // 解码走缩略图，绝不把原图整张读进内存
        if let raw = Self.downsampled(fileURL, maxPixel: 1600),
           let image = Self.fitted(raw) {
            source = image
            display = Self.blurred(image, radius: wallBlur)
            hasWallpaper = true
        }
    }

    @discardableResult
    func setWallpaper(_ data: Data) -> Bool {
        guard let raw = Self.downsampled(data, maxPixel: 1600),
              let image = Self.fitted(raw) else { return false }
        source = image
        if let jpg = image.jpegData(compressionQuality: 0.85) {
            // 原子写入：写到一半被杀也不会留下坏文件
            try? jpg.write(to: fileURL, options: .atomic)
        }
        display = Self.blurred(image, radius: wallBlur)
        hasWallpaper = true
        return true
    }

    func clearWallpaper() {
        renderTask?.cancel()
        renderTask = nil
        source = nil
        display = nil
        hasWallpaper = false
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
        renderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled, let self, let image = self.source else { return }
            self.display = Self.blurred(image, radius: self.wallBlur)
        }
    }

    /// 统一裁成设备屏幕比例和分辨率；壁纸永远不参与布局测量。
    private static func fitted(_ image: UIImage) -> UIImage? {
        let bounds = UIScreen.main.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(UIScreen.main.scale, 3.0)
        let target = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        return image.ncAspectFill(target)
    }

    private static func downsampled(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        guard FileManager.default.fileExists(atPath: url.path),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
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
        let value = min(40, max(0, radius))
        guard value > 0.5, let ci = CIImage(image: image) else { return image }
        let output = ci.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: value])
            .cropped(to: ci.extent)
        guard let cg = ciContext.createCGImage(output, from: ci.extent) else { return image }
        return UIImage(cgImage: cg)
    }
}

/// 背景：自定义壁纸（已预渲染）+ 没壁纸时回落到深色渐变。
/// 用 GeometryReader 给出精确尺寸，再 clip，避免图片的固有比例反过来影响页面布局。
struct AppBackground: View {
    @ObservedObject var theme: Customization
    var playing: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = theme.display {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(theme.wallOpacity)
                } else {
                    AuroraBackground(playing: playing)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// 设置页：自定义壁纸（选图 + 透明度 + 模糊度）
struct WallpaperPicker: View {
    @ObservedObject var theme: Customization
    @State private var item: PhotosPickerItem?
    @State private var loading = false
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Group {
                    if let img = theme.display {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .overlay(Image(systemName: "photo").foregroundStyle(.white.opacity(0.5)))
                    }
                }
                .frame(width: 64, height: 64)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(theme.hasWallpaper ? "更换壁纸" : "选择壁纸", systemImage: "photo.on.rectangle")
                            .font(.subheadline)
                    }
                    .disabled(loading)

                    if loading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("正在处理图片…")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    } else if !message.isEmpty {
                        Text(message)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("建议用竖图，会自动裁切并压缩。")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }

                Spacer(minLength: 0)

                if theme.hasWallpaper {
                    Button(role: .destructive) {
                        theme.clearWallpaper()
                        message = "已恢复默认背景"
                    } label: {
                        Image(systemName: "trash")
                            .font(.footnote)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red.opacity(0.9))
                    .accessibilityLabel("恢复默认背景")
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("透明度")
                    Spacer()
                    Text("\(Int(theme.wallOpacity * 100))%")
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
                Slider(value: $theme.wallOpacity, in: 0.15...1.0)
                    .tint(Color.amAccent)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("模糊度")
                    Spacer()
                    Text("\(Int(theme.wallBlur))")
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
                Slider(value: $theme.wallBlur, in: 0...40, step: 1)
                    .tint(Color.amAccent)
            }
        }
        .padding(.vertical, 2)
        .onChange(of: item) { newValue in
            guard let newValue else { return }
            Task { @MainActor in
                loading = true
                message = ""
                defer {
                    loading = false
                    item = nil          // 允许重复选择同一张图
                }
                guard let data = try? await newValue.loadTransferable(type: Data.self) else {
                    message = "读取图片失败，换一张试试"
                    return
                }
                message = theme.setWallpaper(data) ? "壁纸已保存" : "这张图片无法解析"
            }
        }
    }
}

/// 壁纸效果预览：一张小样 + 一条玻璃胶囊，拖动滑杆能立刻看到变化
struct WallpaperPreview: View {
    @ObservedObject var theme: Customization

    var body: some View {
        ZStack {
            Color.black

            if let img = theme.display {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .opacity(theme.wallOpacity)
            } else {
                LinearGradient(
                    colors: [Color(red: 0.16, green: 0.10, blue: 0.24),
                             Color(red: 0.06, green: 0.07, blue: 0.12)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Text("还没有壁纸")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.35))
            }

            // 底部一小条暗角，保证预览里的玻璃条看得清
            LinearGradient(colors: [.clear, .black.opacity(0.35)],
                           startPoint: .center, endPoint: .bottom)

            VStack {
                Spacer()
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.15))
                        .frame(width: 38, height: 38)
                        .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.8)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("潇潇乐 预览").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        Text("液态玻璃 / 壁纸效果").font(.caption2).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill").font(.caption).foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassCapsule()
                .padding(12)
            }
        }
        .frame(height: 156)
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        )
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }
}
