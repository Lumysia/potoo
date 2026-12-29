import SwiftUI

struct LicensesView: View {
    static let id = "licenses"

    @State private var licenses: Licenses?

    var body: some View {
        SettingsForm {
            ForEach(Array((licenses?.components ?? []).enumerated()), id: \.offset) { _, component in
                PageLink {
                    LicenseView(component: component, texts: component.texts.compactMap { licenses?.texts[$0] })
                } label: {
                    LabeledContent {
                        Text(verbatim: component.license)
                    } label: {
                        Text(verbatim: component.name)
                    }
                }
            }
        }
        .navigationTitle("Licenses")
        .task { licenses = await Licenses.bundled() }
    }
}

private struct LicenseView: View {
    let component: Licenses.Component
    let texts: [String]

    var body: some View {
        SettingsForm {
            Section {
                if let version = component.version {
                    LabeledContent("Version") { Text(verbatim: version) }
                }
                Link("Source Code", destination: component.source)
            }
            ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
                Section {
                    Text(verbatim: text)
                        .font(.footnote)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(Text(verbatim: component.name))
    }
}

private nonisolated struct Licenses: Decodable, Sendable {
    struct Component: Decodable, Sendable {
        let name: String
        let version: String?
        let source: URL
        let license: String
        let texts: [Int]
    }

    let components: [Component]
    let texts: [String]

    @concurrent static func bundled() async -> Licenses? {
        guard let url = Bundle.main.url(forResource: "Licenses", withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Licenses.self, from: data)
    }
}
