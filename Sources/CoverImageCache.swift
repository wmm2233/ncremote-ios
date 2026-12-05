import Foundation
import UIKit

/// 全局封面缓存：主播放页、迷你播放条、页签栏可能同时显示同一张封面。
/// AsyncImage 在 200ms 状态轮询下会被反复重建，导致封面在占位图和真图之间闪；
/// 这里用 NSCache + 单飞请求，同一个 URL 只解码一次，视图重建时直接命中。
@MainActor
final class CoverImageCache: ObservableObject {
    static let shared = CoverImageCache()

    /// 封面解码完成后递增，让所有正在显示的 CoverImage 立即刷新。
    @Published private(set) var revision = 0

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private init() {
        cache.countLimit = 80
    }

    func cached(_ url: URL?) -> UIImage? {
        guard let url else { return nil }
        return cache.object(forKey: url.absoluteString as NSString)
    }

    func load(_ url: URL) async -> UIImage? {
        let key = url.absoluteString
        if let image = cache.object(forKey: key as NSString) {
            return image
        }
        if let task = inFlight[key] {
            return await task.value
        }
        let task = Task<UIImage?, Never> {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else { return nil }
            return image
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image {
            store(image, for: url)
        }
        return image
    }

    func store(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: url.absoluteString as NSString)
        revision &+= 1
    }
}
