import SwiftUI
import UniformTypeIdentifiers

struct DropZoneView: View {
    let acceptedExtensions: [String]
    let onDrop: ([URL]) -> Void
    @Binding var droppedURLs: [URL]

    @State private var isTargeted = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isTargeted ? Color.accentColor : Color.secondary.opacity(0.4),
                    style: StrokeStyle(lineWidth: 2, dash: [8])
                )
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isTargeted ? Color.accentColor.opacity(0.06) : Color.clear)
                )

            if droppedURLs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("Drop files here")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(acceptedExtensions.map { ".\($0)" }.joined(separator: "  "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(droppedURLs, id: \.self) { url in
                            FileRowView(url: url) {
                                droppedURLs.removeAll { $0 == url }
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
        .frame(minHeight: 160)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            Task {
                var urls: [URL] = []
                for provider in providers {
                    if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                        if accepts(url) { urls.append(url) }
                    }
                }
                await MainActor.run {
                    droppedURLs.append(contentsOf: urls)
                    if !urls.isEmpty { onDrop(urls) }
                }
            }
            return true
        }
        .onTapGesture { openFilePicker() }
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let utTypes = acceptedExtensions.compactMap { UTType(filenameExtension: $0) }
        if !utTypes.isEmpty { panel.allowedContentTypes = utTypes }
        if panel.runModal() == .OK {
            let filtered = panel.urls.filter { accepts($0) }
            droppedURLs.append(contentsOf: filtered)
            if !filtered.isEmpty { onDrop(filtered) }
        }
    }

    // An empty acceptedExtensions list means "accept any file".
    private func accepts(_ url: URL) -> Bool {
        guard !acceptedExtensions.isEmpty else { return true }
        return acceptedExtensions.contains(url.pathExtension.lowercased())
    }
}

struct FileRowView: View {
    let url: URL
    let onRemove: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "doc")
                .foregroundStyle(.secondary)
            Text(url.lastPathComponent)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }
}
