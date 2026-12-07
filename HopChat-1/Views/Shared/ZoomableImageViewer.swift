//
//  ZoomableImageViewer.swift
//  HopChat-1
//
//  A full-screen photo you can pinch, double-tap and pan, the way Photos does
//  it. Zooming is a real UIScrollView underneath (SwiftUI's gestures can't
//  match its bounce and momentum). When the photo isn't zoomed, dragging it
//  down closes the viewer and the black fades as it goes. Given several
//  photos, it swipes sideways between them.
//

import SwiftUI
import UIKit

struct ZoomableImageViewer<Accessory: View>: View {

    /// One photo, or several to swipe through sideways.
    let urls: [URL]
    var title: String? = nil
    /// Called with the index of the photo now showing.
    var onPageChange: (Int) -> Void = { _ in }
    /// A button for the top-right corner, like Save to Photos. It gets the
    /// photo now showing.
    @ViewBuilder var accessory: (URL) -> Accessory

    @Environment(\.dismiss) private var dismiss
    @State private var page: Int
    /// How far the photo has been pulled down (points), to fade the black.
    @State private var pull: CGFloat = 0
    @State private var isZoomed = false

    init(urls: [URL], startIndex: Int = 0, title: String? = nil,
         onPageChange: @escaping (Int) -> Void = { _ in },
         @ViewBuilder accessory: @escaping (URL) -> Accessory) {
        self.urls = urls
        self.title = title
        self.onPageChange = onPageChange
        self.accessory = accessory
        _page = State(initialValue: min(max(startIndex, 0), max(urls.count - 1, 0)))
    }

    private var isPaged: Bool { urls.count > 1 }
    private var currentURL: URL? { urls.indices.contains(page) ? urls[page] : urls.first }

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(abs(pull) / 400, 0.8))
                .ignoresSafeArea()

            if isPaged {
                // Swipe sideways between photos; a zoomed photo keeps the
                // swipe for panning until it's zoomed back out.
                TabView(selection: $page) {
                    ForEach(urls.indices, id: \.self) { index in
                        photoPage(urls[index], index: index).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .scrollDisabled(isZoomed)
                .ignoresSafeArea()
            } else if let url = urls.first {
                photoPage(url, index: 0)
            }
        }
        .overlay(alignment: .top) { topBar }
        .presentationBackground(.clear)
        .statusBarHidden(isZoomed)
        .onAppear { prefetchNeighbours(of: page) }
        .onChange(of: page) { _, newPage in
            isZoomed = false
            pull = 0
            onPageChange(newPage)
            prefetchNeighbours(of: newPage)
        }
    }

    /// Decodes the photos either side, so a swipe lands on a sharp one.
    private func prefetchNeighbours(of index: Int) {
        for neighbour in [index - 1, index + 1] where urls.indices.contains(neighbour) {
            LocalImageCache.shared.prefetch(urls[neighbour], maxPixel: ZoomablePhotoPage.maxPixel)
        }
    }

    private func photoPage(_ url: URL, index: Int) -> some View {
        ZoomablePhotoPage(url: url,
                          onZoomChange: { if index == page { isZoomed = $0 } },
                          onPull: { if index == page { pull = $0 } },
                          onDismiss: { dismiss() })
            .ignoresSafeArea()
            .accessibilityLabel(Text(accessibilityName(index: index)))
    }

    private func accessibilityName(index: Int) -> String {
        if isPaged { return String(localized: "Photo \(index + 1) of \(urls.count)") }
        if let title { return String(localized: "Photo of \(title)") }
        return String(localized: "Photo")
    }

    /// The title, or "2 of 4" while swiping through several photos.
    private var heading: String? {
        if let title { return title }
        return isPaged ? String(localized: "\(page + 1) of \(urls.count)") : nil
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial.opacity(0.6), in: Circle())
            }
            .accessibilityLabel(Text("Close"))
            Spacer()
            if let heading {
                Text(heading)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: page)
            }
            Spacer()
            Group {
                if let currentURL { accessory(currentURL) }
            }
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.ultraThinMaterial.opacity(0.6), in: Circle())
            .opacity(Accessory.self == EmptyView.self ? 0 : 1)
        }
        .padding(.horizontal, 16)
        // Get out of the way while zooming or pulling.
        .opacity(isZoomed || abs(pull) > 10 ? 0 : 1)
        .animation(.easeOut(duration: 0.2), value: isZoomed)
    }
}

extension ZoomableImageViewer where Accessory == EmptyView {
    init(url: URL, title: String? = nil) {
        self.init(urls: [url], title: title) { _ in EmptyView() }
    }
}

/// One photo: loads it, then shows it zoomable.
private struct ZoomablePhotoPage: View {
    let url: URL
    let onZoomChange: (Bool) -> Void
    let onPull: (CGFloat) -> Void
    let onDismiss: () -> Void

    /// Sent photos are at most 1600 px, so this is the whole photo.
    static let maxPixel: CGFloat = 2400
    /// The size the chat already decoded, used until the sharp copy is in.
    private static let chatPixel: CGFloat = 900

    @State private var image: UIImage?

    init(url: URL, onZoomChange: @escaping (Bool) -> Void,
         onPull: @escaping (CGFloat) -> Void, onDismiss: @escaping () -> Void) {
        self.url = url
        self.onZoomChange = onZoomChange
        self.onPull = onPull
        self.onDismiss = onDismiss
        // Open on whatever is already in memory, so the zoom lands on a
        // photo, not a spinner.
        let cache = LocalImageCache.shared
        _image = State(initialValue: cache.cached(at: url, maxPixel: Self.maxPixel)
                       ?? cache.cached(at: url, maxPixel: Self.chatPixel))
    }

    var body: some View {
        ZStack {
            if let image {
                ZoomableImage(image: image,
                              onZoomChange: onZoomChange,
                              onPull: onPull,
                              onDismiss: onDismiss)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            if let sharp = await LocalImageCache.shared.image(at: url, maxPixel: Self.maxPixel) {
                image = sharp
            }
        }
    }
}

// MARK: - UIScrollView-backed zoom

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let onZoomChange: (Bool) -> Void
    let onPull: (CGFloat) -> Void
    let onDismiss: () -> Void

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView(image: image)
        view.onZoomChange = onZoomChange
        view.onPull = onPull
        view.onDismiss = onDismiss
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.setImage(image)
        view.onZoomChange = onZoomChange
        view.onPull = onPull
        view.onDismiss = onDismiss
    }
}

private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {

    var onZoomChange: ((Bool) -> Void)?
    var onPull: ((CGFloat) -> Void)?
    var onDismiss: (() -> Void)?

    private let imageView = UIImageView()
    private var lastSize: CGSize = .zero
    private var wasZoomed = false

    init(image: UIImage) {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 5
        bouncesZoom = true
        alwaysBounceVertical = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear

        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = false
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Swaps in a sharper copy of the same photo. Same shape, so the frame,
    /// zoom and pan all stay put.
    func setImage(_ image: UIImage) {
        guard imageView.image !== image else { return }
        imageView.image = image
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize {
            lastSize = bounds.size
            fitImage()
        }
    }

    /// Fit the photo to the screen at zoom 1 and centre it.
    private func fitImage() {
        guard let image = imageView.image, bounds.width > 0, bounds.height > 0,
              image.size.width > 0, image.size.height > 0 else { return }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        zoomScale = 1
        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        centerImage()
    }

    /// Keep the photo centred when it's smaller than the screen.
    private func centerImage() {
        let x = max((bounds.width - contentSize.width) / 2, 0)
        let y = max((bounds.height - contentSize.height) / 2, 0)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private var isZoomed: Bool { zoomScale > minimumZoomScale + 0.01 }

    @objc private func handleDoubleTap(_ tap: UITapGestureRecognizer) {
        if isZoomed {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = tap.location(in: imageView)
            let target: CGFloat = 2.5
            let size = CGSize(width: bounds.width / target, height: bounds.height / target)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                            width: size.width, height: size.height),
                 animated: true)
        }
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        if isZoomed != wasZoomed {
            wasZoomed = isZoomed
            onZoomChange?(isZoomed)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isZoomed else { onPull?(0); return }
        onPull?(contentOffset.y + contentInset.top)
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView,
                                   withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard !isZoomed else { return }
        let pulled = contentOffset.y + contentInset.top
        // Flick or pull far enough, either way, and it closes.
        if abs(pulled) > 110 || abs(velocity.y) > 1.6 {
            onDismiss?()
        }
    }
}
