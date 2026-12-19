import PotooAppModel
import SwiftUI

/// Shown in place of the app while the games move to another folder.
struct GamesMovingView: View {
    let moving: GamesMoving

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Group {
                if moving.plan.volumeName.isEmpty {
                    Text("Moving Games to This Mac")
                } else {
                    Text("Moving Games to “\(moving.plan.volumeName)”")
                }
            }
            .font(.title2.bold())
            .multilineTextAlignment(.center)
            if moving.plan.copies {
                ProgressView(value: Double(moving.movedBytes), total: Double(max(moving.plan.bytes, 1))) {
                    EmptyView()
                } currentValueLabel: {
                    Text("\(moving.movedBytes.formatted(.byteCount(style: .file))) of \(moving.plan.bytes.formatted(.byteCount(style: .file)))")
                        .monospacedDigit()
                }
                .frame(maxWidth: 360)
            } else {
                ProgressView()
            }
            Text("Games can’t be played until the move is done.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Cancel", role: .cancel) { moving.cancel() }
                .disabled(moving.isCancelling)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
