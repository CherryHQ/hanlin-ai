import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Native SwiftUI mathematical formula renderer backed by CoreText (`HLMath`).
public struct HLMathView: View {
    public let tex: String
    public let fontSize: CGFloat
    public let displayMode: Bool?
    @Environment(\.colorScheme) private var colorScheme

    public init(_ tex: String, fontSize: CGFloat = 17, displayMode: Bool? = nil) {
        self.tex = tex
        self.fontSize = fontSize
        self.displayMode = displayMode
    }

    private var textColor: CGColor {
        #if canImport(UIKit)
        let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        return UIColor.label.resolvedColor(with: traits).cgColor
        #else
        return colorScheme == .dark ? CGColor(gray: 0.95, alpha: 1) : CGColor(gray: 0.1, alpha: 1)
        #endif
    }

    public var body: some View {
        let display = MathRenderer.layout(tex, fontSize: fontSize, displayMode: displayMode, textColor: textColor)
        Canvas { context, _ in
            context.withCGContext { cgContext in
                display.drawTopLeft(in: cgContext, at: .zero)
            }
        }
        .frame(width: max(1, ceil(display.width)), height: max(1, ceil(display.height)))
        .accessibilityLabel(Text(verbatim: MathParser.stripDelimiters(tex).tex))
    }
}
