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
                        ToolStatusRow(tool: tool)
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
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tool Status")
                .font(.title2).bold()
            Text("MacMan requires external CLI tools. Install missing ones to enable each converter.")
                .foregroundStyle(.secondary)
                .font(.callout)
        }
        .padding()
    }
}

struct ToolStatusRow: View {
    let tool: ManagedTool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: tool.isAvailable ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(tool.isAvailable ? .green : .red)
                .font(.title2)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(tool.displayName).fontWeight(.semibold)

                if tool.isAvailable, case .found(let url) = tool.status {
                    Text(url.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Text("Not found")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("Install:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(tool.installNote)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            Spacer()
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}
