import SwiftUI

struct FillsOrScrolls<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { room in
            ScrollView {
                NoShorterThan(room: room.size.height) { content }
            }
            .scrollBounceBehavior(.basedOnSize)
            .fadesWhereItRunsOn()
        }
    }
}

private struct NoShorterThan: Layout {
    let room: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let least = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: 0)) ?? .zero
        return CGSize(width: proposal.width ?? least.width, height: max(room, least.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
