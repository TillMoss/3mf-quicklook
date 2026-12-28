import QuickLookThumbnailing
import CoreGraphics

final class ThumbnailProvider: QLThumbnailProvider {
    /// Rettangolo che copre l'intera bitmap, qualunque sia la scala (1x/2x) applicata al contesto.
    static func fullRect(_ ctx: CGContext) -> CGRect {
        ctx.convertToUserSpace(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height)).standardized
    }

    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let url = request.fileURL
        let maxSize = request.maximumSize

        // 1. Immagine già incorporata nel file (Bambu Studio, OrcaSlicer, MakerWorld…): immediata.
        if let image = ThreeMFLoader.embeddedThumbnail(url: url) {
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let k = min(maxSize.width / w, maxSize.height / h)
            let size = CGSize(width: max(1, (w * k).rounded()), height: max(1, (h * k).rounded()))
            handler(QLThumbnailReply(contextSize: size, drawing: { ctx in
                ctx.interpolationQuality = .high
                ctx.draw(image, in: ThumbnailProvider.fullRect(ctx))
                return true
            }), nil)
            return
        }

        // 2. Nessuna immagine: disegna il modello dalla geometria.
        do {
            let model = try ThreeMFLoader.load(url: url, maxModelBytes: 400_000_000, maxTriangles: 6_000_000)
            let side = min(maxSize.width, maxSize.height)
            let size = CGSize(width: side, height: side)
            let pixels = CGSize(width: side * request.scale, height: side * request.scale)
            guard let image = SceneBuilder.snapshot(model: model, pixelSize: pixels) else {
                handler(nil, ThreeMFError.empty)
                return
            }
            handler(QLThumbnailReply(contextSize: size, drawing: { ctx in
                ctx.draw(image, in: ThumbnailProvider.fullRect(ctx))
                return true
            }), nil)
        } catch {
            handler(nil, error)
        }
    }
}
