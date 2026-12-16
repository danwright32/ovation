import Foundation
import Testing
@testable import Ovation

extension InvoiceAmount {

    /// The price of an invoice a fixture priced. One with no price records a
    /// failure, so the case using it fails by name rather than paying a figure
    /// nobody priced. Kept in the test target, so app code still has to say what it
    /// does with an invoice that has no price; the pure suite reads `price` in
    /// `OvationTests/InvoiceFixtures.swift`, because that target cannot import this
    /// one's app module.
    var fixturePrice: Money {
        guard case .priced(let amount) = self else {
            Issue.record("the fixture's invoice has no price")
            return .zero
        }
        return amount
    }
}
