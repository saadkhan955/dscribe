import Cocoa

// MARK: - HUD

final class HUD {
    private let panel: NSPanel
    private let container: NSVisualEffectView
    private let label = NSTextField(labelWithString: "")
    private var bars: [NSView] = []
    private let barWeights: [CGFloat] = [0.45, 0.8, 1.0, 0.75, 0.5]
    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        container = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        container.material = .hudWindow; container.state = .active; container.wantsLayer = true; container.layer?.cornerRadius = 20
        for i in 0..<5 {
            let b = NSView(frame: NSRect(x: 16 + i * 5, y: 18, width: 3, height: 4))
            b.wantsLayer = true; b.layer?.backgroundColor = NSColor.white.cgColor; b.layer?.cornerRadius = 1.5
            container.addSubview(b); bars.append(b)
        }
        label.frame = NSRect(x: 48, y: 11, width: 136, height: 18)
        label.font = .systemFont(ofSize: 13, weight: .medium); label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        container.addSubview(label)
        panel.contentView = container
    }
    func show(_ text: String, color: NSColor = .systemRed) {
        DispatchQueue.main.async {
            self.label.stringValue = text
            let textW = ceil(self.label.intrinsicContentSize.width)
            let w = min(420, max(160, 48 + textW + 18))
            self.label.frame = NSRect(x: 48, y: 11, width: w - 64, height: 18)
            self.container.frame = NSRect(x: 0, y: 0, width: w, height: 40)
            let c: NSColor = (color == .systemRed || color == .systemGreen) ? .white : (color == .systemBlue ? NSColor(white: 0.7, alpha: 1) : color)
            for b in self.bars { b.layer?.backgroundColor = c.cgColor }
            if let s = NSScreen.main {
                let f = s.visibleFrame
                self.panel.setFrame(NSRect(x: f.midX - w / 2, y: f.minY + 60, width: w, height: 40), display: true)
            }
            self.panel.orderFrontRegardless()
        }
    }
    func level(_ l: Float) {
        DispatchQueue.main.async {
            let v = CGFloat(min(1, l * 2.2))
            for (i, b) in self.bars.enumerated() {
                let h = 4 + v * 18 * self.barWeights[i]
                let x = CGFloat(16 + i * 5)
                let y = 20 - h / 2
                b.frame = NSRect(x: x, y: y, width: 3, height: h)
            }
        }
    }
    func hide(after: TimeInterval = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + after) { self.panel.orderOut(nil) }
    }
}

