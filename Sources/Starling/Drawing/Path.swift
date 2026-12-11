import CoreGraphics
import Foundation
// A canvas draws in SwiftUI's geometry, which Foundation has on every platform, so an app that imports Starling alone
// can draw with it. Only these come along, not the rest of Foundation or anything of CoreGraphics'.
@_exported import struct Foundation.CGFloat
@_exported import struct Foundation.CGPoint
@_exported import struct Foundation.CGRect
@_exported import struct Foundation.CGSize

/// The outline of a shape, as SwiftUI's path is: lines, curves, rectangles and ellipses in a canvas's pixels, which run
/// from its top left. A `GraphicsContext` fills it, strokes it or clips to it.
public struct Path: Equatable, Sendable {
    enum Element: Equatable, Sendable {
        case move(to: CGPoint)
        case line(to: CGPoint)
        case quadCurve(to: CGPoint, control: CGPoint)
        case curve(to: CGPoint, control1: CGPoint, control2: CGPoint)
        case closeSubpath
        case rect(CGRect)
        case ellipse(CGRect)
        case roundedRect(CGRect, cornerRadius: CGFloat)
    }

    private(set) var elements: [Element] = []

    public init() {}

    /// The path `build` draws, as in `Path { path in path.move(to: start); path.addLine(to: end) }`.
    public init(_ build: (inout Path) -> Void) {
        build(&self)
    }

    public init(_ rect: CGRect) {
        elements = [.rect(rect)]
    }

    public init(ellipseIn rect: CGRect) {
        elements = [.ellipse(rect)]
    }

    /// A rectangle whose corners are quarter circles `cornerRadius` across.
    public init(roundedRect rect: CGRect, cornerRadius: CGFloat) {
        elements = [.roundedRect(rect, cornerRadius: cornerRadius)]
    }

    public var isEmpty: Bool { elements.isEmpty }

    /// The rectangle the path is, if it's only one.
    var rect: CGRect? {
        guard elements.count == 1, case .rect(let rect) = elements[0] else { return nil }
        return rect
    }

    /// Starts a new piece of the path at `point`.
    public mutating func move(to point: CGPoint) { elements.append(.move(to: point)) }
    public mutating func addLine(to point: CGPoint) { elements.append(.line(to: point)) }
    public mutating func addQuadCurve(to point: CGPoint, control: CGPoint) {
        elements.append(.quadCurve(to: point, control: control))
    }
    public mutating func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        elements.append(.curve(to: point, control1: control1, control2: control2))
    }
    /// Closes the piece with a line back to where it started.
    public mutating func closeSubpath() { elements.append(.closeSubpath) }

    /// The path as CoreGraphics draws it from the bottom left of a canvas `height` pixels tall: the same shapes, built
    /// where they land there, as an app drawing straight into CoreGraphics builds them.
    func cgPath(flippedIn height: CGFloat) -> CGPath {
        func flip(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: height - point.y) }
        func flip(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height) }
        let path = CGMutablePath()
        for element in elements {
            switch element {
            case .move(let point): path.move(to: flip(point))
            case .line(let point): path.addLine(to: flip(point))
            case .quadCurve(let point, let control): path.addQuadCurve(to: flip(point), control: flip(control))
            case .curve(let point, let control1, let control2):
                path.addCurve(to: flip(point), control1: flip(control1), control2: flip(control2))
            case .closeSubpath: path.closeSubpath()
            case .rect(let rect): path.addRect(flip(rect))
            case .ellipse(let rect): path.addEllipse(in: flip(rect))
            case .roundedRect(let rect, let radius):
                path.addRoundedRect(in: flip(rect), cornerWidth: radius, cornerHeight: radius)
            }
        }
        return path
    }

    /// The path as CoreGraphics draws it, through `transform`.
    func cgPath(_ transform: CGAffineTransform = .identity) -> CGPath {
        let path = CGMutablePath()
        for element in elements {
            switch element {
            case .move(let point): path.move(to: point, transform: transform)
            case .line(let point): path.addLine(to: point, transform: transform)
            case .quadCurve(let point, let control): path.addQuadCurve(to: point, control: control, transform: transform)
            case .curve(let point, let control1, let control2):
                path.addCurve(to: point, control1: control1, control2: control2, transform: transform)
            case .closeSubpath: path.closeSubpath()
            case .rect(let rect): path.addRect(rect, transform: transform)
            case .ellipse(let rect): path.addEllipse(in: rect, transform: transform)
            case .roundedRect(let rect, let radius):
                path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius, transform: transform)
            }
        }
        return path
    }
}

/// How a path's inside is told from its outside: every region it winds around, or with `eoFill`, those an odd number
/// of its edges enclose, as a folder's cut-out does.
public struct FillStyle: Hashable, Sendable {
    public var isEOFilled: Bool

    public init(eoFill: Bool = false) {
        isEOFilled = eoFill
    }

    var rule: CGPathFillRule { isEOFilled ? .evenOdd : .winding }
}

/// How a path's line is drawn: how wide, and how its ends and corners are shaped.
public struct StrokeStyle: Hashable, Sendable {
    public var lineWidth: CGFloat
    public var lineCap: LineCap
    public var lineJoin: LineJoin

    public init(lineWidth: CGFloat = 1, lineCap: LineCap = .butt, lineJoin: LineJoin = .miter) {
        self.lineWidth = lineWidth
        self.lineCap = lineCap
        self.lineJoin = lineJoin
    }

    /// A line's ends: cut square at its end, or rounded past it.
    public enum LineCap: Hashable, Sendable {
        case butt, round
    }

    /// A line's corners: pointed, or rounded.
    public enum LineJoin: Hashable, Sendable {
        case miter, round
    }
}

/// Colors that blend from one to the next, evenly spaced.
public struct Gradient: Hashable, Sendable {
    public var colors: [Color]

    public init(colors: [Color]) {
        self.colors = colors
    }
}
