#if canImport(UIKit)
import XCTest
import UIKit
import AXHUD

final class AXHUDGeometryTests: XCTestCase {
    func testFullMenuRectRespectsSafeArea() {
        var geometry = AXHUDGeometry(
            screenBounds: CGRect(x: 0, y: 0, width: 390, height: 844),
            safeInsets: UIEdgeInsets(top: 47, left: 0, bottom: 34, right: 0)
        )
        XCTAssertEqual(geometry.menuRect.minX, 12)
        XCTAssertEqual(geometry.menuRect.minY, 55)
        XCTAssertEqual(geometry.menuRect.maxX, 378)
        XCTAssertEqual(geometry.menuRect.maxY, 802)

        geometry.mode = .compact
        geometry.compactAnchor = CGPoint(x: 300, y: 700)
        geometry.compactSize = CGSize(width: 56, height: 56)
        XCTAssertTrue(geometry.contains(CGPoint(x: 310, y: 710)))
        XCTAssertFalse(geometry.contains(CGPoint(x: 100, y: 100)))
    }

    func testTransitionTokensAreUnique() {
        var geometry = AXHUDGeometry(screenBounds: .zero)
        let first = geometry.beginTransition()
        let second = geometry.beginTransition()
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(geometry.isTransitioning)
        geometry.endTransition(token: first)
        XCTAssertTrue(geometry.isTransitioning)
        geometry.endTransition(token: second)
        XCTAssertFalse(geometry.isTransitioning)
    }
}
#endif
