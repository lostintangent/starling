/// What a parent offers a child: a number of columns and rows, where nil asks for the size the child would like.
public struct ProposedViewSize: Hashable, Sendable {
    public var columns: Int?
    public var rows: Int?

    public init(columns: Int?, rows: Int?) {
        self.columns = columns
        self.rows = rows
    }

    public init(_ size: Size) {
        self.init(columns: size.columns, rows: size.rows)
    }

    /// The size a child would like.
    public static let ideal = ProposedViewSize(columns: nil, rows: nil)

    subscript(axis: Axis) -> Int? {
        get { axis == .horizontal ? columns : rows }
        set { if axis == .horizontal { columns = newValue } else { rows = newValue } }
    }
}

/// A direction of layout: across in columns, or down in rows.
public enum Axis: Hashable, Sendable {
    case horizontal, vertical
}

extension Size {
    subscript(axis: Axis) -> Int {
        get { axis == .horizontal ? columns : rows }
        set { if axis == .horizontal { columns = newValue } else { rows = newValue } }
    }

    init(_ axis: Axis, along: Int, across: Int) {
        self = axis == .horizontal ? Size(columns: along, rows: across) : Size(columns: across, rows: along)
    }
}

/// Where a view sits in the space it's given, along one axis or both.
public struct Alignment: Hashable, Sendable {
    public var horizontal: HorizontalAlignment
    public var vertical: VerticalAlignment

    public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    public static let topLeading = Alignment(horizontal: .leading, vertical: .top)
    public static let top = Alignment(horizontal: .center, vertical: .top)
    public static let topTrailing = Alignment(horizontal: .trailing, vertical: .top)
    public static let leading = Alignment(horizontal: .leading, vertical: .center)
    public static let center = Alignment(horizontal: .center, vertical: .center)
    public static let trailing = Alignment(horizontal: .trailing, vertical: .center)
    public static let bottomLeading = Alignment(horizontal: .leading, vertical: .bottom)
    public static let bottom = Alignment(horizontal: .center, vertical: .bottom)
    public static let bottomTrailing = Alignment(horizontal: .trailing, vertical: .bottom)

    /// The offset that places `size` within `bounds`.
    func origin(of size: Size, in bounds: Rect) -> Point {
        Point(column: bounds.minColumn + horizontal.offset(of: size.columns, in: bounds.size.columns),
              row: bounds.minRow + vertical.offset(of: size.rows, in: bounds.size.rows))
    }
}

public enum HorizontalAlignment: Hashable, Sendable {
    case leading, center, trailing

    func offset(of length: Int, in space: Int) -> Int {
        switch self {
        case .leading: 0
        case .center: max(0, space - length) / 2
        case .trailing: max(0, space - length)
        }
    }
}

public enum VerticalAlignment: Hashable, Sendable {
    case top, center, bottom

    func offset(of length: Int, in space: Int) -> Int {
        switch self {
        case .top: 0
        case .center: max(0, space - length) / 2
        case .bottom: max(0, space - length)
        }
    }
}

/// Space around each edge, in cells.
public struct EdgeInsets: Hashable, Sendable {
    public var top: Int, leading: Int, bottom: Int, trailing: Int

    public init(top: Int = 0, leading: Int = 0, bottom: Int = 0, trailing: Int = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    public init(_ edges: Edge.Set, _ length: Int) {
        self.init(top: edges.contains(.top) ? length : 0, leading: edges.contains(.leading) ? length : 0,
                  bottom: edges.contains(.bottom) ? length : 0, trailing: edges.contains(.trailing) ? length : 0)
    }
}

/// The leading or the trailing side, as of a drawer's pane.
public enum HorizontalEdge: Hashable, Sendable {
    case leading, trailing
}

/// The top or the bottom, as of a list to scroll to or a view a popover attaches to.
public enum VerticalEdge: Hashable, Sendable {
    case top, bottom
}

public enum Edge: Hashable, Sendable {
    case top, leading, bottom, trailing

    public struct Set: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8

        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let top = Set(rawValue: 1 << 0)
        public static let leading = Set(rawValue: 1 << 1)
        public static let bottom = Set(rawValue: 1 << 2)
        public static let trailing = Set(rawValue: 1 << 3)
        public static let horizontal: Set = [.leading, .trailing]
        public static let vertical: Set = [.top, .bottom]
        public static let all: Set = [.top, .leading, .bottom, .trailing]
    }
}
