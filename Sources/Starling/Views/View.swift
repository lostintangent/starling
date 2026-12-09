/// A part of the screen, declared as a value. A view either composes other views in its `body` or is one of
/// Starling's primitives, which lay themselves out and draw themselves.
@MainActor
public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

extension Never: View {
    public var body: Never { fatalError("A primitive view has no body.") }
}

/// Builds a view from the statements of a `body`: a list of views, `if` and `switch`, and `for` through `ForEach`.
@resultBuilder
@MainActor
public enum ViewBuilder {
    public static func buildBlock() -> EmptyView { EmptyView() }

    public static func buildBlock<Content: View>(_ content: Content) -> Content { content }

    public static func buildBlock<each Content: View>(_ content: repeat each Content) -> TupleView<repeat each Content> {
        TupleView(repeat each content)
    }

    public static func buildOptional<Content: View>(_ content: Content?) -> Content? { content }

    public static func buildEither<First: View, Second: View>(first: First) -> ConditionalView<First, Second> {
        ConditionalView(.first(first))
    }

    public static func buildEither<First: View, Second: View>(second: Second) -> ConditionalView<First, Second> {
        ConditionalView(.second(second))
    }

    public static func buildLimitedAvailability<Content: View>(_ content: Content) -> Content { content }
}

/// Nothing at all.
public struct EmptyView: View, Equatable {
    public init() {}
    public var body: Never { fatalError() }
}

/// Several views one after another in whatever contains them.
public struct TupleView<each Content: View>: View {
    let content: (repeat each Content)

    public init(_ content: repeat each Content) {
        self.content = (repeat each content)
    }

    public var body: Never { fatalError() }
}

extension TupleView: @MainActor Equatable where repeat each Content: Equatable {
    public static func == (lhs: TupleView, rhs: TupleView) -> Bool {
        for (left, right) in repeat (each lhs.content, each rhs.content) {
            if left != right { return false }
        }
        return true
    }
}

/// One of two views, as an `if` or a `switch` in a `body` chooses.
public struct ConditionalView<First: View, Second: View>: View {
    enum Choice {
        case first(First)
        case second(Second)
    }

    let choice: Choice

    init(_ choice: Choice) { self.choice = choice }

    public var body: Never { fatalError() }
}

extension ConditionalView: @MainActor Equatable where First: Equatable, Second: Equatable {
    public static func == (lhs: ConditionalView, rhs: ConditionalView) -> Bool {
        switch (lhs.choice, rhs.choice) {
        case (.first(let left), .first(let right)): left == right
        case (.second(let left), .second(let right)): left == right
        default: false
        }
    }
}

extension Optional: View where Wrapped: View {
    public var body: Never { fatalError() }
}

/// A view for each element of a collection, each known by its id, so a row keeps its node as rows come and go.
public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
    let data: Data
    let id: KeyPath<Data.Element, ID>
    let content: (Data.Element) -> Content

    public init(_ data: Data, id: KeyPath<Data.Element, ID>,
                @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.id = id
        self.content = content
    }

    public var body: Never { fatalError() }
}

extension ForEach where Data.Element: Identifiable, ID == Data.Element.ID {
    public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.init(data, id: \.id, content: content)
    }
}

extension ForEach where Data == Range<Int>, ID == Int {
    public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) {
        self.init(data, id: \.self, content: content)
    }
}

extension View {
    /// Gives the view an identity of its own, so a new id makes a new view with fresh state, rather than changing
    /// this one.
    public func id<ID: Hashable>(_ id: ID) -> some View { Identified(id: AnyHashable(id), content: self) }
}

/// A view with an identity of its own, from `.id`.
struct Identified<Content: View>: View {
    let id: AnyHashable
    let content: Content

    var body: Never { fatalError() }
}

extension Identified: @MainActor Equatable where Content: Equatable {}
