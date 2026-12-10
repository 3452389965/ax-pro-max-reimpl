import XCTest
import AXCore
import AXMenu

final class AXMenuModelTests: XCTestCase {
    private func makeModel() -> (AXMenuModel, String) {
        let suite = "ax.tests.\(UUID().uuidString)"
        let store = AXStore(suiteName: suite)
        return (AXMenuModel(store: store), suite)
    }

    func testZeroPersistsWhenDefaultIsNonZero() {
        let (model, suite) = makeModel()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let item = model.pages[0].sections[0].items[0]
        XCTAssertEqual(model.value(for: item), 1)
        model.setValue(0, for: item)
        XCTAssertEqual(model.value(for: item), 0)
    }

    func testRowsUseDistinctStorageKeys() {
        let (model, suite) = makeModel()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let scale = model.pages[0].sections[1].items[0]
        let range = model.pages[1].sections[0].items[1]
        XCTAssertNotEqual(scale.storageKey, range.storageKey)
        model.setValue(1.4, for: scale)
        model.setValue(5, for: range)
        XCTAssertEqual(model.value(for: scale), 1.4)
        XCTAssertEqual(model.value(for: range), 5)
    }

    func testDefaultsAreStable() {
        let pages = AXMenuModel.makeDefaultPages()
        XCTAssertEqual(pages.count, 7)
        XCTAssertEqual(pages[0].tab.identifier, "main")
        XCTAssertEqual(pages[6].tab.identifier, "info")
    }
}
