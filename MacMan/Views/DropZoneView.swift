import SwiftUI
import UniformTypeIdentifiers

struct DropZoneView: View {
    let acceptedExtensions: [String]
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
                    if let url = await Self.loadFileURL(from: provider), accepts(url) {
                        urls.append(url)
                    }
                }
                await MainActor.run { add(urls) }
            }
            return true
        }
        .onTapGesture { openFilePicker() }
    }

    // Resolve a dropped item to a file URL. A `public.file-url` representation is
    // usually delivered as `Data` (the URL's bytes), not as a `URL`/`NSURL`, so a
    // plain `as? URL` cast silently fails and the drop appears to do nothing.
    // Prefer `loadObject(ofClass:)`, which decodes the representation correctly,
    // and fall back to decoding the raw data ourselves.
    private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
        if provider.canLoadObject(ofClass: URL.self) {
            let url: URL? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    continuation.resume(returning: url)
                }
            }
            if let url { return url }
        }
        guard let item = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) else {
            return nil
        }
        switch item {
        case let url as URL: return url
        case let nsurl as NSURL: return nsurl as URL
        case let data as Data: return URL(dataRepresentation: data, relativeTo: nil)
        default: return nil
        }
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let utTypes = acceptedExtensions.compactMap { UTType(filenameExtension: $0) }
        if !utTypes.isEmpty { panel.allowedContentTypes = utTypes }
        if panel.runModal() == .OK {
            add(panel.urls.filter { accepts($0) })
        }
    }

    // Append only files not already in the list, preserving order.
    private func add(_ urls: [URL]) {
        let fresh = urls.filter { !droppedURLs.contains($0) }
        guard !fresh.isEmpty else { return }
        droppedURLs.append(contentsOf: fresh)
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
