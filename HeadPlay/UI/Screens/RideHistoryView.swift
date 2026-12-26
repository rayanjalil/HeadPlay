import HeadPlayCore
import SwiftUI

struct RideHistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                ForEach(model.ride.history) { ride in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ride.startedAt.formatted(date: .abbreviated, time: .shortened)).font(.heading)
                        LabeledContent("Distance", value: ride.distance.asDistance)
                        LabeledContent("Time", value: Duration.seconds(ride.duration).formatted(.time(pattern: .hourMinuteSecond)))
                        LabeledContent("Top speed", value: ride.topSpeed.asSpeed)
                        LabeledContent("Gestures", value: "\(ride.gestures)")
                    }
                    .font(.subheadline)
                }
                .onDelete { offsets in offsets.map { model.ride.history[$0] }.forEach(model.ride.delete) }
                .listRowBackground(Color.charcoal)
            } footer: {
                Text("Only these totals are saved, on this iPhone. HeadPlay does not keep your route.")
            }
        }
        .screenList("Past rides")
    }
}
