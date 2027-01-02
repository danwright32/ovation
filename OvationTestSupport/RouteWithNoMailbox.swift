import BackstageGoogle
#if HOSTED_TESTS
@testable import Ovation
#endif

extension SendingRoute {
    init(sender: any MailSender, ready: @escaping @Sendable @MainActor () async -> SenderUnavailable?) {
        self.init(sender: sender, ready: ready, mailbox: { .doesNotReachGmail })
    }
}
