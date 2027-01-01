import SwiftUI

/// A request's status as a tag: over a poster as a badge, or beside a title as a tag tinted by its color.
public struct RequestStatusTag: View {
    public enum Style: Sendable { case badge, tag }
    let status: RequestStatus
    let style: Style
    let size: CGFloat

    public init(_ status: RequestStatus, style: Style = .tag, size: CGFloat = 12) {
        (self.status, self.style, self.size) = (status, style, size)
    }

    public var body: some View {
        if let label = status.label {
            let color = Color(hex: status.rgb)
            HStack(spacing: size * 0.4) {
                if style == .badge { Circle().fill(color).frame(width: size * 0.55, height: size * 0.55) }
                Text(label).font(.system(size: size, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(color)
            .padding(.horizontal, size * 0.65).padding(.vertical, size * 0.2)
            .background(
                style == .badge ? Color(white: 0.11, opacity: 0.88) : color.opacity(0.18),
                in: .rect(cornerRadius: size * 0.35)
            )
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
        }
    }
}
