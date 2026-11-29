import SwiftUI

/// The per-format tools from MacMan 0.x, kept under "Advanced tools".
enum AdvancedTool: String, CaseIterable, Identifiable {
    case chd = "CHD"
    case rvz = "RVZ / GCZ"
    case wbfs = "WBFS"
    case nkit = "NKit"
    case cso = "CSO / ZSO"
    case ecm = "ECM"
    case wiiu = "Wii U"
    case ps4 = "PS4 PKG"
    case switchNsz = "Switch NSZ"
    case patch = "Patch"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .chd: return "opticaldisc"
        case .rvz: return "gamecontroller"
        case .wbfs: return "externaldrive"
        case .nkit: return "shippingbox"
        case .cso: return "memorychip"
        case .ecm: return "square.stack.3d.down.right"
        case .wiiu: return "tv"
        case .ps4: return "shippingbox.and.arrow.backward"
        case .switchNsz: return "rectangle.on.rectangle"
        case .patch: return "bandage"
        }
    }
}

enum Destination: Hashable {
    case convert
    case check
    case organize
    case tool(AdvancedTool)
}

struct ContentView: View {
    @EnvironmentObject private var detector: ToolDetector
    @EnvironmentObject private var engine: ConvertEngine
    @EnvironmentObject private var router: AppRouter
    @AppStorage("sidebar.advancedExpanded") private var advancedExpanded = false

    var body: some View {
        NavigationSplitView {
            List(selection: $router.selection) {
                Label("Convert", systemImage: "arrow.left.arrow.right")
                    .badge(engine.items.count)
                    .tag(Destination.convert)
                Label("Check", systemImage: "checkmark.shield")
                    .tag(Destination.check)
                Label("Organize", systemImage: "square.grid.2x2")
                    .tag(Destination.organize)

                Section(isExpanded: $advancedExpanded) {
                    ForEach(AdvancedTool.allCases) { tool in
                        Label(tool.rawValue, systemImage: tool.icon)
                            .tag(Destination.tool(tool))
                    }
                } header: {
                    Text("Advanced tools")
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
        }
        .onAppear { detector.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            detector.refresh()
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch router.selection ?? .convert {
        case .convert:
            ConvertView()
        case .check:
            CheckView()
        case .organize:
            OrganizeView()
        case .tool(let tool):
            switch tool {
            case .chd: CHDConvertView(detector: detector)
            case .rvz: RVZConvertView(detector: detector)
            case .wbfs: WBFSConvertView(detector: detector)
            case .nkit: NKitConvertView(detector: detector)
            case .cso: CSOConvertView(detector: detector)
            case .ecm: EcmConvertView(detector: detector)
            case .wiiu: WiiUConvertView(detector: detector)
            case .ps4: PS4ConvertView(detector: detector)
            case .switchNsz: SwitchConvertView(detector: detector)
            case .patch: PatchView(detector: detector)
            }
        }
    }
}
