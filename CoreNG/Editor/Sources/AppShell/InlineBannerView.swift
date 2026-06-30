import AppKit

final class InlineBannerView: NSView {
    private let icon = NSImageView()
    private let msgLabel = NSTextField(labelWithString: "")
    private let stack = NSStackView()
    private var actionButtons: [NSButton] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        let effect = NSVisualEffectView()
        effect.material = .underWindowBackground
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)

        icon.translatesAutoresizingMaskIntoConstraints = false
        msgLabel.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        msgLabel.textColor = .secondaryLabelColor
        msgLabel.lineBreakMode = .byTruncatingTail
        msgLabel.translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(msgLabel)

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sep)

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor),
            effect.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 30),
            sep.leadingAnchor.constraint(equalTo: leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: bottomAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    func showExternalChange(onReload: @escaping () -> Void, onKeep: @escaping () -> Void) {
        clearButtons()
        icon.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
        msgLabel.stringValue = "This file changed on disk."

        let reload = BannerButton(title: "Reload", action: onReload)
        let keep = BannerButton(title: "Keep Mine", action: onKeep)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(spacer)
        stack.addArrangedSubview(reload)
        stack.addArrangedSubview(keep)
        actionButtons = [reload, keep]

        animateIn()
    }

    func showReadOnly() {
        clearButtons()
        icon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Read only")
        icon.contentTintColor = .secondaryLabelColor
        msgLabel.stringValue = "This file is read-only."
        isHidden = false
    }

    func hide() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            isHidden = true
        } else {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.1
                animator().alphaValue = 0
            }, completionHandler: {
                self.isHidden = true
                self.alphaValue = 1
            })
        }
        clearButtons()
    }

    private func animateIn() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            isHidden = false
        } else {
            isHidden = false
            alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        }
    }

    private func clearButtons() {
        for b in actionButtons { stack.removeArrangedSubview(b); b.removeFromSuperview() }
        actionButtons = []
        for v in stack.arrangedSubviews where !(v is NSTextField) && !(v is NSImageView) {
            stack.removeArrangedSubview(v); v.removeFromSuperview()
        }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: isHidden ? 0 : 30) }
}

private final class BannerButton: NSButton {
    private let block: () -> Void

    init(title: String, action: @escaping () -> Void) {
        self.block = action
        super.init(frame: .zero)
        self.title = title
        self.bezelStyle = .inline
        self.controlSize = .small
        self.target = self
        self.action = #selector(run)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func run() { block() }
}
