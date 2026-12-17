// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation

/// An opaque grouped-card background, derived purely from SwiftUI's
/// `ColorScheme` environment. The page uses `.background.secondary` (a tinted
/// hierarchical style) and cards use this brighter opaque color, restoring the
/// native grouped-table hierarchy without `UIColor`/`Color(uiColor:)`.
struct NativeGroupedCard: ViewModifier {
    func body(content: Content) -> some View {
        content.nativeHealthCard()
    }
}

extension View {
    func nativeGroupedCard() -> some View { modifier(NativeGroupedCard()) }
}

/// SwiftUI-native rendering helpers. These replace every UIKit value type the
/// app used to build visible elements or documents (`UIImage`, `UIFont`,
/// `UIColor`, `UIGraphicsPDFRenderer`, `PDFView`). Images are `CGImage`s shown
/// with `Image(decorative:)`, documents are SwiftUI views drawn by
/// `ImageRenderer` into a CoreGraphics PDF context. No UIKit or PDFKit views.
enum NativeRender {
    enum RenderError: LocalizedError {
        case pdfContextUnavailable
        case pageRenderingFailed
        var errorDescription: String? {
            switch self {
            case .pdfContextUnavailable: NativeLocalization.string("无法创建 PDF 上下文")
            case .pageRenderingFailed: NativeLocalization.string("页面渲染失败，未写入空白内容")
            }
        }
    }

    /// Standard A4-ish page in points.
    static let pageSize = CGSize(width: 595, height: 842)

    // MARK: - Image decoding / encoding (ImageIO, no UIKit)

    static func cgImage(contentsOfFile path: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func jpeg(_ image: CGImage, quality: CGFloat = 0.88) -> Data? {
        encode(image, type: UTType.jpeg.identifier as CFString,
               properties: [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    }

    static func png(_ image: CGImage) -> Data? {
        encode(image, type: UTType.png.identifier as CFString, properties: nil)
    }

    private static func encode(_ image: CGImage, type: CFString, properties: CFDictionary?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    // MARK: - PDF from SwiftUI views (ImageRenderer + CoreGraphics)

    /// Draws SwiftUI directly into PDF, preserving vector text and chart paths.
    @MainActor
    static func writePDF(to url: URL, pageSize: CGSize = NativeRender.pageSize,
                         scale: CGFloat = 2, pages: [AnyView]) throws {
        var box = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw RenderError.pdfContextUnavailable
        }
        defer { context.closePDF() }
        for page in pages {
            let renderer = ImageRenderer(content:
                page.frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
                    .environment(\.locale, NativeLocalization.currentLocale)
                    .background(.white).environment(\.colorScheme, .light).dynamicTypeSize(.large))
            var rendered = false
            renderer.render(rasterizationScale: scale) { size, draw in
                guard size.width > 0, size.height > 0 else { return }
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
                rendered = true
            }
            guard rendered else { throw RenderError.pageRenderingFailed }
        }
    }

    /// Measures the actual SwiftUI text layout. Long paragraphs continue on the
    /// next page; no character prefix or line limit discards exported content.
    @MainActor
    static func textPages(lines: [String], fontSize: CGFloat = 12,
                          heading: [String] = [], footer: String? = nil) throws -> [AnyView] {
        let margin: CGFloat = 40
        let spacing: CGFloat = 6
        let width = pageSize.width - 2 * margin
        func text(_ value: String) -> some View {
            Text(verbatim: value.isEmpty ? " " : value)
                .font(.system(size: fontSize)).foregroundStyle(.black)
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        func height(_ value: String) throws -> CGFloat {
            let renderer = ImageRenderer(content: text(value).environment(\.colorScheme, .light))
            var result: CGFloat = 0
            renderer.render { size, _ in result = size.height }
            guard result.isFinite, result > 0 else { throw RenderError.pageRenderingFailed }
            return ceil(result)
        }
        let headerHeight = try heading.reduce(CGFloat.zero) { try $0 + height($1) + spacing }
        let footerHeight = try footer.map { try height($0) + spacing } ?? 0
        let available = pageSize.height - 2 * margin - headerHeight - footerHeight
        guard available > fontSize * 2 else { throw RenderError.pageRenderingFailed }
        var chunks: [[String]] = []
        var chunk: [String] = []
        var used: CGFloat = 0
        func flush() {
            if !chunk.isEmpty { chunks.append(chunk); chunk = []; used = 0 }
        }
        for line in lines.isEmpty ? [""] : lines {
            var remaining = line
            repeat {
                let fullHeight = try height(remaining)
                if fullHeight <= available {
                    if used + (chunk.isEmpty ? 0 : spacing) + fullHeight > available { flush() }
                    used += (chunk.isEmpty ? 0 : spacing) + fullHeight
                    chunk.append(remaining)
                    break
                }
                flush()
                // A single paragraph can exceed a whole page. Find its largest
                // fitting grapheme prefix, retaining the exact remainder.
                let characters = Array(remaining)
                var low = 1
                var high = characters.count
                var count = 0
                while low <= high {
                    let middle = (low + high) / 2
                    if try height(String(characters.prefix(middle))) <= available {
                        count = middle; low = middle + 1
                    } else { high = middle - 1 }
                }
                guard count > 0 else { throw RenderError.pageRenderingFailed }
                chunks.append([String(characters.prefix(count))])
                remaining = String(characters.dropFirst(count))
            } while !remaining.isEmpty
        }
        flush()
        return chunks.map { lines in
            AnyView(VStack(alignment: .leading, spacing: spacing) {
                ForEach(Array(heading.enumerated()), id: \.offset) { _, line in text(line) }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in text(line) }
                if let footer { text(footer) }
            }.padding(margin).environment(\.colorScheme, .light))
        }
    }
}

/// The generated file and its immutable SwiftUI page snapshot share one source.
struct NativeRenderedDocument: Identifiable {
    let id = UUID()
    let url: URL
    let pages: [AnyView]
}

/// Keeps previews in SwiftUI, including on Duo where system document previews
/// can appear blank. Sharing exports the actual PDF generated from these pages.
struct NativeDocumentPreview: View {
    let document: NativeRenderedDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let width = max(1, min(NativeRender.pageSize.width, geometry.size.width - 32))
                let scale = width / NativeRender.pageSize.width
                ScrollView {
                    LazyVStack(spacing: 16) {
                        Text("共 \(document.pages.count) 页").font(.caption).foregroundStyle(.secondary)
                        ForEach(document.pages.indices, id: \.self) { index in
                            VStack(spacing: 8) {
                                document.pages[index]
                                    .frame(width: NativeRender.pageSize.width,
                                           height: NativeRender.pageSize.height, alignment: .topLeading)
                                    .background(.white)
                                    .environment(\.colorScheme, .light)
                                    .dynamicTypeSize(.large)
                                    .scaleEffect(scale, anchor: .topLeading)
                                    .frame(width: width, height: NativeRender.pageSize.height * scale,
                                           alignment: .topLeading)
                                Text("第 \(index + 1) / \(document.pages.count) 页")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(16).frame(maxWidth: .infinity)
                }
                .background(.background.secondary)
                .accessibilityIdentifier("document.preview")
            }
            .nativeNavigationTitle("文档预览")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("document.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: document.url) { Label("分享 PDF", systemImage: "square.and.arrow.up") }
                }
            }
        }
    }
}

extension NativeRender.RenderError: NativeRenderFailure {}
