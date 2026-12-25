import MicRouterCore

extension SplitSymbol {
    init(branch: MenuIndicator.Branch) {
        switch branch {
        case .left: self = .left
        case .right: self = .right
        case .custom: self = .custom
        }
    }
}
