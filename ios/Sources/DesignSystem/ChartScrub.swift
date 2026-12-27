import Charts
import SwiftUI

extension View {
    /// Tap or slide sideways across a Swift Chart to pick an x value; vertical drags stay with the ScrollView.
    /// (`chartXSelection` fights a surrounding ScrollView.) Use `snap` to round to a value that has data, or return nil to ignore it.
    /// On charts that scroll sideways, pass `drags: false` and select by tap.
    func chartScrub<X: Plottable & Equatable>(_ selection: Binding<X?>, drags: Bool = true, snap: @escaping (X) -> X? = { $0 }) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .modifier(HorizontalScrub(drags: drags) { x in
                        guard let anchor = proxy.plotFrame else { return }
                        let plot = geo[anchor], inside = min(max(0, x - plot.minX), max(0, plot.width - 0.5))
                        guard let raw = proxy.value(atX: inside, as: X.self), let value = snap(raw), value != selection.wrappedValue else { return }
                        selection.wrappedValue = value
                    })
                    .accessibilityHidden(true)
            }
        }
        .sensoryFeedback(trigger: selection.wrappedValue) { _, new in new == nil ? nil : .selection }
    }
}
