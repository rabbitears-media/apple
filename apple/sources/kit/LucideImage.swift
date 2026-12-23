import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif
#if canImport(AppKit)
    import AppKit
#endif

private final class LucideBundle {}

extension LucideIcon {
    fileprivate static let bundle = Bundle(for: LucideBundle.self)
}

extension Image {
    /// A template image 24 points square: it takes the foreground style but not the font's size. A
    /// menu row's image is drawn at the system's size; elsewhere use `LucideGlyph`.
    public init(lucide icon: LucideIcon) {
        self.init(icon.rawValue, bundle: LucideIcon.bundle)
    }
}

/// A Lucide icon `size` points square, the size a font of that size would draw a glyph at.
public struct LucideGlyph: View {
    let icon: LucideIcon
    let size: CGFloat

    nonisolated public init(_ icon: LucideIcon, size: CGFloat) { (self.icon, self.size) = (icon, size) }

    public var body: some View {
        Image(lucide: icon).resizable().scaledToFit().frame(width: size, height: size)
    }
}

extension Label where Title == Text, Icon == Image {
    public init(_ titleKey: LocalizedStringKey, lucide icon: LucideIcon) {
        self.init {
            Text(titleKey)
        } icon: {
            Image(lucide: icon)
        }
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, lucide icon: LucideIcon) {
        self.init {
            Text(title)
        } icon: {
            Image(lucide: icon)
        }
    }
}

extension Label where Title == Text, Icon == LucideGlyph {
    public init(_ titleKey: LocalizedStringKey, lucide icon: LucideIcon, size: CGFloat) {
        self.init {
            Text(titleKey)
        } icon: {
            LucideGlyph(icon, size: size)
        }
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, lucide icon: LucideIcon, size: CGFloat) {
        self.init {
            Text(title)
        } icon: {
            LucideGlyph(icon, size: size)
        }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    public init(
        _ titleKey: LocalizedStringKey, lucide icon: LucideIcon, role: ButtonRole? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        self.init(role: role, action: action) { SwiftUI.Label(titleKey, lucide: icon) }
    }
}

extension Menu where Label == SwiftUI.Label<Text, Image> {
    public init(_ titleKey: LocalizedStringKey, lucide icon: LucideIcon, @ViewBuilder content: () -> Content) {
        self.init(content: content) { SwiftUI.Label(titleKey, lucide: icon) }
    }
}

extension ContentUnavailableView
where Label == SwiftUI.Label<Text, LucideGlyph>, Description == EmptyView, Actions == EmptyView {
    /// The icon is drawn as large as an unavailable-content view's symbol.
    public init(_ titleKey: LocalizedStringKey, lucide icon: LucideIcon) {
        self.init {
            SwiftUI.Label {
                Text(titleKey)
            } icon: {
                LucideGlyph(icon, size: 44)
            }
        }
    }
}

#if canImport(UIKit)
    extension UIImage {
        /// A template image, for CarPlay's templates, which tint it themselves.
        public convenience init?(lucide icon: LucideIcon) {
            self.init(named: icon.rawValue, in: LucideIcon.bundle, compatibleWith: nil)
        }
    }
#endif

#if canImport(AppKit)
    extension NSImage {
        /// A template image.
        public static func lucide(_ icon: LucideIcon) -> NSImage? {
            let image = LucideIcon.bundle.image(forResource: NSImage.Name(icon.rawValue))
            image?.isTemplate = true
            return image
        }
    }
#endif
