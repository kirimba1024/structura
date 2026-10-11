import Foundation
import CoreText

package enum PixelUI {
    package static let bundle = Bundle.module

    @MainActor package static func registerFonts() {
        if let font = bundle.url(forResource: "Monocraft", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        }
    }
}
