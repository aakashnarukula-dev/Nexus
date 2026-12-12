import CoreGraphics

/// Where each terminal pane goes for a given pane count.
public enum GridLayout {
    public static let maxPanes = 6

    /// Fill three columns before stacking a second row, from left to right.
    public static func columns(for n: Int) -> [Int] {
        let n = min(max(n, 0), maxPanes)
        return (0..<min(n, 3)).map { $0 < n - 3 ? 2 : 1 }
    }

    /// Column-major slot for the newest pane at the resulting pane count.
    /// Panes 4, 5 and 6 go below the first, second and third top-row panes.
    public static func insertionIndex(for count: Int) -> Int {
        let n = min(max(count, 1), maxPanes)
        return n <= 3 ? n - 1 : 2 * (n - 3) - 1
    }

    /// Once all three columns exist, fill the leftmost empty lower slot in the current layout.
    public static func addingPane(to columns: [Int]) -> (index: Int, columns: [Int]) {
        if columns.count == 3, let column = columns.firstIndex(of: 1) {
            let index = columns.prefix(column + 1).reduce(0, +)
            var updated = columns
            updated[column] = 2
            return (index, updated)
        }
        let count = columns.reduce(0, +) + 1
        return (insertionIndex(for: count), Self.columns(for: count))
    }

    /// Equal-split frames in pane order (column-major, top pane first in each
    /// column). AppKit coordinates: origin bottom-left.
    public static func frames(count: Int, in rect: CGRect, gap: CGFloat) -> [CGRect] {
        frames(columns: columns(for: count), widths: nil, heights: nil, in: rect, gap: gap)
    }

    /// Frames using size fractions: `widths[c]` per column, `heights[c][r]` per row
    /// within column `c` (each list sums to 1). `nil` means equal split.
    public static func frames(columns cols: [Int], widths: [CGFloat]?, heights: [[CGFloat]]?,
                              in rect: CGRect, gap: CGFloat) -> [CGRect] {
        guard !cols.isEmpty else { return [] }
        let usableW = rect.width - gap * CGFloat(cols.count - 1)
        let w = widths ?? Array(repeating: 1 / CGFloat(cols.count), count: cols.count)
        var out: [CGRect] = []
        var x = rect.minX
        for (c, rows) in cols.enumerated() {
            let colW = (usableW * w[c]).rounded(.down)
            let colWidth = c == cols.count - 1 ? rect.maxX - x : colW
            let usableH = rect.height - gap * CGFloat(rows - 1)
            let h = heights?[c] ?? Array(repeating: 1 / CGFloat(rows), count: rows)
            var top = rect.maxY
            for r in 0..<rows {
                let rowH = r == rows - 1 ? top - rect.minY : (usableH * h[r]).rounded(.down)
                out.append(CGRect(x: x, y: top - rowH, width: colWidth, height: rowH))
                top -= rowH + gap
            }
            x += colWidth + gap
        }
        return out
    }

    /// `items` with the one at `from` taken out and put back at `to`; the ones between shift
    /// over by one place (dragging a pane onto another's place).
    public static func moving<T>(_ items: [T], from: Int, to: Int) -> [T] {
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return items }
        var out = items
        out.insert(out.remove(at: from), at: to)
        return out
    }

    /// Index of the frame containing `point`, if any.
    public static func slot(at point: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }

    public enum DropEdge { case center, above, below, swap }

    public struct PaneDrop: Equatable {
        public var order: [Int]
        public var columns: [Int]
    }

    /// A center drop can take over a stacked column. Edge drops stack around the target.
    /// Both fall back to swapping when there is no room. Indices refer to the original layout.
    public static func dropping(from: Int, onto target: Int, edge: DropEdge, columns: [Int]) -> PaneDrop {
        let count = columns.reduce(0, +)
        var swap = PaneDrop(order: Array(0..<count), columns: columns)
        guard swap.order.indices.contains(from), swap.order.indices.contains(target), from != target,
              columns.allSatisfy({ (1...2).contains($0) }) else { return swap }
        swap.order.swapAt(from, target)
        guard edge != .swap else { return swap }

        var start = 0
        var groups = columns.map { rows in
            defer { start += rows }
            return Array(start..<(start + rows))
        }
        guard let source = groups.firstIndex(where: { $0.contains(from) }),
              let destination = groups.firstIndex(where: { $0.contains(target) }) else { return swap }
        let targetGroup = groups[destination]
        groups[source].removeAll { $0 == from }

        if edge == .center {
            guard targetGroup.count == 2 else { return swap }
            let displaced = [target] + targetGroup.filter { $0 != target && $0 != from }
            groups[destination] = [from]
            for pane in displaced {
                // The closest column with space receives the displaced pane in its original row.
                let available = groups.indices.filter { $0 != destination && groups[$0].count < 2 }
                guard let neighbor = available.min(by: {
                    abs($0 - destination) < abs($1 - destination)
                }) else { return swap }
                if pane == targetGroup.first { groups[neighbor].insert(pane, at: 0) }
                else { groups[neighbor].append(pane) }
            }
        } else {
            guard groups[destination].count < 2,
                  let row = groups[destination].firstIndex(of: target) else { return swap }
            groups[destination].insert(from, at: row + (edge == .below ? 1 : 0))
        }

        groups.removeAll { $0.isEmpty }
        return PaneDrop(order: groups.flatMap { $0 }, columns: groups.map(\.count))
    }

    /// Moves divider `divider` (between item `divider` and `divider + 1`) by `delta` points,
    /// keeping both neighbours at least `min` points of `total`.
    public static func drag(fractions: [CGFloat], divider: Int, by delta: CGFloat,
                            total: CGFloat, min minSize: CGFloat) -> [CGFloat] {
        guard divider >= 0, divider + 1 < fractions.count, total > 0 else { return fractions }
        var f = fractions
        let a = f[divider] * total, b = f[divider + 1] * total
        let lo = Swift.min(0, minSize - a), hi = Swift.max(0, b - minSize)
        let d = Swift.min(Swift.max(delta, lo), hi)
        f[divider] = (a + d) / total
        f[divider + 1] = (b - d) / total
        return f
    }
}
