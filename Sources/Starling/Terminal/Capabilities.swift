/// What a terminal can do, asked once at launch with one burst of queries that ends in DA1. Every terminal answers
/// DA1, so its answer marks the end of the others, and a terminal that answers nothing is given up on after a
/// moment. The answers, read with what the environment says, make an immutable value.
public struct Capabilities: Hashable, Sendable {
    /// Mode 2026: the terminal shows a frame only once it's whole.
    public let synchronizedOutput: Bool
    /// Mode 2027: the terminal gives a character of several scalars the cells its grapheme cluster takes.
    public let graphemeClustering: Bool
    /// Mode 2031: the terminal reports switching between light and dark.
    public let colorSchemeReports: Bool
    /// Mode 2048: the terminal reports resizes in band.
    public let inBandResize: Bool
    /// Mode 69: the terminal takes left and right margins, so it can scroll a band of columns.
    public let leftRightMargins: Bool
    /// The kitty keyboard protocol, which tells apart keys the legacy encodings can't, such as Shift+Enter.
    public let kittyKeyboard: Bool
    /// The kitty graphics protocol with Unicode placeholders, which is how Starling draws images. A terminal that
    /// answers kitty's feature query says whether it draws placeholders, whatever it answers the graphics query.
    /// Of those that don't, Ghostty and kitty do if they take a PNG, while iTerm2 before 3.7.10 and WezTerm accept
    /// a placeholder's image without drawing it.
    public let kittyGraphics: Bool
    /// iTerm2's inline images, which iTerm2 and WezTerm draw, and VS Code does with its images turned on, which
    /// adds sixel to its DA1.
    public let inlineImages: Bool
    /// Sixel graphics, which DA1's attribute 4 announces.
    public let sixel: Bool
    /// OSC 9;4: the terminal shows a progress indicator, as Ghostty, Thrush and iTerm2 from 3.7 do. Elsewhere OSC 9 can post
    /// a notification, so it goes only to terminals known to show progress.
    public let progressReports: Bool
    /// How the terminal posts a desktop notification, or nil where it doesn't.
    public let notifications: NotificationProtocol?
    public let colorDepth: ColorDepth
    /// The terminal's name and version, such as "ghostty 1.2.3", from XTVERSION or else `TERM_PROGRAM`.
    public let name: String?
    /// The terminal's own foreground and background, from OSC 10 and 11.
    public let foreground: Color?
    public let background: Color?
    /// Light or dark, as the terminal's background is, or else as the terminal reports it.
    public let colorScheme: ColorScheme?
    /// A cell's size in pixels, the width and the height, for images made to fit cells.
    public let cellPixels: Size?
    /// Inside tmux, the terminal tmux draws for, once tmux has said which. Kitty graphics go to it through tmux's
    /// passthrough when it draws placeholders.
    public let tmux: TmuxClient?

    public init(synchronizedOutput: Bool = false, graphemeClustering: Bool = false, colorSchemeReports: Bool = false,
                inBandResize: Bool = false, leftRightMargins: Bool = false, kittyKeyboard: Bool = false,
                kittyGraphics: Bool = false,
                inlineImages: Bool = false, sixel: Bool = false, progressReports: Bool = false,
                notifications: NotificationProtocol? = nil,
                colorDepth: ColorDepth = .ansi, name: String? = nil,
                foreground: Color? = nil, background: Color? = nil, colorScheme: ColorScheme? = nil,
                cellPixels: Size? = nil, tmux: TmuxClient? = nil) {
        self.synchronizedOutput = synchronizedOutput
        self.graphemeClustering = graphemeClustering
        self.colorSchemeReports = colorSchemeReports
        self.inBandResize = inBandResize
        self.leftRightMargins = leftRightMargins
        self.kittyKeyboard = kittyKeyboard
        self.kittyGraphics = kittyGraphics
        self.inlineImages = inlineImages
        self.sixel = sixel
        self.progressReports = progressReports
        self.notifications = notifications
        self.colorDepth = colorDepth
        self.name = name
        self.foreground = foreground
        self.background = background
        self.colorScheme = colorScheme
        self.cellPixels = cellPixels
        self.tmux = tmux
    }

    /// The same terminal inside tmux, as tmux draws for `client`: it draws images only if that terminal draws kitty's
    /// placeholders through tmux.
    public func attached(to client: TmuxClient?) -> Capabilities {
        Capabilities(synchronizedOutput: synchronizedOutput, graphemeClustering: graphemeClustering,
                     colorSchemeReports: colorSchemeReports, inBandResize: inBandResize,
                     leftRightMargins: leftRightMargins, kittyKeyboard: kittyKeyboard,
                     kittyGraphics: client?.drawsPlaceholders ?? false, inlineImages: false, sixel: sixel,
                     progressReports: false,
                     notifications: client.flatMap { $0.passesThrough ? NotificationProtocol(terminal: $0.terminal) : nil },
                     colorDepth: colorDepth, name: name, foreground: foreground, background: background,
                     colorScheme: colorScheme, cellPixels: cellPixels, tmux: client)
    }

    /// The probe: DECRQM for modes 69, 2026, 2027, 2031 and 2048, the kitty keyboard flags, a kitty graphics query
    /// with a one-pixel PNG, as images are sent, and a feature query for Unicode placeholders, XTVERSION, OSC 10
    /// and 11, the color scheme, a cell's size in pixels, and DA1 last.
    static let probe: [UInt8] = Array((
        "\u{1b}[?69$p\u{1b}[?2026$p\u{1b}[?2027$p\u{1b}[?2031$p\u{1b}[?2048$p"
            + "\u{1b}[?u"
            + "\u{1b}_Gi=31,a=q,t=d,f=100;iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR42mNgAAAAAgAB5Sfe/AAAAABJRU5ErkJggg==\u{1b}\\\u{1b}_Ga=q,i=32,e=T,U=1\u{1b}\\"
            + "\u{1b}[>0q"
            + "\u{1b}]10;?\u{1b}\\\u{1b}]11;?\u{1b}\\"
            + "\u{1b}[?996n"
            + "\u{1b}[16t"
            + "\u{1b}[c"
    ).utf8)

    /// Whether `name` is iTerm2 at `version` or later, as "iTerm2 3.7.9" or "iTerm.app 3.7.9" names it.
    private static func isITerm2(from version: (Int, Int), name: String?) -> Bool {
        guard let name, name.lowercased().hasPrefix("iterm"), let number = name.split(separator: " ").last else {
            return false
        }
        let parts = number.split(separator: ".").compactMap { Int($0) }
        return parts.count >= 2 && (parts[0], parts[1]) >= version
    }

    /// Reads the probe's replies, and the color scheme if the terminal reported one, with the environment's
    /// `TERM`, `TERM_PROGRAM`, `COLORTERM` and `NO_COLOR`.
    init(replies: [Reply], colorScheme reported: ColorScheme? = nil, environment: [String: String]) {
        var modes: [Int: Int] = [:]
        var attributes: [Int] = []
        var keyboard = false, graphics = false, placeholders: Bool?
        var version: String?
        var foreground: Color?, background: Color?
        var cellPixels: Size?
        for reply in replies {
            switch reply {
            case .mode(let mode, let setting): modes[mode] = setting
            case .deviceAttributes(let values): attributes = values
            case .keyboardFlags: keyboard = true
            case .graphics(let keys, let ok) where keys["i"] == "31": graphics = ok
            // Only a terminal that knows the feature query answers it with e=T.
            case .graphics(let keys, let ok) where keys["i"] == "32" && keys["e"] == "T":
                placeholders = ok && keys["U"] == "1"
            case .graphics: break
            case .version(let text): version = text.isEmpty ? nil : text
            case .color(10, let color): foreground = color
            case .color(_, let color): background = color
            case .cellPixels(let size): cellPixels = size.columns > 0 && size.rows > 0 ? size : nil
            }
        }
        // A mode the terminal can set: set, reset, or permanently set.
        func has(_ mode: Int) -> Bool { [1, 2, 3].contains(modes[mode] ?? 0) }

        let program = environment["TERM_PROGRAM"].flatMap { $0.isEmpty ? nil : $0 }
        let name = version ?? program.map { program in
            environment["TERM_PROGRAM_VERSION"].map { "\(program) \($0)" } ?? program
        }
        let identity = (version ?? program ?? "").lowercased()
        func isOne(of names: String...) -> Bool { names.contains { identity.hasPrefix($0) } }

        let depth: ColorDepth
        if let noColor = environment["NO_COLOR"], !noColor.isEmpty {
            depth = .none
        } else if ["truecolor", "24bit"].contains(environment["COLORTERM"]?.lowercased() ?? "")
                    || isOne(of: "ghostty", "kitty", "wezterm", "iterm", "vscode", "xterm.js", "tmux") {
            depth = .truecolor
        } else if (environment["TERM"] ?? "").contains("256color") {
            depth = .palette
        } else {
            depth = .ansi
        }

        // The background is what a person sees, so it decides light or dark when it's known. Ghostty answers the
        // scheme query with the Mac's appearance, which needn't match its own theme.
        let scheme = background.map(ColorScheme.init(background:)) ?? reported

        self.init(synchronizedOutput: has(2026), graphemeClustering: has(2027), colorSchemeReports: has(2031),
                  inBandResize: has(2048), leftRightMargins: has(69), kittyKeyboard: keyboard,
                  kittyGraphics: placeholders ?? (graphics && isOne(of: "ghostty", "kitty")),
                  inlineImages: isOne(of: "iterm", "wezterm") || isOne(of: "vscode") && attributes.dropFirst().contains(4),
                  sixel: attributes.dropFirst().contains(4),
                  progressReports: isOne(of: "ghostty", "thrush") || Self.isITerm2(from: (3, 7), name: name),
                  notifications: NotificationProtocol(terminal: identity),
                  colorDepth: depth, name: name, foreground: foreground, background: background, colorScheme: scheme,
                  cellPixels: cellPixels)
    }
}

/// How a terminal posts a desktop notification.
public enum NotificationProtocol: Hashable, Sendable {
    /// OSC 9, a line of text, as iTerm2 reads it.
    case osc9
    /// OSC 99, a title and a body, as kitty reads it.
    case osc99
    /// OSC 777's notify, a title and a body, as rxvt began it and Ghostty, WezTerm and Thrush read it.
    case osc777

    /// The protocol a terminal of that name reads, or nil for one that posts no notifications, or one that might
    /// read OSC 9 as something else.
    init?(terminal name: String) {
        let name = name.lowercased()
        if name.hasPrefix("kitty") {
            self = .osc99
        } else if name.hasPrefix("ghostty") || name.hasPrefix("wezterm") || name.hasPrefix("thrush") {
            self = .osc777
        } else if name.hasPrefix("iterm") {
            self = .osc9
        } else {
            return nil
        }
    }
}
