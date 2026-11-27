import SwiftUI
import UIKit

private final class ZoomableContainerScrollView: UIScrollView {
    let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1.0, bounds.size != .zero {
            imageView.frame = bounds
            contentSize = bounds.size
        }
    }
}

/// Hiển thị ảnh toàn màn hình hỗ trợ phóng to/thu nhỏ và chế độ Full canh vừa khít theo tỷ lệ ảnh
struct ZoomableImageView: UIViewRepresentable {
    let url: URL
    @Binding var isFullScreenFill: Bool
    var onSingleTap: () -> Void

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = ZoomableContainerScrollView()
        scrollView.delegate = context.coordinator
        scrollView.maximumZoomScale = 5.0
        scrollView.minimumZoomScale = 1.0
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never

        context.coordinator.imageView = scrollView.imageView
        context.coordinator.scrollView = scrollView

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleSingleTap)
        )
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        loadImage(into: scrollView.imageView, coordinator: context.coordinator)
        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        if context.coordinator.currentURL != url {
            context.coordinator.currentURL = url
            context.coordinator.appliedFillMode = false
            uiView.setZoomScale(1.0, animated: false)
            if let imageView = context.coordinator.imageView {
                loadImage(into: imageView, coordinator: context.coordinator)
            }
        }

        context.coordinator.onSingleTap = onSingleTap

        if context.coordinator.appliedFillMode != isFullScreenFill {
            context.coordinator.appliedFillMode = isFullScreenFill
            context.coordinator.applyFillMode(isFullScreenFill, animated: true)
        }
    }

    private func loadImage(into imageView: UIImageView, coordinator: Coordinator) {
        let targetURL = url
        DispatchQueue.global(qos: .userInitiated).async {
            let image = UIImage(contentsOfFile: targetURL.path)
            DispatchQueue.main.async {
                imageView.image = image
                if coordinator.appliedFillMode {
                    coordinator.applyFillMode(true, animated: false)
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, isFullScreenFill: $isFullScreenFill, onSingleTap: onSingleTap)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var currentURL: URL
        var isFullScreenFill: Binding<Bool>
        var appliedFillMode: Bool = false
        var onSingleTap: () -> Void
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?

        init(url: URL, isFullScreenFill: Binding<Bool>, onSingleTap: @escaping () -> Void) {
            self.currentURL = url
            self.isFullScreenFill = isFullScreenFill
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            if scale <= 1.02, appliedFillMode {
                appliedFillMode = false
                DispatchQueue.main.async {
                    self.isFullScreenFill.wrappedValue = false
                }
            }
        }

        /// Tính toán tỷ lệ zoom để ảnh vừa khít màn hình theo tỷ lệ dọc/ngang mà không làm biến dạng ảnh
        func applyFillMode(_ fill: Bool, animated: Bool) {
            guard let scrollView, let image = imageView?.image else { return }

            let boundsSize = scrollView.bounds.size
            let imgSize = image.size
            guard boundsSize.width > 0, boundsSize.height > 0,
                  imgSize.width > 0, imgSize.height > 0 else { return }

            if !fill {
                scrollView.setZoomScale(1.0, animated: animated)
                return
            }

            let fitScale = min(boundsSize.width / imgSize.width, boundsSize.height / imgSize.height)
            let fittedWidth = imgSize.width * fitScale
            let fittedHeight = imgSize.height * fitScale

            let targetZoom = max(boundsSize.width / fittedWidth, boundsSize.height / fittedHeight)
            let clampedZoom = min(max(targetZoom, 1.0), scrollView.maximumZoomScale)

            scrollView.setZoomScale(clampedZoom, animated: animated)

            // Căn giữa phần ảnh hiển thị sau khi fill
            let contentW = boundsSize.width * clampedZoom
            let contentH = boundsSize.height * clampedZoom
            let offsetX = max(0, (contentW - boundsSize.width) / 2.0)
            let offsetY = max(0, (contentH - boundsSize.height) / 2.0)
            scrollView.setContentOffset(CGPoint(x: offsetX, y: offsetY), animated: animated)
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
                appliedFillMode = false
                isFullScreenFill.wrappedValue = false
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let zoomScale: CGFloat = 2.5
                let width = scrollView.bounds.width / zoomScale
                let height = scrollView.bounds.height / zoomScale
                let rect = CGRect(
                    x: point.x - width / 2,
                    y: point.y - height / 2,
                    width: width,
                    height: height
                )
                scrollView.zoom(to: rect, animated: true)
            }
        }
    }
}
