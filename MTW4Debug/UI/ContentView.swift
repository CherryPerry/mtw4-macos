import AppKit
import MTW4Core
import SwiftUI

struct ContentView: View {
    @StateObject private var session = DeviceSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            statusBanner
            propertyTable
            logPane
        }
        .padding(16)
        .frame(minWidth: 980, minHeight: 680)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Picker("Device", selection: $session.selectedAddress) {
                Text("Select device").tag(String?.none)
                ForEach(session.devices) { device in
                    Text(deviceLabel(device)).tag(Optional(device.address))
                }
            }
            .frame(maxWidth: 420)
            .disabled(session.isBusy)

            Button("Reload devices") {
                session.refreshDevices()
            }
            .disabled(session.isBusy)

            Spacer()

            Button("Connect") {
                Task { await session.connect() }
            }
            .disabled(session.isBusy || session.selectedAddress == nil || session.isConnected)

            Button("Refresh") {
                Task { await session.refresh() }
            }
            .disabled(session.isBusy || !session.isConnected)

            Button("Disconnect") {
                session.disconnect()
            }
            .disabled(!session.isConnected && !session.isBusy)
        }
    }

    private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.status)
                .font(.headline)
            if let errorText = session.errorText {
                Text(errorText)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else {
                Text("Pick a write value to send it immediately. Notifications update matching rows. One GET or SET runs at a time.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var propertyTable: some View {
        Table(session.rows) {
            TableColumn("Name", value: \.name)
            TableColumn("GET", value: \.command)
            TableColumn("Write") { row in
                if row.writeChoices.isEmpty {
                    Text("")
                } else {
                    Picker("Write", selection: writeSelection(for: row)) {
                        if row.selectedWriteID.isEmpty {
                            Text("—").tag("")
                        }
                        ForEach(row.writeChoices) { choice in
                            Text(choice.label).tag(choice.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(session.isBusy || !session.isConnected)
                }
            }
            .width(180)
            TableColumn("Value", value: \.value)
            TableColumn("Raw hex", value: \.rawHex)
        }
    }

    private var logPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Logs")
                    .font(.headline)
                Spacer()
                Text("\(session.log.count) line(s)")
                    .foregroundStyle(.secondary)
            }
            SelectableLogView(entries: session.log)
                .frame(minHeight: 220)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func deviceLabel(_ device: PairedBluetoothDevice) -> String {
        let connection = device.isConnected ? "connected" : "paired"
        return "\(device.name) (\(connection))"
    }

    private func writeSelection(for row: PropertyRow) -> Binding<String> {
        Binding(
            get: {
                session.rows.first(where: { $0.id == row.id })?.selectedWriteID ?? row.selectedWriteID
            },
            set: { newValue in
                guard !session.isBusy else { return }
                Task { await session.write(rowID: row.id, choiceID: newValue) }
            }
        )
    }
}

private struct SelectableLogView: NSViewRepresentable {
    var entries: [AppLogEntry]

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let rendered = Self.attributedLog(entries)
        let previous = context.coordinator.lastRendered
        guard previous != rendered.string else { return }

        let selected = textView.selectedRange()
        let wasAtEnd = selected.length == 0 && selected.location == (textView.string as NSString).length
        textView.textStorage?.setAttributedString(rendered)
        context.coordinator.lastRendered = rendered.string

        if wasAtEnd || previous.isEmpty {
            textView.scrollToEndOfDocument(nil)
        } else if selected.location + selected.length <= (rendered.string as NSString).length {
            textView.setSelectedRange(selected)
        }
    }

    private static func attributedLog(_ entries: [AppLogEntry]) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        let result = NSMutableAttributedString()
        for (index, entry) in entries.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: "\n"))
            }
            let color: NSColor = entry.kind == .error ? .systemRed : .textColor
            result.append(
                NSAttributedString(
                    string: entry.line,
                    attributes: [
                        .font: font,
                        .foregroundColor: color,
                        .paragraphStyle: paragraph
                    ]
                )
            )
        }
        return result
    }

    final class Coordinator {
        var lastRendered = ""
    }
}
