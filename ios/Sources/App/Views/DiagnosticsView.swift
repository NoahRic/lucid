import SwiftUI
import UIKit

struct DiagnosticsView: View {
    @State private var events: [DiagnosticEvent] = []
    @State private var filterText: String = ""
    @State private var copiedFeedback: Bool = false

    private var filteredEvents: [DiagnosticEvent] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return events }
        return events.filter { ev in
            ev.event.lowercased().contains(q)
                || ev.category.lowercased().contains(q)
                || ev.status.lowercased().contains(q)
                || ev.details.values.contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        List {
            if filteredEvents.isEmpty {
                ContentUnavailableView(
                    "No Diagnostic Events",
                    systemImage: "waveform.path.ecg",
                    description: Text("Direct Lucid gRPC requests, wake polling, and closure filtering events appear here.")
                )
            } else {
                ForEach(filteredEvents) { ev in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(ev.category.uppercased())
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(badgeBackground(ev.status))
                                .foregroundStyle(badgeTint(ev.status))
                                .clipShape(Capsule())

                            Text(ev.event)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LucidTheme.inkPrimary)

                            Spacer()

                            if let ms = ev.durationMs {
                                Text("\(ms)ms")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(LucidTheme.inkMuted)
                            }
                        }

                        Text(shortTimestamp(ev.ts))
                            .font(.caption2.monospaced())
                            .foregroundStyle(LucidTheme.inkMuted)

                        if !ev.details.isEmpty {
                            let pairs = ev.details
                                .sorted(by: { $0.key < $1.key })
                                .map { "\($0.key)=\($0.value)" }
                                .joined(separator: " · ")
                            Text(pairs)
                                .font(.caption.monospaced())
                                .foregroundStyle(LucidTheme.inkSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .searchable(text: $filterText, prompt: "Filter RPCs, wake, chargePort…")
        .navigationTitle("Diagnostics Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    let text = LucidDiagnosticsLog.shared.exportJSONL()
                    UIPasteboard.general.string = text
                    copiedFeedback = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copiedFeedback = false
                    }
                } label: {
                    Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel("Copy JSONL Log")

                ShareLink(
                    item: LucidDiagnosticsLog.shared.exportJSONL(),
                    subject: Text("Lucid Gravity Diagnostics"),
                    message: Text("Redacted gRPC & telemetry diagnostics log")
                ) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share Log")

                Button(role: .destructive) {
                    LucidDiagnosticsLog.shared.clear()
                    reload()
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Clear Log")
            }
        }
        .refreshable {
            reload()
        }
        .onAppear {
            reload()
        }
    }

    private func reload() {
        events = LucidDiagnosticsLog.shared.readRecent(limit: 250)
    }

    private func badgeTint(_ status: String) -> Color {
        if status == "error" || status == "failed" { return LucidTheme.coral }
        if status == "retry" || status == "filtered" || status == "timeout" { return LucidTheme.amber }
        return LucidTheme.sage
    }

    private func badgeBackground(_ status: String) -> Color {
        if status == "error" || status == "failed" { return LucidTheme.coralSoft }
        if status == "retry" || status == "filtered" || status == "timeout" { return LucidTheme.amberSoft }
        return LucidTheme.sageSoft
    }

    private func shortTimestamp(_ iso: String) -> String {
        if let tIdx = iso.firstIndex(of: "T") {
            return String(iso[iso.index(after: tIdx)...]).replacingOccurrences(of: "Z", with: "")
        }
        return iso
    }
}
