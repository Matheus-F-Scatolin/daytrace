import Foundation

/// What saving a key does once the provider has been asked about it: Settings asks first and
/// writes second, so a mistyped key never replaces one that works.
public enum KeyCheck: Sendable, Equatable {
    /// The provider knows the key: save it.
    case accepted
    /// The provider said no: save nothing, and say why under the field.
    case refused(AccountCaption)
    /// Nobody answered: save nothing yet, say so, and offer Save anyway.
    case unreachable(AccountCaption)

    public init(_ verification: AccountVerification) {
        switch verification.verdict {
        case .accepted:
            self = .accepted
        case .rejected:
            self = .refused(AccountCaption(
                L10n.format(
                    "%@ refused this key. Check you pasted the whole thing, and that its project has billing enabled.",
                    verification.provider.shortName),
                .attention))
        case .unreachable:
            self = .unreachable(AccountCaption(L10n.string("Couldn't reach Google. Nothing was saved."), .attention))
        }
    }
}

public extension KeyVerdict {
    /// What a models-list answer says about the key. Google answers a mistyped key with 400, not
    /// 401, and the request carries nothing else that could be wrong; 429 is still a key it knows.
    static func answer(status code: Int) -> KeyVerdict {
        switch code {
        case 200, 429: .accepted
        case 400, 401, 403: .rejected("HTTP \(code): the provider refused this key")
        default: .unreachable("HTTP \(code)")
        }
    }
}
