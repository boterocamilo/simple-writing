import SwiftUI
import UIKit
import SimpleCore
import SimpleTranslate

/// The Settings tab, laid out like Apple's Settings: grouped rows, each with a coloured icon tile
/// in its job's colour (translation yellow, writing blue, privacy teal), and the look chosen with
/// three preview tiles, as in Display & Brightness.
struct SettingsScreen: View {
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = .system
    @AppStorage(SimpleTranslator.targetKey, store: SimpleTranslator.sharedDefaults()) private var translateTo = ""
    private let translator = SimpleTranslator.app

    var body: some View {
        NavigationStack {
            List {
                Section {
                    AppearancePicker(selection: $appearance)
                        .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
                } header: {
                    Text("Appearance")
                }

                Section {
                    Picker(selection: $translateTo) {
                        Text("Automatic").tag("")
                        ForEach(TranslationFlow.sortedTargetChoices, id: \.self) { Text(TranslationFlow.name($0)).tag($0) }
                    } label: {
                        SettingsLabel("Translate Into", symbol: "character.bubble", color: .systemYellow)
                    }
                    NavigationLink {
                        LanguagesView(translator: translator)
                    } label: {
                        SettingsLabel("Downloaded Languages", symbol: "arrow.down.circle", color: .systemYellow)
                    }
                } header: {
                    Text("Translation")
                }

                Section {
                    NavigationLink {
                        KeyboardSetupScreen()
                    } label: {
                        SettingsLabel("Simple Keyboard", symbol: "keyboard", color: .systemBlue)
                    }
                    LabeledContent {
                        Text(AIWriter.isAvailable ? "On" : "Off")
                            .foregroundStyle(.primary)   // secondary grey is just under the contrast minimum here
                    } label: {
                        SettingsLabel("Apple Intelligence", symbol: "sparkles", color: .systemBlue)
                    }
                    // A row, not a footer: a footer is drawn grey whatever its style, which failed the
                    // contrast audit on iPad (the same fix as the Languages note).
                    Text(AIWriter.isAvailable
                         ? "Grammar, clarity and tone checks use Apple's on-device model."
                         : "Turn on Apple Intelligence in Settings for grammar and tone checks. Spelling works without it.")
                        .font(.footnote)
                } header: {
                    Text("Writing")
                }

                Section {
                    SettingsLabel("Everything runs on this iPhone", symbol: "lock.shield", color: .systemTeal)
                    Text("Checking and translation never leave the device. The only network use is downloading a language for translation, and Simple asks first.")
                        .font(.footnote)
                } header: {
                    Text("Privacy")
                }

                Section {
                    NavigationLink {
                        LicencesView()
                    } label: {
                        SettingsLabel("Open-Source Licences", symbol: "doc.text", color: .systemGray)
                    }
                    LabeledContent {
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    } label: {
                        SettingsLabel("Version", symbol: "info", color: .systemGray)
                    }
                }
            }
            .headerProminence(.increased)
            .navigationTitle("Settings")
        }
    }
}

/// A Settings row label: a rounded square in the row's colour holding a white symbol, then the title.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    let color: UIColor
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 29

    init(_ title: String, symbol: String, color: UIColor) {
        self.title = title; self.symbol = symbol; self.color = color
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(uiColor: UIColor(white: 1, alpha: 1)))   // white glyph on a coloured tile, as in Settings
                .frame(width: tile, height: tile)
                .background(Color(uiColor: color), in: .rect(cornerRadius: SimpleRadius.control))
                .accessibilityHidden(true)
        }
    }
}

/// Automatic, Light and Dark as three small screen previews with a check under the chosen one.
struct AppearancePicker: View {
    @Binding var selection: AppAppearance

    var body: some View {
        HStack(spacing: 16) {
            ForEach(AppAppearance.allCases) { option in
                Button { selection = option } label: {
                    VStack(spacing: 8) {
                        preview(option)
                            .accessibilityHidden(true)   // a picture of a screen; the button says which look it is
                            .frame(maxWidth: .infinity)
                            .aspectRatio(0.62, contentMode: .fit)
                            .overlay {
                                RoundedRectangle(cornerRadius: SimpleRadius.card)
                                    .strokeBorder(selection == option ? Color(uiColor: .simpleAccentText) : Color(uiColor: .separator),
                                                  lineWidth: selection == option ? 3 : 1)
                            }
                        Text(option.title).font(.callout)
                        Image(systemName: selection == option ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selection == option ? Color(uiColor: .simpleAccentText) : Color(uiColor: .tertiaryLabel))
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(selection == option ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    /// A tiny screen: light, dark, or split down the middle for Automatic.
    @ViewBuilder private func preview(_ option: AppAppearance) -> some View {
        switch option {
        case .light: MiniScreen(dark: false)
        case .dark: MiniScreen(dark: true)
        case .system:
            HStack(spacing: 0) {
                MiniScreen(dark: false, corners: false)
                MiniScreen(dark: true, corners: false)
            }
            .clipShape(.rect(cornerRadius: SimpleRadius.card))
        }
    }
}

/// A screen sketch with Simple's three shapes, light or dark.
private struct MiniScreen: View {
    let dark: Bool
    var corners = true

    var body: some View {
        let background = dark ? Color(uiColor: UIColor(white: 0.11, alpha: 1)) : Color(uiColor: UIColor(white: 0.97, alpha: 1))
        let line = dark ? Color(uiColor: UIColor(white: 0.32, alpha: 1)) : Color(uiColor: UIColor(white: 0.82, alpha: 1))
        VStack(alignment: .leading, spacing: 4) {
            // A plain block, not lines: lines read as unlabelled text to the accessibility audit.
            Capsule().fill(line).frame(height: 16)
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Circle().fill(Color(uiColor: .systemRed)).frame(width: 8, height: 8)
                Rectangle().fill(Color(uiColor: .systemBlue)).frame(width: 8, height: 8)
                Triangle().fill(Color(uiColor: .systemGreen)).frame(width: 8, height: 8)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(background, in: .rect(cornerRadius: corners ? SimpleRadius.card : 0))
        .accessibilityHidden(true)
    }
}

/// Style's green triangle.
struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
