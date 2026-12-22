import CoreText
import UIKit

/// Lays out a title and plain text on as many US Letter pages as it needs.
enum PDFMaker {
    @MainActor
    static func render(title: String, text: String) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let content = page.insetBy(dx: 64, dy: 64)
        let spacing = NSMutableParagraphStyle()
        spacing.lineSpacing = 3
        spacing.paragraphSpacing = 6

        let document = NSMutableAttributedString(string: title + "\n\n", attributes: [
            .font: UIFont.systemFont(ofSize: 20, weight: .bold), .foregroundColor: UIColor.black, .paragraphStyle: spacing,
        ])
        document.append(NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 11.5), .foregroundColor: UIColor.black, .paragraphStyle: spacing,
        ]))

        let setter = CTFramesetterCreateWithAttributedString(document)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            var start = 0
            repeat {
                context.beginPage()
                // Core Text draws from the bottom up.
                context.cgContext.textMatrix = .identity
                context.cgContext.translateBy(x: 0, y: page.height)
                context.cgContext.scaleBy(x: 1, y: -1)
                let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), CGPath(rect: content, transform: nil), nil)
                CTFrameDraw(frame, context.cgContext)
                let drawn = CTFrameGetVisibleStringRange(frame).length
                if drawn == 0 { break }
                start += drawn
            } while start < document.length
        }
    }
}
