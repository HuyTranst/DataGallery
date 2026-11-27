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

/// Hiển thị ảnh toàn màn hình hỗ trợ phóng to/thu nhỏ (pinch & double-tap)
struct ZoomableImageView: UIViewRepresentable {
    let url: URL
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

        loadImage(into: scrollView.imageView)
        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        if context.coordinator.currentURL != url {
            context.coordinator.currentURL = url
            uiView.setZoomScale(1.0, animated: false)
            if let imageView = context.coordinator.imageView {
                loadImage(into: imageView)
            }
        }
        context.coordinator.onSingleTap = onSingleTap
    }

    private func loadImage(into imageView: UIImageView) {
        let targetURL = url
        DispatchQueue.global(qos: .userInitiated).async {
            let image = UIImage(contentsOfFile: targetURL.path)
            DispatchQueue.main.async {
                imageView.image = image
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, onSingleTap: onSingleTap)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var currentURL: URL
        var onSingleTap: () -> Void
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?

        init(url: URL, onSingleTap: @escaping () -> Void) {
            self.currentURL = url
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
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
