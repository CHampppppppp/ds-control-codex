import Foundation

/// One page of a list: which items, and where they sit in the whole.
package struct PickPage<Item> {
    package var items: [Item]
    package var total: Int
    /// The page asked for (at least 1), and how many pages there are (at least 1).
    package var page: Int
    package var pages: Int
    /// Index of the first item on the page.
    package var start: Int
    /// Asked for a page past the last one of a non-empty list.
    package var outOfRange: Bool

    package init(_ all: [Item], page: Int, size: Int) {
        total = all.count
        pages = max(1, (total + size - 1) / size)
        self.page = max(1, page)
        start = (self.page - 1) * size
        outOfRange = total > 0 && self.page > pages
        items = (!outOfRange && start < total) ? Array(all[start..<min(total, start + size)]) : []
    }

    package var hasNext: Bool { page < pages }
}
