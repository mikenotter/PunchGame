import Charts
import SwiftUI

/// Scrolling 3-axis plot of the last few seconds of the stream.
struct LiveChartView: View {
    let title: String
    let unit: String
    let samples: [MotionSample]
    let window: Double
    let axes: (MotionSample) -> (Float, Float, Float)

    private struct Point: Identifiable {
        let id: Int
        let t: Double
        let value: Float
        let axis: String
    }

    private var points: [Point] {
        guard let latest = samples.last?.timestamp else { return [] }
        let step = max(1, samples.count / 150)   // keep the chart light
        var result: [Point] = []
        result.reserveCapacity(samples.count / step * 3)
        for i in stride(from: 0, to: samples.count, by: step) {
            let s = samples[i]
            let t = s.timestamp - latest
            let (x, y, z) = axes(s)
            result.append(Point(id: i * 3, t: t, value: x, axis: "x"))
            result.append(Point(id: i * 3 + 1, t: t, value: y, axis: "y"))
            result.append(Point(id: i * 3 + 2, t: t, value: z, axis: "z"))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) (\(unit))").font(.caption).foregroundStyle(.secondary)
            Chart(points) { p in
                LineMark(x: .value("Time", p.t), y: .value(title, p.value), series: .value("Axis", p.axis))
                    .foregroundStyle(by: .value("Axis", p.axis))
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            .chartXScale(domain: -window...0)
            .chartXAxis(.hidden)
            .chartLegend(position: .top, alignment: .trailing)
            .frame(height: 110)
        }
        .padding(.vertical, 4)
    }
}
