// Text size: a theme with its type a step larger or smaller, which is how the Text size preference reaches every view and every measurement.
import SwiftUI

// MARK: - Text size

extension Theme {
    /// This theme with its type a step larger or smaller. Standard (1) is the theme exactly. Notes never go under 14 pt, as every theme promises.
    func scaled(by factor: CGFloat) -> Theme {
        guard factor != 1 else { return self }
        var scaled = self
        func step(_ size: CGFloat) -> CGFloat { (size * factor * 2).rounded() / 2 }
        scaled.type.sizes = .init(title: step(type.sizes.title), body: step(type.sizes.body), note: max(min(type.sizes.note, 14), step(type.sizes.note)))
        scaled.type.lineSpacing = .init(title: step(type.lineSpacing.title), body: step(type.lineSpacing.body), note: step(type.lineSpacing.note))
        scaled.type.bodyLineStep = step(type.bodyLineStep)
        scaled.type.firstLineHeight = step(type.firstLineHeight)
        scaled.type.tracking = .init(heading: type.tracking.heading * factor, content: type.tracking.content * factor, chrome: type.tracking.chrome * factor)
        scaled.structure = scaledStructure(by: factor)
        // Larger type gets taller rows, so a line never crowds its row. Smaller type keeps the theme's rows: hit targets don't shrink.
        if factor > 1 {
            scaled.layout.rowHeight = (layout.rowHeight * factor).rounded()
            scaled.layout.cardHeight = (layout.cardHeight * factor).rounded()
        }
        return scaled
    }
}
