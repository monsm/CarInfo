import Foundation

enum CommandOutcome {
    case confirmedSuccess
    case confirmedFailure
    case unconfirmed

    init(success: Bool, confirmed: Bool) {
        if !confirmed {
            self = .unconfirmed
        } else {
            self = success ? .confirmedSuccess : .confirmedFailure
        }
    }
}
