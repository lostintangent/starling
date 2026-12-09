/// A cell's place, counted in columns from the left and rows from the top, from zero.
public struct Point: Hashable, Sendable {
    public var column: Int
    public var row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }

    public static let zero = Point(column: 0, row: 0)
}

/// A size in cells.
public struct Size: Hashable, Sendable {
    public var columns: Int
    public var rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }

    public static let zero = Size(columns: 0, rows: 0)
}

/// A rectangle of cells.
public struct Rect: Hashable, Sendable {
    public var origin: Point
    public var size: Size

    public init(origin: Point, size: Size) {
        self.origin = origin
        self.size = size
    }

    public init(column: Int, row: Int, columns: Int, rows: Int) {
        self.init(origin: Point(column: column, row: row), size: Size(columns: columns, rows: rows))
    }

    public var minColumn: Int { origin.column }
    public var minRow: Int { origin.row }
    /// The column just past the rectangle's right edge.
    public var maxColumn: Int { origin.column + size.columns }
    /// The row just past the rectangle's bottom edge.
    public var maxRow: Int { origin.row + size.rows }
    public var isEmpty: Bool { size.columns <= 0 || size.rows <= 0 }

    public func contains(_ point: Point) -> Bool {
        point.column >= minColumn && point.column < maxColumn && point.row >= minRow && point.row < maxRow
    }

    /// The cells both rectangles cover, which is empty when they don't meet.
    public func intersection(_ other: Rect) -> Rect {
        let column = max(minColumn, other.minColumn), row = max(minRow, other.minRow)
        return Rect(column: column, row: row,
                    columns: max(0, min(maxColumn, other.maxColumn) - column),
                    rows: max(0, min(maxRow, other.maxRow) - row))
    }

    /// The smallest rectangle that covers both.
    func union(_ other: Rect) -> Rect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        let column = min(minColumn, other.minColumn), row = min(minRow, other.minRow)
        return Rect(column: column, row: row, columns: max(maxColumn, other.maxColumn) - column,
                    rows: max(maxRow, other.maxRow) - row)
    }
}
