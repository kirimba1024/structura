import Assets
import PixelUI
import SwiftUI

package struct ResourceFactsCard: View {
    package let facts: [ResourceKnowledge.Fact]
    package init(facts: [ResourceKnowledge.Fact]) { self.facts = facts }
    package var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                ReferenceFactRow(fact.title) { Text(fact.text) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
