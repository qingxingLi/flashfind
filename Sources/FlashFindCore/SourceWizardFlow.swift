import Foundation

public enum SourceWizardPage: Int, CaseIterable, Sendable {

    case source = 1

    case connection = 2

    case scope = 3
}

public enum SourceWizardFlow {

    public static let stepCount = SourceWizardPage.allCases.count

    public static func subtitle(for page: SourceWizardPage) -> String {
        "第 \(page.rawValue) 步，共 \(stepCount) 步"
    }

    public static func enteringPage(isEditing: Bool, isConnected: Bool) -> SourceWizardPage {
        if isConnected { return .scope }
        return isEditing ? .connection : .source
    }

    public static func direction(from current: SourceWizardPage,
                                 to target: SourceWizardPage) -> Int {
        let delta = target.rawValue - current.rawValue
        return delta == 0 ? 0 : (delta > 0 ? 1 : -1)
    }

    public static func canGoBack(from page: SourceWizardPage, isEditing: Bool) -> Bool {
        guard !isEditing else { return false }
        return page == .connection
    }

    public static func page(afterDisconnectingFrom page: SourceWizardPage) -> SourceWizardPage {
        page == .scope ? .connection : page
    }

    public static func advancesByPickingOnly(_ page: SourceWizardPage) -> Bool {
        page == .source
    }
}

public struct SourceConnectionLabels: Equatable, Sendable {
    public let addressLabel: String
    public let addressPlaceholder: String
    public let portPlaceholder: String

    public static func forVendor(_ vendor: NASSourceConfig.Vendor) -> SourceConnectionLabels {
        switch vendor {
        case .openlist:

            return SourceConnectionLabels(addressLabel: "站点地址",
                                          addressPlaceholder: "https://openlist.example.com",
                                          portPlaceholder: "5244")
        case .webdav:

            return SourceConnectionLabels(addressLabel: "服务器地址",
                                          addressPlaceholder: "https://nas.example.com",
                                          portPlaceholder: "5005")
        case .smb:
            return SourceConnectionLabels(addressLabel: "服务器地址",
                                          addressPlaceholder: "192.0.2.96",
                                          portPlaceholder: "445")
        case .synology:
            return SourceConnectionLabels(addressLabel: "IP/域名",
                                          addressPlaceholder: "192.0.2.96",
                                          portPlaceholder: "5001")
        default:

            return SourceConnectionLabels(addressLabel: "IP/域名",
                                          addressPlaceholder: "192.0.2.96",
                                          portPlaceholder: "")
        }
    }
}
