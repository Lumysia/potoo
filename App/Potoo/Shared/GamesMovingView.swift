import PotooAppModel
import PotooInterface
import SwiftUI

struct GamesMovingView: View {
    let moving: GamesMoving

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            GamesMoveTitle(plan: moving.plan)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            GamesMoveProgress(moving: moving)
                .frame(maxWidth: 360)
            Text("Games can’t be played until the move is done.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            GamesMoveCancelButton(moving: moving)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct GamesMoveTitle: View {
    let plan: GamesMove

    var body: some View {
        if plan.volumeName.isEmpty {
            Text("Moving Games to This Mac")
        } else {
            Text("Moving Games to “\(plan.volumeName)”")
        }
    }
}

struct GamesMoveProgress: View {
    let moving: GamesMoving

    var body: some View {
        if moving.plan.copies {
            ProgressView(value: Double(moving.movedBytes), total: Double(max(moving.plan.bytes, 1))) {
                EmptyView()
            } currentValueLabel: {
                Text("\(moving.movedBytes.formatted(.byteCount(style: .file))) of \(moving.plan.bytes.formatted(.byteCount(style: .file)))")
                    .monospacedDigit()
            }
        } else {
            ProgressView()
        }
    }
}

struct GamesMoveCancelButton: View {
    let moving: GamesMoving

    var body: some View {
        Button("Cancel", role: .cancel) { moving.cancel() }
            .controllerFocus { moving.cancel() }
            .disabled(moving.isCancelling)
    }
}
