import SwiftUI

struct ToolStatusView: View {
    @ObservedObject var detector: ToolDetector

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(detector.tools) { tool in
                        ToolStatusRow(
                            tool: tool,
                            logs: detector.installLogs[tool.id] ?? [],
                            onInstall: { detector.install(toolID: tool.id) },
                            onUninstall: { detector.uninstall(toolID: tool.id) }
                        )
                    }
                }
                .padding()
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Refresh") { detector.refresh() }
            }
        }
        .onAppear { detector.refresh() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tool Status")
                .font(.title2).bold()
            Text("MacMan wraps open-source CLI tools. Install any missing tools below to enable each converter.")
                .foregroundStyle(.secondary)
                .font(.callout)
        }
        .padding()
    }
}

struct ToolStatusRow: View {
    let tool: ManagedTool
    let logs: [String]
    let onInstall: () -> Void
    var onUninstall: (() -> Void)? = nil

    @State private var showLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                statusIcon
                    .font(.title2)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 6) {
                    Text(tool.displayName).fontWeight(.semibold)
                    Text(tool.description)
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    if tool.isAvailable, case .found(let url) = tool.status {
                        Text(url.path)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .textSelection(.enabled)
                    }

                    if case .installFailed(let msg) = tool.status {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    installMethodDetail
                }

                Spacer(minLength: 12)
                actionButton
            }
            .padding()

            if showLog && !logs.isEmpty {
                Divider()
                installLogView
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(borderColor, lineWidth: 1))
    }

    // MARK: - Sub-views

    @ViewBuilder
    private var installMethodDetail: some View {
        if !tool.isAvailable {
            switch tool.installMethod {
            case .brew(let formula):
                installBadge(icon: "🍺", text: "brew install \(formula)", color: .orange)

            case .buildFromSource(let deps, _, _):
                VStack(alignment: .leading, spacing: 4) {
                    installBadge(icon: "🔨", text: "Builds from source automatically", color: .purple)
                    if !deps.isEmpty {
                        Text("Requires: \(deps.joined(separator: ", ")) (installed via Homebrew)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

            case .downloadApp(_, let hint):
                installBadge(icon: "ℹ️", text: hint, color: .blue)

            case .downloadJar(_, let jarName):
                installBadge(icon: "☕️", text: "Downloads \(jarName) from GitHub (requires Java)", color: .indigo)

            case .downloadZip(_, let binaryName):
                VStack(alignment: .leading, spacing: 4) {
                    installBadge(icon: "⬇️", text: "Downloads \(binaryName) from GitHub (~30 MB)", color: .teal)
                    if PkgTool.isAppleSilicon && !PkgTool.rosettaInstalled() {
                        Text("Intel-only binary — needs Rosetta 2: softwareupdate --install-rosetta")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                }

            case .downloadBinary(_, let binaryName):
                VStack(alignment: .leading, spacing: 4) {
                    installBadge(icon: "⬇️", text: "Downloads \(binaryName) from GitHub (~10 MB)", color: .teal)
                    if !NszTool.isAppleSilicon {
                        Text("Apple Silicon only — there is no Intel build of this tool.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

            case .bundled:
                installBadge(icon: "📦", text: "Bundled with MacMan", color: .green)

            case .notAvailableOnMac:
                installBadge(icon: "⚠️", text: "No Mac build available for this tool", color: .red)
            }
        }
    }

    private func installBadge(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(icon)
            Text(text)
                .font(.caption)
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var actionButton: some View {
        switch tool.status {
        case .found:
            VStack(spacing: 6) {
                Label("Installed", systemImage: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.green)
                switch tool.installMethod {
                case .brew, .buildFromSource, .downloadJar, .downloadZip, .downloadBinary:
                    Button("Uninstall") {
                        withAnimation { showLog = true }
                        onUninstall?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.red)
                default:
                    EmptyView()
                }
            }

        case .installing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Button(showLog ? "Hide Log" : "Show Log") {
                    withAnimation { showLog.toggle() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .missing, .installFailed:
            switch tool.installMethod {
            case .brew:
                Button { withAnimation { showLog = true }; onInstall() } label: {
                    Label("Install", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

            case .buildFromSource:
                Button { withAnimation { showLog = true }; onInstall() } label: {
                    Label("Build & Install", systemImage: "hammer.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .controlSize(.regular)

            case .downloadJar:
                Button { withAnimation { showLog = true }; onInstall() } label: {
                    Label("Download JAR", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .controlSize(.regular)

            case .downloadZip:
                Button { withAnimation { showLog = true }; onInstall() } label: {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .controlSize(.regular)

            case .downloadBinary:
                Button { withAnimation { showLog = true }; onInstall() } label: {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .controlSize(.regular)
                .disabled(!NszTool.isAppleSilicon)

            case .downloadApp(let url, _):
                Button {
                    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                } label: {
                    Label("Get Dolphin", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.regular)

            case .bundled:
                Label("Bundled", systemImage: "shippingbox.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            case .notAvailableOnMac:
                Text("Not available")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var installLogView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(logs.enumerated()), id: \.offset) { i, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(line.hasPrefix("✗") || line.hasPrefix("Failed") ? .red : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(i)
                    }
                }
                .padding(8)
            }
            .frame(height: 140)
            .onChange(of: logs.count) { _, count in
                if count > 0 { proxy.scrollTo(count - 1) }
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch tool.status {
        case .found:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .missing:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        case .installing:
            Image(systemName: "arrow.down.circle").foregroundStyle(Color.accentColor)
        case .installFailed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        }
    }

    private var borderColor: Color {
        switch tool.status {
        case .found: return .green.opacity(0.25)
        case .installing: return .accentColor.opacity(0.3)
        case .installFailed: return .orange.opacity(0.3)
        case .missing: return .clear
        }
    }
}
