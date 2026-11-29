import AppKit
import QuartzCore

/// View backed by a CAMetalLayer. StripRenderer draws the strip into it.
final class StripView: NSView {
    let metalLayer = CAMetalLayer()
    var onMouseDown: ((NSEvent, NSPoint) -> Void)?
    var onSizeChange: ((CGSize) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func makeBackingLayer() -> CALayer { metalLayer }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        onSizeChange?(bounds.size)
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event, convert(event.locationInWindow, from: nil))
    }
}
