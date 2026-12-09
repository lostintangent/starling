import Observation
import Starling
import StarlingTesting
import Testing

@MainActor
@Observable
private final class Settings {
    enum Field: Hashable { case name, purpose, model }

    var name = ""
    var purpose = ""
    var model: String?
    let field = Focus(Field.name)
    let app = Focus("settings")
}

private let ink = Color.rgb(240, 240, 240), quiet = Color.rgb(130, 130, 130), accent = Color.rgb(250, 204, 21)

@MainActor
@Suite struct FormTests {
    private func form(_ settings: Settings, models: [String] = ["Opus", "Sonnet", "Haiku"]) -> TestHost {
        TestHost(size: Size(columns: 40, rows: 14)) {
            VStack(alignment: .leading, spacing: 0) {
                Form {
                    Section {
                        LabeledContent("Name") {
                            TextField("Name", text: Bindable(settings).name, prompt: Text("Required"))
                            if settings.name == "x" { Text("Too short") }
                        }
                        .focused(settings.field, equals: .name)
                        TextField("Purpose", text: Bindable(settings).purpose, axis: .vertical)
                            .lineLimit(2...3)
                            .focused(settings.field, equals: .purpose)
                    }
                    Section {
                        Picker("Lead model", selection: Bindable(settings).model) {
                            ForEach(models, id: \.self) { Text($0).tag($0) }
                        } currentValueLabel: {
                            Text("Choose one")
                        }
                        .focused(settings.field, equals: .model)
                    } footer: {
                        if settings.purpose.isEmpty { Text("Applies next time") }
                    }
                }
                .focused(settings.app, equals: "settings")
            }
            .foregroundStyle(ink, quiet)
            .tint(accent)
        }
    }

    @Test func aFormLinesUpItsLabelsAndMarksTheRowThatHasTheKeyboard() {
        let settings = Settings()
        let host = form(settings)
        // A section is a blank line from the rows around it, and its footer is under the controls.
        #expect(host.screen == [
            "▌Name         Required",
            " Purpose",
            "",
            "",
            " Lead model   Choose one             ▾",
            "             Applies next time",
        ].joined(separator: "\n"))
        // The row you're on has the tint's mark and its label in ink, and the others' labels are quieter.
        #expect(host.terminal.style(at: Point(column: 0, row: 0)).foreground == accent)
        #expect(host.terminal.style(at: Point(column: 1, row: 0)).foreground == ink)
        #expect(host.terminal.style(at: Point(column: 1, row: 1)).foreground == quiet)
        #expect(host.terminal.cursorPosition == Point(column: 14, row: 0) && host.terminal.isCursorVisible)
        // What follows a control sits under it.
        settings.name = "x"
        host.update()
        #expect(host.screen.hasPrefix("▌Name         x\n             Too short\n Purpose"))
        // A footer that shows nothing takes no line.
        settings.purpose = "Launch"
        host.update()
        #expect(host.screen.hasSuffix("Lead model   Choose one             ▾"))
        // A view inside another focus's view has the keyboard only while that view does.
        settings.app.current = "elsewhere"
        host.update()
        #expect(!host.screen.contains("▌") && !host.terminal.isCursorVisible)
        host.type("y")
        #expect(settings.name == "x")
    }

    @Test func aFormsLabelsMakeRoomForRowsItShowsOnlySometimes() {
        let host = TestHost(size: Size(columns: 30, rows: 1)) {
            Form(fitting: "Reasoning") { LabeledContent("Name") { Text("Ada") } }
        }
        #expect(host.screen == " Name       Ada")
    }

    @Test func tabAndClicksMoveTheKeyboardAndOnlyAPickerLetsTheArrowsMoveIt() {
        let settings = Settings()
        let host = form(settings)
        host.press(Key(.tab))
        #expect(settings.field.current == .purpose)
        // A text field keeps ↓, and a one-line field doesn't take a new line, which goes on to the app.
        host.press(Key(.down))
        #expect(settings.field.current == .purpose)
        host.press(Key(.enter, .shift))
        #expect(settings.purpose == "\n")
        host.press(Key(.tab))
        host.press(Key(.down))
        #expect(settings.field.current == .name)
        #expect(!host.press(Key(.enter, .shift)) && settings.name.isEmpty)
        host.press(Key(.tab, .shift))
        #expect(settings.field.current == .model)
        host.click(at: Point(column: 3, row: 1))
        #expect(settings.field.current == .purpose)
    }

    @Test func aPickerStepsThroughItsOptionsAndNarrowsThemInItsMenu() {
        let settings = Settings()
        settings.field.current = .model
        let host = form(settings)
        // A plain tag stands for an optional selection's value.
        host.press(Key(.left))
        host.press(Key(.left))
        #expect(settings.model == "Sonnet" && host.screen.contains("Lead model   Sonnet"))
        host.press(Key(.right))
        host.press(Key(.right))
        #expect(settings.model == "Opus")
        host.press(Key(" "))
        #expect(host.screen.contains("│ › Filter") && host.screen.contains("│▌ Opus"))
        host.type("son")
        #expect(host.screen.contains("│▌ Sonnet") && !host.screen.contains("Haiku"))
        host.press(Key(.enter))
        #expect(settings.model == "Sonnet" && !host.screen.contains("╭"))
        // ⎋ closes the menu and changes nothing, and with the menu shut, it goes on to the app.
        host.press(Key(" "))
        host.press(Key(.down))
        host.press(Key(.escape))
        #expect(settings.model == "Sonnet" && !host.screen.contains("╭"))
        #expect(!host.press(Key(.escape)))
    }
}
