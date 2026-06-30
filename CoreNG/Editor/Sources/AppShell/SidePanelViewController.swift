import AppKit

@MainActor
final class SidePanelViewController: NSViewController {
    let titleText: String
    private let bodyStack = NSStackView()
    private var rowsContainer = NSStackView()

    init(title: String) {
        self.titleText = title
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        self.view = v

        let header = NSTextField(labelWithString: titleText.uppercased())
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .secondaryLabelColor

        rowsContainer.orientation = .vertical
        rowsContainer.alignment = .leading
        rowsContainer.spacing = 6

        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 10
        bodyStack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.addArrangedSubview(header)
        bodyStack.addArrangedSubview(rowsContainer)
        v.addSubview(bodyStack)
        NSLayoutConstraint.activate([
            bodyStack.topAnchor.constraint(equalTo: v.safeAreaLayoutGuide.topAnchor, constant: 4),
            bodyStack.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            rowsContainer.leadingAnchor.constraint(equalTo: bodyStack.leadingAnchor, constant: 14),
        ])
    }

    // A file/outline-style row: SF Symbol + label.
    func setNavigatorItem(symbol: String, text: String) {
        clearRows()
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        let row = NSStackView(views: [icon, label])
        row.orientation = .horizontal
        row.spacing = 6
        rowsContainer.addArrangedSubview(row)
    }

    // Key/value inspector rows.
    func setInspectorRows(_ rows: [(String, String)]) {
        clearRows()
        for (k, val) in rows {
            let key = NSTextField(labelWithString: k)
            key.font = .systemFont(ofSize: 11)
            key.textColor = .tertiaryLabelColor
            let value = NSTextField(labelWithString: val)
            value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            value.textColor = .labelColor
            let row = NSStackView(views: [key, NSView(), value])
            row.orientation = .horizontal
            row.distribution = .fill
            row.translatesAutoresizingMaskIntoConstraints = false
            rowsContainer.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsContainer.widthAnchor, constant: -28).isActive = true
        }
    }

    private func clearRows() {
        rowsContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }
}
