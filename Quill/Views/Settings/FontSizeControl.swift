import SwiftUI

struct FontSizeControl: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step = 1.0

    var body: some View {
        Stepper(value: binding, in: range, step: step) {
            Text("\(Int(value)) pt")
                .monospacedDigit()
        }
        .fixedSize()
    }

    private var binding: Binding<Double> {
        Binding(
            get: { min(max(value, range.lowerBound), range.upperBound) },
            set: { value = min(max($0, range.lowerBound), range.upperBound) }
        )
    }
}
