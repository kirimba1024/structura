import SwiftUI

package struct ListPage: Equatable {
    package let index: Int
    package let total: Int
    package let size: Int

    package init(index: Int, total: Int, size: Int) {
        self.total = max(0, total)
        self.size = max(1, size)
        let last = total > 0 ? (total - 1) / self.size : 0
        self.index = min(max(0, index), last)
    }

    package var count: Int { total > 0 ? (total - 1) / size + 1 : 1 }
    package var rows: Range<Int> {
        let start = index * size
        return start..<(start + min(size, total - start))
    }
}

package struct ListPageControls: View {
    let page: ListPage
    let subject: String
    let show: (Int) -> Void

    package init(_ page: ListPage, subject: String = "", show: @escaping (Int) -> Void) {
        self.page = page
        self.subject = subject
        self.show = show
    }

    package var body: some View {
        if page.count > 1 {
            let name = subject.isEmpty ? "page" : subject + " page"
            HStack(spacing: Appearance.grid) {
                IconActionButton(
                    CommandIcon.chevronLeft.symbol, title: "Previous " + name, detail: "Show the previous page.",
                    disabledReason: page.index == 0 ? "This is the first page." : nil
                ) { show(page.index - 1) }
                Text("\(page.index + 1) / \(page.count)").font(Appearance.note).monospacedDigit()
                    .accessibilityLabel("Page \(page.index + 1) of \(page.count)")
                IconActionButton(
                    CommandIcon.chevronRight.symbol, title: "Next " + name, detail: "Show the next page.",
                    disabledReason: page.index + 1 == page.count ? "This is the last page." : nil
                ) { show(page.index + 1) }
            }
        }
    }
}

package struct PagedRows<Row: View>: View {
    let count: Int
    let pageSize: Int
    let subject: String
    let row: (Int) -> Row
    @State private var index = 0

    package init(count: Int, pageSize: Int, subject: String, @ViewBuilder row: @escaping (Int) -> Row) {
        self.count = count
        self.pageSize = pageSize
        self.subject = subject
        self.row = row
    }

    package var body: some View {
        let page = ListPage(index: index, total: count, size: pageSize)
        VStack(alignment: .leading, spacing: Appearance.grid) {
            ForEach(page.rows, id: \.self, content: row)
            ListPageControls(page, subject: subject) { index = $0 }
        }
        .onChange(of: page.index) { _, value in index = value }
    }
}
