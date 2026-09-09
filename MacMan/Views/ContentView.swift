import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case chd = "CHD"
    case rvz = "RVZ / GCZ"
    case nkit = "NKit"
    case wbfs = "WBFS / ISO"
    case wiiu = "Wii U"
    case cso = "CSO / ZSO"
    case ecm = "ECM"
    case ps4 = "PS4 PKG"
    case switchNsz = "Switch NSZ"
    case patch = "Patch ROM"
    case verify = "Verify ROM"
    case toolStatus = "Tool Status"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .chd: return "opticaldisc"
        case .rvz: return "gamecontroller"
        case .nkit: return "shippingbox"
        case .wbfs: return "externaldrive"
        case .wiiu: return "tv"
        case .cso: return "memorychip"
        case .ecm: return "square.stack.3d.down.right"
        case .ps4: return "playstation.logo"
        case .switchNsz: return "n.square"
        case .patch: return "bandage"
        case .verify: return "checkmark.seal"
        case .toolStatus: return "wrench.and.screwdriver"
        }
    }

    var subtitle: String {
        switch self {
        case .chd: return "PS1 · PS2 · Dreamcast · Saturn"
        case .rvz: return "GameCube · Wii (Dolphin)"
        case .nkit: return "GameCube · Wii preservation"
        case .wbfs: return "Wii ISO ↔ WBFS · split for FAT32"
        case .wiiu: return "WUD · WUX · Extract · Decrypt"
        case .cso: return "PSP"
        case .ecm: return "PS1 BIN compression"
        case .ps4: return "GP4 ↔ PKG (fake PKG)"
        case .switchNsz: return "NSP ↔ NSZ · XCI ↔ XCZ"
        case .patch: return "IPS · BPS · XDelta"
        case .verify: return "Hash · No-Intro · Redump"
        case .toolStatus: return "Check installed tools"
        }
    }
}

struct ContentView: View {
    @StateObject private var detector = ToolDetector()
    @State private var selection: SidebarItem = .chd

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                SidebarRow(item: item, detector: detector)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            switch selection {
            case .chd:
                CHDConvertView(detector: detector)
            case .rvz:
                RVZConvertView(detector: detector)
            case .nkit:
                NKitConvertView(detector: detector)
            case .wbfs:
                WBFSConvertView(detector: detector)
            case .wiiu:
                WiiUConvertView(detector: detector)
            case .cso:
                CSOConvertView(detector: detector)
            case .ecm:
                EcmConvertView(detector: detector)
            case .ps4:
                PS4ConvertView(detector: detector)
            case .switchNsz:
                SwitchConvertView(detector: detector)
            case .patch:
                PatchView(detector: detector)
            case .verify:
                VerifyView()
            case .toolStatus:
                ToolStatusView(detector: detector)
            }
        }
        .onAppear { detector.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            detector.refresh()
        }
    }
}

struct SidebarRow: View {
    let item: SidebarItem
    @ObservedObject var detector: ToolDetector

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.rawValue).fontWeight(.medium)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: item.icon)
                .foregroundStyle(iconColor)
        }
        .padding(.vertical, 2)
    }

    private var iconColor: Color {
        switch item {
        case .toolStatus: return .secondary
        default: return .accentColor
        }
    }
}
