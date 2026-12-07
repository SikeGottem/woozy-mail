// The Classic theme: Woozy Todo's own look, the app's default. Its colours are built in `MailInk.classic` in Ink.swift.
import SwiftUI

extension Theme {
    static let classic = Theme(id: "classic", name: "Classic", summary: "Woozy Todo's own look: grey ground, white sheets, blue.",
                               font: nil) { dark, increaseContrast, _ in
        MailInk.classic(dark: dark, increaseContrast: increaseContrast)
    }
}
