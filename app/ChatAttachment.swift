import AppKit
import PDFKit

/// A file the user added to a message, reduced to what a model can read: a JPEG or plain text.
struct ChatAttachment: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case image, text }
    let id: UUID
    let name: String
    let kind: Kind
    /// Saved apart from the conversation, see `ChatArchive`.
    var data = Data()
    private enum CodingKeys: String, CodingKey { case id, name, kind }

    static let limit = 10, maxText = 40_000
    private static let maxFile = 50_000_000, maxSide = 2000

    /// How the text of a message refers to an image that travels beside it.
    var label: String { "Imagen \(id.uuidString.prefix(4)) «\(name)»" }

    /// What the model reads in place of the attachment.
    var note: String {
        kind == .image ? "\n[Adjunto: \(label)]"
            : "\n[Archivo adjunto «\(name)»]\n\(String(decoding: data, as: UTF8.self))\n[Fin de «\(name)»]"
    }

    /// Runs away from the main thread. A PDF gives one image for each page, up to `room`.
    static func read(_ url: URL, room: Int) throws -> (files: [ChatAttachment], notice: String?) {
        let name = url.lastPathComponent, kind = url.pathExtension.lowercased()
        if ["otriform", "foxium"].contains(kind) {
            throw CADFailure.message("«\(name)» es un proyecto. Ábrelo con Archivo → Abrir: el asistente ya ve la pieza abierta.")
        }
        if ["step", "stp"].contains(kind) { throw CADFailure.message("Abre «\(name)» con Archivo → Importar STEP y el asistente verá la pieza.") }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw CADFailure.message("«\(name)» no es un archivo.") }
        guard (values.fileSize ?? 0) <= maxFile else { throw CADFailure.message("«\(name)» supera los 50 MB.") }
        let data = try Data(contentsOf: url)
        if data.starts(with: Data("%PDF".utf8)) {
            guard let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0
            else { throw CADFailure.message("No se pudo leer «\(name)». Puede estar dañado o tener contraseña.") }
            let pages = try (0..<min(room, document.pageCount)).map { index in
                guard let page = document.page(at: index), let image = render(page) else { throw unreadable(name) }
                return ChatAttachment(id: UUID(), name: document.pageCount == 1 ? name : "\(name), página \(index + 1)", kind: .image, data: image)
            }
            return (pages, pages.count < document.pageCount
                    ? "De «\(name)» se adjuntaron las primeras \(pages.count) páginas de \(document.pageCount)." : nil)
        }
        if let image = image(from: data) { return ([ChatAttachment(id: UUID(), name: name, kind: .image, data: image)], nil) }
        guard !data.isEmpty, !data.contains(0), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        else { throw unreadable(name) }
        guard text.count <= maxText else { throw CADFailure.message("«\(name)» supera los \(maxText) caracteres. Adjunta solo la parte necesaria.") }
        return ([ChatAttachment(id: UUID(), name: name, kind: .text, data: Data(text.utf8))], nil)
    }

    private static func unreadable(_ name: String) -> CADFailure {
        .message("«\(name)» no se puede adjuntar. Usa imágenes, PDF o archivos de texto.")
    }

    /// Upright, without metadata such as the place of a photo, and no larger than models can use.
    static func image(from data: Data) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return jpeg(width: image.width, height: image.height) { $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)) }
    }

    private static func render(_ page: PDFPage) -> Data? {
        let box = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = CGFloat(maxSide) / max(size.width, size.height)
        return jpeg(width: max(1, Int(size.width * scale)), height: max(1, Int(size.height * scale))) {
            $0.scaleBy(x: scale, y: scale)
            page.draw(with: .cropBox, to: $0)
        }
    }

    /// White behind transparent drawings, which would otherwise turn black.
    private static func jpeg(width: Int, height: Int, draw: (CGContext) -> Void) -> Data? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) }
    }
}
