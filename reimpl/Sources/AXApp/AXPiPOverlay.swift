#if canImport(UIKit)
import UIKit
import AVKit
import AVFoundation
import CoreImage
import os

/// 跨应用悬浮窗。
///
/// 沙盒 App 的 `UIWindow` 只能覆盖自己的 Scene，无法浮在别的 App 上。
/// 系统唯一允许第三方常驻在其他 App 之上的绘制面是 Picture in Picture：
/// 把 HUD 渲染成视频帧，交给 `AVPictureInPictureController` 的
/// sample-buffer 内容源，PiP 窗口就由 SpringBoard 托管，可以压在游戏、
/// 微信、桌面之上。代价是交互只能走 PiP 自带控件（播放/暂停、快进），
/// 点按画面会回到本 App。
///
/// 与内核注入（原版 DarkSword 那一层）不同，这条路径不需要越狱，也
/// 不需要任何私有 entitlement。
@available(iOS 15.0, *)
public final class AXPiPOverlay: NSObject {
    public static let shared = AXPiPOverlay()

    private static let frameSize = CGSize(width: 160, height: 160)
    private static let framesPerSecond: Double = 8
    private static let pageCount = 7
    private static let pageTitles = ["主要", "技能", "相机", "辅助", "装备", "自定义", "信息"]

    private let logger = Logger(subsystem: "com.axpro.reimpl", category: "pip")
    private let displayLayer = AVSampleBufferDisplayLayer()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var controller: AVPictureInPictureController?
    private var hostView: UIView?
    private var timer: Timer?
    private var pool: CVPixelBufferPool?
    private var page = 0
    private var paused = false
    private var started = false
    private var observers: [NSObjectProtocol] = []

    public private(set) var isEnabled = false
    public private(set) var lastError: String?

    /// 由 SceneDelegate 注入，PiP 的“播放/暂停”用来开关 HUD 菜单。
    public var onToggleMenu: (() -> Void)?

    private override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
    }

    // MARK: - 生命周期

    /// 把承载 sample buffer 的图层挂进窗口。图层必须有窗口归属，
    /// 否则 PiP 内容源拿不到可用尺寸。
    public func attach(to window: UIWindow) {
        guard hostView == nil else { return }
        // 内容源要求图层挂在可见窗口里；用 1pt、alpha 0.01 的宿主视图，
        // 既满足“在屏上”，又不会被看见，也不吃触摸。
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        host.backgroundColor = .clear
        host.isUserInteractionEnabled = false
        host.alpha = 0.01
        displayLayer.frame = host.bounds
        host.layer.addSublayer(displayLayer)
        window.addSubview(host)
        hostView = host
        logger.info("pip host attached")
    }

    public func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        lastError = nil
        if enabled {
            prepare()
        } else {
            teardown()
        }
    }

    private func prepare() {
        guard controller == nil else {
            startFrameLoop()
            return
        }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            lastError = "设备不支持画中画"
            logger.error("PiP unsupported")
            return
        }
        activateAudioSession(mixing: true)
        startFrameLoop()
        renderFrame()

        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        pip.requiresLinearPlayback = false
        controller = pip

        installObservers()
        logger.info("pip controller ready, canStart=\(pip.isPictureInPicturePossible, privacy: .public)")

        // 前台先起一次，验证内容源可用；随后进入后台由通知再次拉起。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.startIfPossible()
        }
    }

    private func teardown() {
        timer?.invalidate()
        timer = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        if let pip = controller, pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        }
        controller = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        logger.info("pip teardown")
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.startIfPossible()
        })
        observers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // 回到前台后 PiP 会收起，重新渲染一帧保证内容不黑。
            self?.renderFrame()
        })
    }

    public func startIfPossible() {
        guard isEnabled, let pip = controller else { return }
        guard !pip.isPictureInPictureActive else { return }
        guard pip.isPictureInPicturePossible else {
            lastError = "当前不可启动画中画（内容源未就绪）"
            logger.error("pip cannot start yet")
            // 内容源可能还没出第一帧，稍后重试一次。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, let pip = self.controller, self.isEnabled else { return }
                if pip.isPictureInPicturePossible && !pip.isPictureInPictureActive {
                    pip.startPictureInPicture()
                }
            }
            return
        }
        pip.startPictureInPicture()
        logger.info("pip start requested")
    }

    private func activateAudioSession(mixing: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .moviePlayback,
                options: mixing ? [.mixWithOthers] : []
            )
            try session.setActive(true)
            logger.info("audio session active mixing=\(mixing, privacy: .public)")
        } catch {
            lastError = "音频会话失败：\(error.localizedDescription)"
            logger.error("audio session failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - 帧循环

    private func startFrameLoop() {
        guard timer == nil else { return }
        let interval = 1.0 / Self.framesPerSecond
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.renderFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        started = true
    }

    private func makePoolIfNeeded() -> CVPixelBufferPool? {
        if let pool { return pool }
        let width = Int(Self.frameSize.width)
        let height = Int(Self.frameSize.height)
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var created: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &created)
        pool = created
        return created
    }

    private func renderFrame() {
        guard isEnabled, let pool = makePoolIfNeeded() else { return }
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
              let buffer = pixelBuffer else { return }

        let image = drawFrame()
        guard let cgImage = image.cgImage else { return }
        ciContext.render(
            CIImage(cgImage: cgImage),
            to: buffer,
            bounds: CGRect(origin: .zero, size: Self.frameSize),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        enqueue(buffer)
    }

    private func enqueue(_ buffer: CVPixelBuffer) {
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &format
        )
        guard let format else { return }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(Self.framesPerSecond)),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard let sampleBuffer else { return }

        if displayLayer.status == .failed {
            displayLayer.flush()
        }
        displayLayer.enqueue(sampleBuffer)
    }

    // MARK: - 绘制

    private func drawFrame() -> UIImage {
        let size = Self.frameSize
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let bounds = CGRect(origin: .zero, size: size)
            let cg = context.cgContext

            let colors = [
                UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1).cgColor,
                UIColor(red: 0.05, green: 0.09, blue: 0.13, alpha: 1).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0, 1]
            let gradient = locations.withUnsafeBufferPointer { buffer in
                CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors,
                    locations: buffer.baseAddress
                )
            }
            if let gradient {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            } else {
                UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1).setFill()
                cg.fill(bounds)
            }

            // 画成一颗球：整帧就是圆面，窗口圆角会把四角切掉，视觉上接近悬浮球。
            let inset: CGFloat = 4
            let ball = bounds.insetBy(dx: inset, dy: inset)
            cg.setFillColor(UIColor(red: 0.06, green: 0.09, blue: 0.13, alpha: 1).cgColor)
            cg.fillEllipse(in: ball)
            cg.setStrokeColor(UIColor(red: 0.35, green: 0.78, blue: 1, alpha: 0.9).cgColor)
            cg.setLineWidth(3)
            cg.strokeEllipse(in: ball)

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            ("AX" as NSString).draw(
                in: CGRect(x: ball.minX, y: ball.midY - 17, width: ball.width, height: 34),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 30, weight: .heavy),
                    .foregroundColor: UIColor(red: 0.55, green: 0.86, blue: 1, alpha: 1),
                    .paragraphStyle: paragraph
                ]
            )

            // 右下角状态点：绿=运行，橙=暂停。
            let dot = CGRect(x: ball.maxX - 26, y: ball.maxY - 26, width: 16, height: 16)
            let dotColor = paused
                ? UIColor(red: 1.0, green: 0.62, blue: 0.25, alpha: 1)
                : UIColor(red: 0.32, green: 0.86, blue: 0.55, alpha: 1)
            dotColor.setFill()
            cg.fillEllipse(in: dot)
        }
    }
}

// MARK: - PiP 代理

@available(iOS 15.0, *)
extension AXPiPOverlay: AVPictureInPictureControllerDelegate {
    public func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        logger.info("pip started")
    }

    public func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        logger.info("pip stopped")
    }

    public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        lastError = "画中画启动失败：\(error.localizedDescription)"
        logger.error("pip failed: \(error.localizedDescription, privacy: .public)")
    }
}

@available(iOS 15.0, *)
extension AXPiPOverlay: AVPictureInPictureSampleBufferPlaybackDelegate {
    public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        setPlaying playing: Bool
    ) {
        paused = !playing
        onToggleMenu?()
        renderFrame()
    }

    public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        page = (page + 1) % Self.pageCount
        renderFrame()
        completionHandler()
    }

    public func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        logger.info("pip render size \(newRenderSize.width)x\(newRenderSize.height)")
    }

    public func pictureInPictureControllerTimeRangeForPlayback(
        _ controller: AVPictureInPictureController
    ) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    public func pictureInPictureControllerIsPlaybackPaused(
        _ controller: AVPictureInPictureController
    ) -> Bool {
        paused
    }
}
#endif
