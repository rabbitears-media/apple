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
    /// A template image 24 points square: it takes the foreground style as an SF Symbol does, but
    /// not the font's size, which `lucideSize(_:)` sets.
    public init(lucide icon: LucideIcon) {
        self.init(icon.rawValue, bundle: LucideIcon.bundle)
    }

    /// The icon drawn `size` points square, the size an SF Symbol's font gave it.
    public func lucideSize(_ size: CGFloat) -> some View {
        resizable().scaledToFit().frame(width: size, height: size)
    }
}

extension Label where Title == Text, Icon == Image {
    public init(_ titleKey: LocalizedStringKey, lucide icon: LucideIcon) {
        self.init { Text(titleKey) } icon: { Image(lucide: icon) }
    }

    @_disfavoredOverload
    public init<S: StringProtocol>(_ title: S, lucide icon: LucideIcon) {
        self.init { Text(title) } icon: { Image(lucide: icon) }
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

extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == EmptyView, Actions == EmptyView {
    public init(_ titleKey: LocalizedStringKey, lucide icon: LucideIcon) {
        self.init { SwiftUI.Label(titleKey, lucide: icon) }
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
