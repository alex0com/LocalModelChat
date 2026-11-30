import GueeeCore
import GueeeMarkdown
import GueeeTranscript
import SwiftUI
import UIKit

/// Small transcript rows built in SwiftUI and hosted in collection view cells.
@MainActor
enum TranscriptRowViews {
    @ViewBuilder
    static func view(for row: TranscriptRow, host: TranscriptViewController) -> some View {
        let maxWidth = host.theme.maxContentWidth
        Group {
            switch row.kind {
            case .assistantHeader(let header):
                AssistantHeaderRow(header: header)
            case .promptProgress(let progress):
                PromptProgressRow(progress: progress)
            case .notice(let notice):
                NoticeRow(notice: notice, messageID: row.messageID, host: host)
            case .footer(let footer):
                FooterRow(footer: footer, messageID: row.messageID, host: host)
            case .toolCall(let call):
                ToolCallRow(content: call, rowID: row.id, host: host)
            case .markdown(let content):
                if case .table(let table) = content.row.items.first?.block {
                    TableRow(table: table, host: host)
                }
            case .user, .thinking:
                EmptyView()
            }
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

private struct AssistantHeaderRow: View {
    let header: AssistantHeader

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkle")
                .foregroundStyle(.tint)
            Text(header.modelName ?? "Assistant")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if header.isStreaming {
                ProgressView().controlSize(.mini)
            }
            Spacer()
        }
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct PromptProgressRow: View {
    let progress: PromptProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(progress.processed), total: Double(max(progress.total, 1)))
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var label: String {
        var text = "Reading prompt \(MetricsFormatter.compactTokens(progress.processed)) / \(MetricsFormatter.compactTokens(progress.total))"
        if progress.cached > 0 { text += " (\(MetricsFormatter.compactTokens(progress.cached)) cached)" }
        if progress.elapsedMs > 500, progress.processed > progress.cached {
            let speed = Double(progress.processed - progress.cached) / (progress.elapsedMs / 1000)
            text += " · \(MetricsFormatter.speed(speed))"
        }
        return text
    }
}

private struct NoticeRow: View {
    let notice: NoticeContent
    let messageID: UUID
    let host: TranscriptViewController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(notice.style == .stopped ? stoppedText : notice.text, systemImage: icon)
                .font(.subheadline)
                .foregroundStyle(notice.style == .error ? .red : .secondary)
            if let suggestion = notice.suggestion {
                Text(suggestion).font(.footnote).foregroundStyle(.secondary)
            }
            if notice.style != .info, isLast {
                HStack(spacing: 10) {
                    Button("Retry", systemImage: "arrow.clockwise") { host.controller.retry() }
                    if notice.style == .stopped, host.controller.transcript.options.enableContinue {
                        Button("Continue", systemImage: "text.append") { host.controller.continueMessage(messageID) }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(host.controller.isGenerating)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.vertical, 4)
    }

    private var isLast: Bool { host.controller.path.last?.id == messageID }

    private var stoppedText: String {
        "Stopped. The reply may be incomplete."
    }

    private var icon: String {
        switch notice.style {
        case .stopped: "stop.circle"
        case .error: "exclamationmark.triangle"
        case .info: "info.circle"
        }
    }

    private var background: Color {
        switch notice.style {
        case .error: .red.opacity(0.1)
        case .stopped: .orange.opacity(0.1)
        case .info: Color(.secondarySystemBackground)
        }
    }
}

/// Speed line and reply actions under an answer.
private struct FooterRow: View {
    let footer: FooterContent
    let messageID: UUID
    let host: TranscriptViewController
    @State private var expanded = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !footer.isStreaming {
                HStack(spacing: 2) {
                    iconButton(copied ? "checkmark" : "doc.on.doc", label: "Copy") {
                        UIPasteboard.general.string = host.controller.copyText(of: messageID, includeReasoning: false)
                        Haptics.success()
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    }
                    .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    iconButton("arrow.clockwise", label: "Regenerate") { host.controller.regenerate(messageID) }
                        .disabled(host.controller.isGenerating)
                    if footer.canContinue, host.controller.path.last?.id == messageID {
                        iconButton("text.append", label: "Continue") { host.controller.continueMessage(messageID) }
                            .disabled(host.controller.isGenerating)
                    }
                    iconButton("square.and.arrow.up", label: "Share") {
                        host.presentation.shareText = host.controller.copyText(of: messageID, includeReasoning: false)
                    }
                    if footer.branch.hasSiblings {
                        Spacer().frame(width: 8)
                        BranchControl(branch: footer.branch) { offset in
                            host.controller.switchBranch(from: messageID, offset: offset)
                        }
                        .disabled(host.controller.isGenerating)
                    }
                    Spacer()
                }
            }
            if let metrics = footer.metrics {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MetricsText.summary(metrics, streaming: footer.isStreaming))
                        if expanded {
                            ForEach(MetricsText.details(metrics), id: \.self) { line in
                                Text(line)
                            }
                        }
                    }
                    .font(Font(host.theme.metricsFont).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Shows less" : "Shows reading and generation details")
            }
        }
        .padding(.bottom, 10)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote)
                .frame(width: 34, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
        .hoverEffect(.highlight)
    }
}

/// ‹ 2/3 › between versions of a message.
struct BranchControl: View {
    let branch: BranchInfo
    let onSwitch: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { onSwitch(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 28, height: 30).contentShape(Rectangle())
            }
            .disabled(branch.index == 0)
            .accessibilityLabel("Previous version")
            Text(branch.label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button { onSwitch(1) } label: {
                Image(systemName: "chevron.right").frame(width: 28, height: 30).contentShape(Rectangle())
            }
            .disabled(branch.index >= branch.count - 1)
            .accessibilityLabel("Next version")
        }
        .buttonStyle(.plain)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Version \(branch.index + 1) of \(branch.count)")
    }
}

/// One tool call: name, status, permission buttons, arguments and result.
private struct ToolCallRow: View {
    let content: ToolCallContent
    let rowID: String
    let host: TranscriptViewController

    var body: some View {
        let call = content.call
        let expanded = host.isToolExpanded(rowID)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                host.toggleTool(rowID)
            } label: {
                HStack(spacing: 8) {
                    statusIcon(call.status)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(call.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let source = call.sourceLabel {
                            Text(source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    if let ms = call.durationMs {
                        Text(MetricsFormatter.duration(ms: ms)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if call.status == .running {
                if let fraction = call.progress {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                }
                if let message = call.progressMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }

            if call.status == .awaitingPermission {
                PermissionButtons(callID: call.id, workspace: host.workspace)
            }

            if expanded {
                Text("Arguments").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(call.prettyArguments)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let result = content.result {
                    Text(result.isError ? "Error" : "Result")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(result.isError ? .red : .secondary)
                    Text(String(result.textForModel.prefix(4000)))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(result.images.enumerated()), id: \.offset) { _, image in
                        if let uiImage = UIImage(data: image.data) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 240)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                if let error = call.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func statusIcon(_ status: ToolCallStatus) -> some View {
        switch status {
        case .pending: Image(systemName: "wrench.and.screwdriver").foregroundStyle(.secondary)
        case .awaitingPermission: Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        case .running: Image(systemName: "gearshape.2").foregroundStyle(.tint).symbolEffect(.rotate)
        case .completed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .denied: Image(systemName: "hand.raised.slash").foregroundStyle(.secondary)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        }
    }
}

/// Allow Once · Always Allow This Tool · Always Allow This Server · Deny.
private struct PermissionButtons: View {
    let callID: String
    let workspace: WorkspaceModel

    var body: some View {
        let request = workspace.pendingPermissions[callID]
        VStack(alignment: .leading, spacing: 8) {
            if let request {
                Text(request.tool.sourceKind == .serverTools
                     ? "Run \(request.tool.name) on the server's machine?"
                     : "Allow \(request.tool.sourceName) to run \(request.tool.name)?")
                    .font(.subheadline)
            }
            ViewThatFits(in: .horizontal) {
                HStack { buttons }
                VStack(alignment: .leading) { buttons }
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Allow Once") { workspace.resolvePermission(callID: callID, decision: .allowOnce) }
            .buttonStyle(.borderedProminent)
        Menu("Always Allow") {
            Button("Always Allow This Tool") { workspace.resolvePermission(callID: callID, decision: .alwaysTool) }
            Button("Always Allow This Server") { workspace.resolvePermission(callID: callID, decision: .alwaysServer) }
        }
        .buttonStyle(.bordered)
        Button("Deny", role: .destructive) { workspace.resolvePermission(callID: callID, decision: .deny) }
            .buttonStyle(.bordered)
    }
}

/// A Markdown table that scrolls horizontally.
private struct TableRow: View {
    let table: MDTable
    let host: TranscriptViewController

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(0..<table.columnCount, id: \.self) { column in
                        cell(column < table.header.count ? table.header[column] : [], column: column, bold: true)
                            .background(Color(.tertiarySystemFill))
                    }
                }
                ForEach(table.rows.indices, id: \.self) { rowIndex in
                    GridRow {
                        ForEach(0..<table.columnCount, id: \.self) { column in
                            let cells = table.rows[rowIndex]
                            cell(column < cells.count ? cells[column] : [], column: column, bold: false)
                        }
                    }
                    Divider()
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(.separator), lineWidth: 0.5))
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Copy Table", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = table.plainText
                Haptics.success()
            }
        }
    }

    private func cell(_ inlines: [MDInline], column: Int, bold: Bool) -> some View {
        let base = bold ? FontVariants.font(host.theme.bodyFont, bold: true, italic: false) : host.theme.bodyFont
        let rendered = host.renderer.renderInlines(inlines, font: base.withSize(base.pointSize * 0.94), color: TranscriptColors.text)
        let attributed = (try? AttributedString(rendered, including: \.uiKit)) ?? AttributedString(inlines.plainText)
        return Text(attributed)
            .frame(minWidth: 60, maxWidth: 320, alignment: alignment(column))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
    }

    private func alignment(_ column: Int) -> Alignment {
        guard column < table.alignments.count else { return .leading }
        switch table.alignments[column] {
        case .center: return .center
        case .right: return .trailing
        default: return .leading
        }
    }
}

/// Speed and token lines for the footer.
enum MetricsText {
    static func summary(_ metrics: GenerationMetrics, streaming: Bool) -> String {
        var parts: [String] = []
        if let speed = metrics.generationSpeed?.value { parts.append(MetricsFormatter.speed(speed)) }
        parts.append("\(MetricsFormatter.tokens(metrics.generatedTokens)) tok")
        if !streaming, let total = metrics.totalMs { parts.append(MetricsFormatter.duration(ms: total)) }
        if let agentic = metrics.agentic, agentic.toolCalls > 0 {
            parts.append("\(agentic.toolCalls) tool call\(agentic.toolCalls == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    static func details(_ metrics: GenerationMetrics) -> [String] {
        var lines: [String] = []
        var reading = "Reading:"
        if let prompt = metrics.promptTokens { reading += " \(MetricsFormatter.tokens(prompt)) tok" }
        if let cached = metrics.cachedTokens, cached > 0 { reading += " (\(MetricsFormatter.tokens(cached)) cached)" }
        if let speed = metrics.promptSpeed { reading += " · \(speed.isEstimate ? "≈" : "")\(MetricsFormatter.speed(speed.value))" }
        if let ttft = metrics.ttftMs { reading += " · first token \(MetricsFormatter.duration(ms: ttft))" }
        lines.append(reading)
        var generation = "Generation: \(MetricsFormatter.tokens(metrics.generatedTokens)) tok"
        if let speed = metrics.generationSpeed { generation += " · \(MetricsFormatter.speed(speed.value))" }
        if let average = metrics.averageSpeed { generation += " · avg \(MetricsFormatter.speed(average))" }
        if let thinking = metrics.thinkingMs { generation += " · thinking \(MetricsFormatter.duration(ms: thinking))" }
        lines.append(generation)
        if let agentic = metrics.agentic, agentic.turns > 0 {
            lines.append("Agent: \(agentic.turns) turns · \(agentic.toolCalls) tool calls · tools \(MetricsFormatter.duration(ms: agentic.toolMs))")
        }
        return lines
    }
}
