#if canImport(UIKit)
import UIKit

/// Core Animation renderer with the six primitives observed in
/// AXHUDCoreAnimationRenderer: line / rect / circle / arc / text / image.
public final class AXHUDRenderer {
    public let rootLayer: CALayer

    private let shapePool: AXHUDLayerPool<CAShapeLayer>
    private let textPool: AXHUDLayerPool<CATextLayer>
    private let imagePool: AXHUDLayerPool<CALayer>
    private var scale: CGFloat = 3
    private var bounds: CGRect = .zero

    public init(rootLayer: CALayer = CALayer()) {
        self.rootLayer = rootLayer
        self.shapePool = AXHUDLayerPool { CAShapeLayer() }
        self.textPool = AXHUDLayerPool { CATextLayer() }
        self.imagePool = AXHUDLayerPool { CALayer() }
        rootLayer.masksToBounds = true
    }

    public func beginFrame(bounds: CGRect, scale: CGFloat) {
        self.bounds = bounds
        self.scale = scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rootLayer.frame = bounds
        shapePool.beginFrame()
        textPool.beginFrame()
        imagePool.beginFrame()
    }

    public func endFrame() {
        shapePool.finishFrame()
        textPool.finishFrame()
        imagePool.finishFrame()
        CATransaction.commit()
    }

    public func setVisible(_ visible: Bool) {
        rootLayer.isHidden = !visible
    }

    public func line(from: CGPoint, to: CGPoint, color: UIColor, width: CGFloat) {
        let layer = shapePool.dequeue()
        let path = UIBezierPath()
        path.move(to: from)
        path.addLine(to: to)
        configure(layer, path: path, fill: nil, stroke: color, width: width)
    }

    public func rect(_ rect: CGRect, color: UIColor, cornerRadius: CGFloat = 0) {
        let layer = shapePool.dequeue()
        let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
        configure(layer, path: path, fill: color, stroke: nil, width: 0)
    }

    public func strokeRect(_ rect: CGRect, color: UIColor, width: CGFloat, cornerRadius: CGFloat = 0) {
        let layer = shapePool.dequeue()
        let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
        configure(layer, path: path, fill: nil, stroke: color, width: width)
    }

    public func circle(center: CGPoint, radius: CGFloat, color: UIColor) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let layer = shapePool.dequeue()
        configure(layer, path: UIBezierPath(ovalIn: rect), fill: color, stroke: nil, width: 0)
    }

    public func strokeCircle(center: CGPoint, radius: CGFloat, color: UIColor, width: CGFloat) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let layer = shapePool.dequeue()
        configure(layer, path: UIBezierPath(ovalIn: rect), fill: nil, stroke: color, width: width)
    }

    public func arc(
        center: CGPoint,
        radius: CGFloat,
        startAngle: CGFloat,
        endAngle: CGFloat,
        color: UIColor,
        width: CGFloat,
        clockwise: Bool = true
    ) {
        let layer = shapePool.dequeue()
        let path = UIBezierPath(
            arcCenter: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: clockwise
        )
        configure(layer, path: path, fill: nil, stroke: color, width: width)
    }

    public func text(
        _ string: String,
        at point: CGPoint,
        fontSize: CGFloat,
        color: UIColor,
        alignment: CATextLayerAlignmentMode = .left
    ) {
        let layer = textPool.dequeue()
        layer.string = string
        layer.font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        layer.fontSize = fontSize
        layer.foregroundColor = color.cgColor
        layer.alignmentMode = alignment
        layer.contentsScale = scale
        layer.isWrapped = false
        let height = fontSize * 1.4
        let width = max(1, bounds.width - point.x)
        layer.frame = CGRect(x: point.x, y: point.y, width: width, height: height)
        attach(layer)
    }

    public func image(_ image: UIImage, in rect: CGRect, cornerRadius: CGFloat = 0) {
        let layer = imagePool.dequeue()
        layer.contents = image.cgImage
        layer.contentsGravity = .resizeAspect
        layer.frame = rect
        layer.cornerRadius = cornerRadius
        layer.masksToBounds = cornerRadius > 0
        attach(layer)
    }

    private func configure(_ layer: CAShapeLayer, path: UIBezierPath, fill: UIColor?, stroke: UIColor?, width: CGFloat) {
        layer.path = path.cgPath
        layer.fillColor = fill?.cgColor
        layer.strokeColor = stroke?.cgColor
        layer.lineWidth = width
        layer.contentsScale = scale
        layer.frame = bounds
        attach(layer)
    }

    private func attach(_ layer: CALayer) {
        if layer.superlayer !== rootLayer {
            layer.removeFromSuperlayer()
            rootLayer.addSublayer(layer)
        }
    }
}
#endif
