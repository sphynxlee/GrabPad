import AppKit
import CoreImage
import ImageIO

@MainActor
final class WallpaperCache {
    private var images: [String: NSImage] = [:]

    func request(screen: NSScreen, completion: @escaping (NSImage?) -> Void) {
        let pointSize = screen.frame.size
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
            completion(nil)
            return
        }
        let key = "\(url.path)|\(Int(pointSize.width))x\(Int(pointSize.height))"
        if let cached = images[key] {
            completion(cached)
            return
        }
        Task {
            let blurred = await Task.detached(priority: .userInitiated) {
                WallpaperCache.blur(url: url)
            }.value
            guard let blurred else {
                completion(nil)
                return
            }
            let image = NSImage(cgImage: blurred, size: pointSize)
            images[key] = image
            completion(image)
        }
    }

    private nonisolated static func blur(url: URL) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: 960]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let input = CIImage(cgImage: cgImage)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(46, forKey: kCIInputRadiusKey)
        guard var output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        if let tone = CIFilter(name: "CIColorControls") {
            tone.setValue(output, forKey: kCIInputImageKey)
            tone.setValue(0.92, forKey: kCIInputSaturationKey)
            tone.setValue(0.02, forKey: kCIInputBrightnessKey)
            if let toned = tone.outputImage?.cropped(to: input.extent) {
                output = toned
            }
        }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(output, from: input.extent)
    }
}
