import UIKit
import AVFoundation
import PDFKit
import ImageIO
import UniformTypeIdentifiers

enum VaultThumbnailError: Error {
    case missingSource
    case unsupported
    case encodeFailed
}

enum VaultThumbnailGenerator {
    static let maxPixel = 512

    static func makeJPEG(sourceURL: URL, uti: String, category: String) throws -> Data {
        let image: UIImage
        if category == "video" {
            image = try videoThumbnail(sourceURL)
        } else if category == "photo" {
            image = try imageThumbnail(sourceURL)
        } else if UTType(uti)?.conforms(to: .pdf) == true {
            image = try pdfThumbnail(sourceURL)
        } else if let candidate = try? imageThumbnail(sourceURL) {
            image = candidate
        } else {
            throw VaultThumbnailError.unsupported
        }
        guard let data = image.jpegData(compressionQuality: 0.72) else {
            throw VaultThumbnailError.encodeFailed
        }
        return data
    }

    private static func imageThumbnail(_ url: URL) throws -> UIImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw VaultThumbnailError.missingSource
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw VaultThumbnailError.unsupported
        }
        return UIImage(cgImage: image)
    }

    private static func videoThumbnail(_ url: URL) throws -> UIImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        do {
            let frame = try generator.copyCGImage(
                at: CMTime(seconds: 0.2, preferredTimescale: 600),
                actualTime: nil
            )
            return UIImage(cgImage: frame)
        } catch {
            throw VaultThumbnailError.unsupported
        }
    }

    private static func pdfThumbnail(_ url: URL) throws -> UIImage {
        guard let document = PDFDocument(url: url), let page = document.page(at: 0) else {
            throw VaultThumbnailError.unsupported
        }
        return page.thumbnail(of: CGSize(width: maxPixel, height: maxPixel), for: .mediaBox)
    }
}
