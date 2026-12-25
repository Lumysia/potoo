import PotooAppModel
import PotooInterface
import SwiftUI

struct EngineFields: View {
    @Binding var plan: InstallPlan

    var body: some View {
        if let host = plan.hostEngine {
            Section {
                if options(host).count > 2 {
                    Picker("Engine", selection: $plan.engine) {
                        ForEach(options(host), id: \.self) { pick in
                            Text(label(pick, host: host)).tag(pick)
                        }
                    }
                    .controllerPicker($plan.engine, options: options(host), title: Text("Engine")) { Text(label($0, host: host)) }
                } else {
                    LabeledContent("Engine", value: name(host, host.current))
                }
            } footer: {
                if options(host).count > 2 {
                    Text("What the build host makes this game with. Potoo remembers your choice for this game on this device.")
                }
            }
        } else if let obstacle = plan.obstacle {
            Section {
                Label { Text(obstacle.message) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func options(_ host: EngineOffer) -> [EnginePick?] {
        [nil] + plan.offers.flatMap { offer in
            (offer.id == host.id ? [] : [EnginePick(engine: offer.id)]) + offer.versions.reversed().map { EnginePick(engine: offer.id, commit: $0.commit) }
        }
    }

    private func label(_ pick: EnginePick?, host: EngineOffer) -> String {
        guard let pick, let offer = plan.offers.first(where: { $0.id == pick.engine }) else {
            return String(localized: "Host’s Choice (\(name(host, host.current)))")
        }
        guard let commit = pick.commit else { return String(localized: "\(offer.traits.name), Host’s Version") }
        return name(offer, commit)
    }

    private func name(_ offer: EngineOffer, _ commit: String) -> String {
        [offer].name(of: BuildEngine(engine: offer.id, commit: commit))
    }
}
