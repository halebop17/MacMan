import Foundation
import Combine

enum ToolStatus {
    case found(URL)
    case missing
}

struct ManagedTool: Identifiable {
    let id: String
    let displayName: String
    let brewFormula: String?
    let installNote: String
    var status: ToolStatus = .missing

    var isAvailable: Bool {
        if case .found = status { return true }
        return false
    }

    var executableURL: URL? {
        if case .found(let url) = status { return url }
        return nil
    }
}

@MainActor
final class ToolDetector: ObservableObject {
    @Published private(set) var tools: [ManagedTool] = ToolDetector.makeDefaultTools()

    func refresh() {
        tools = tools.map { tool in
            var t = tool
            t.status = detect(tool: t)
            return t
        }
    }

    func tool(id: String) -> ManagedTool? {
        tools.first { $0.id == id }
    }

    private func detect(tool: ManagedTool) -> ToolStatus {
        let hints: [String]
        switch tool.id {
        case "dolphin-tool":
            hints = [
                "/Applications/Dolphin.app/Contents/MacOS/DolphinTool",
                "\(NSHomeDirectory())/Applications/Dolphin.app/Contents/MacOS/DolphinTool",
            ]
        default:
            hints = []
        }

        if let url = ToolRunner.resolveExecutable(name: tool.id, hints: hints) {
            return .found(url)
        }
        return .missing
    }

    private static func makeDefaultTools() -> [ManagedTool] {
        [
            ManagedTool(
                id: "chdman",
                displayName: "chdman",
                brewFormula: "rom-tools",
                installNote: "brew install rom-tools"
            ),
            ManagedTool(
                id: "dolphin-tool",
                displayName: "DolphinTool",
                brewFormula: nil,
                installNote: "Install Dolphin.app from dolphin-emu.org"
            ),
            ManagedTool(
                id: "maxcso",
                displayName: "maxcso",
                brewFormula: nil,
                installNote: "Build from github.com/unknownbrackets/maxcso"
            ),
            ManagedTool(
                id: "xdelta3",
                displayName: "xdelta3",
                brewFormula: "xdelta",
                installNote: "brew install xdelta"
            ),
            ManagedTool(
                id: "ecm",
                displayName: "ecm / unecm",
                brewFormula: "ecm",
                installNote: "brew install ecm"
            ),
        ]
    }
}
