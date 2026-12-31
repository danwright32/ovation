import BackstageGoogle
import Foundation

struct FailedBeforePosting: Error {
    let cause: any Error
}

enum GmailAnswer: Sendable {
    case accepted(SentReceipt)
    case refused(why: String)
    case couldNotTell(why: String)

    static func sending(_ mail: OutgoingMail, called name: String,
                        through sender: any MailSender) async -> GmailAnswer {
        do {
            return .accepted(try await sender.send(mail))
        } catch let error as GmailSendError {
            return reading(error, called: name)
        } catch let failed as FailedBeforePosting {
            return reading(failed)
        } catch let error as MailSenderError {
            return .refused(why: error.localizedDescription)
        } catch {
            return couldNotTell("Gmail did not answer (\(SigningIn.reason(for: error).quotedWords))", called: name)
        }
    }

    private static let accessExpired = GmailAnswer.refused(why: "Gmail access has expired, so connect Gmail again.")

    private static func reading(_ failed: FailedBeforePosting) -> GmailAnswer {
        if case .authExpired? = failed.cause as? GmailAuthManager.AuthError { return accessExpired }
        return .refused(why: "\(OvationGmail.couldNotConnect(because: SigningIn.reason(for: failed.cause))).")
    }

    private static func reading(_ error: GmailSendError, called name: String) -> GmailAnswer {
        switch error {
        case .authExpired:
            return accessExpired
        case .tooLarge(let encoded, let limit):
            return .refused(why: "The invoice is too large for Gmail to send (\(encoded) bytes of \(limit)).")
        case .api(let detail):
            return .refused(why: "Gmail refused it: \(detail.quotedWords).")
        case .outcomeUnknown(nil, _):
            return couldNotTell("Gmail's answer could not be read", called: name)
        case .outcomeUnknown(let status?, let detail):
            let kind = (500..<600).contains(status) ? "a server error" : "an error"
            let words = detail.map { ": \($0.quotedWords)" } ?? ""
            return couldNotTell("Gmail answered with \(kind) (HTTP \(status)\(words))", called: name)
        }
    }

    private static func couldNotTell(_ happened: String, called name: String) -> GmailAnswer {
        .couldNotTell(why: "\(happened), so Ovation cannot tell whether \(name) went.")
    }
}
