#if canImport(UIKit)
import UIKit

/// Recycles CALayer instances per frame; mirrors AXHUDReusableLayerPool.
public final class AXHUDLayerPool<Layer: CALayer> {
    private var layers: [Layer] = []
    private var cursor: Int = 0
    private let factory: () -> Layer

    public init(capacity: Int = 64, factory: @escaping () -> Layer) {
        self.factory = factory
        layers.reserveCapacity(capacity)
    }

    public func beginFrame() {
        cursor = 0
    }

    public func dequeue() -> Layer {
        if cursor < layers.count {
            let layer = layers[cursor]
            cursor += 1
            layer.isHidden = false
            return layer
        }
        let layer = factory()
        layers.append(layer)
        cursor += 1
        return layer
    }

    public func finishFrame() {
        guard cursor < layers.count else { return }
        for index in cursor..<layers.count {
            layers[index].isHidden = true
        }
    }

    public var activeCount: Int { cursor }
    public var totalCount: Int { layers.count }
}
#endif
