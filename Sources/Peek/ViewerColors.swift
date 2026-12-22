import AppKit

extension NSColor {
    /// Dark mode keeps the viewer's original near-black; light mode uses the system color.
    static let viewerBackground = adaptive(light: .windowBackgroundColor, dark: NSColor(white: 0.075, alpha: 1))
    static let viewerSidebar = adaptive(light: .controlBackgroundColor, dark: NSColor(white: 0.105, alpha: 1))

    private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}
