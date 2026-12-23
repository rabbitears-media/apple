import XCTest

@testable import RabbitEarsKit

#if canImport(AppKit)
    import AppKit
#endif
#if canImport(UIKit)
    import UIKit
#endif

final class LucideIconTests: XCTestCase {
    /// The enum is generated from the list and the catalog from the same list, so a case with no
    /// image in the compiled bundle means the catalog was not built into this framework.
    func testEveryIconIsInTheBuiltCatalog() {
        for icon in LucideIcon.allCases {
            #if canImport(UIKit)
                XCTAssertNotNil(UIImage(lucide: icon), icon.rawValue)
            #else
                XCTAssertNotNil(NSImage.lucide(icon), icon.rawValue)
            #endif
        }
    }

    func testAFormIsItsOwnAssetNamedForItsForms() {
        XCTAssertEqual(LucideIcon.playFilled.rawValue, "lucide-play-filled")
        XCTAssertEqual(LucideIcon.contrastFilledMirrored.rawValue, "lucide-contrast-filled-mirrored")
        XCTAssertEqual(LucideIcon.repeat.rawValue, "lucide-repeat")
    }
}
