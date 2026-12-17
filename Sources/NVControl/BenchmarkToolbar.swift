import AppKit

final class BenchmarkToolbar: NSView {
    let statusLabel = NSTextField(wrappingLabelWithString: "")
    let hintLabel = NSTextField(wrappingLabelWithString: "")

    init(benchmarkButton: NSButton, stressButton: NSButton, rayTracingButton: NSButton, modeControl: NSSegmentedControl) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.090, green: 0.098, blue: 0.114, alpha: 1.0).cgColor

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        statusLabel.textColor = NSColor(white: 0.94, alpha: 1.0)
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = NSColor(white: 0.60, alpha: 1.0)
        for label in [statusLabel, hintLabel] {
            label.isSelectable = false
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let statusRow = NSStackView(views: [statusLabel, benchmarkButton, stressButton])
        let hintRow = NSStackView(views: [hintLabel, rayTracingButton, modeControl])
        for row in [statusRow, hintRow] {
            row.translatesAutoresizingMaskIntoConstraints = false
            row.orientation = .horizontal
            row.distribution = .fill
            row.alignment = .centerY
            row.spacing = 8
            addSubview(row)
        }

        let separator = NSView()
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor(white: 1.0, alpha: 0.08).cgColor
        addSubview(separator)

        NSLayoutConstraint.activate([
            statusRow.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            statusRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            statusRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            hintRow.topAnchor.constraint(equalTo: statusRow.bottomAnchor, constant: 4),
            hintRow.leadingAnchor.constraint(equalTo: statusRow.leadingAnchor),
            hintRow.trailingAnchor.constraint(equalTo: statusRow.trailingAnchor),
            hintRow.bottomAnchor.constraint(equalTo: separator.topAnchor, constant: -8),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
            benchmarkButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 144),
            stressButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 124),
            rayTracingButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 134),
            modeControl.widthAnchor.constraint(greaterThanOrEqualToConstant: 378)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
