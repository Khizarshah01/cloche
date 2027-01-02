import Foundation

@main
struct TrafficMeterTests {
    @MainActor static func main() {
        func sample(_ down: UInt64, _ up: UInt64) -> TrafficCounters { .init(down: down, up: up) }
        func check(_ rate: TrafficRate?, _ down: Double, _ up: Double, _ label: String) {
            precondition(rate != nil && rate!.down == down && rate!.up == up, "\(label): \(String(describing: rate))")
        }
        var m = TrafficMeter()
        precondition(m.take(sample(1_000_000, 500_000), at: 0, interval: 2) == nil)
        check(m.take(sample(1_004_000, 510_000), at: 2, interval: 2), 2000, 5000, "normal")
        check(m.take(sample(1_004_000, 510_000), at: 4, interval: 2), 0, 0, "flat")
        check(m.take(sample(1000, 520_000), at: 6, interval: 2), 0, 5000, "download reset")
        check(m.take(sample(5000, 100), at: 8, interval: 2), 2000, 0, "upload reset")
        check(m.take(sample(0, 0), at: 10, interval: 2), 0, 0, "valid zero")
        check(m.take(sample(4000, 6000), at: 12, interval: 2), 2000, 3000, "valid zero recovery")
        check(m.take(nil, at: 14, interval: 2), 0, 0, "read failed")
        check(m.take(sample(80_000, 90_000), at: 16, interval: 2), 0, 0, "no fabricated rebound")
        check(m.take(sample(84_000, 96_000), at: 18, interval: 2), 2000, 3000, "normal recovery")

        // Intermediate samples cannot be skipped just because the chart is
        // updated every two seconds and the reader runs every second.
        precondition(m.take(sample(5, 97_000), at: 19, interval: 2) == nil)
        check(m.take(sample(90_000, 100_000), at: 20, interval: 2), 0, 2000, "intermediate counter reset")
        precondition(m.take(nil, at: 21, interval: 2) == nil)
        check(m.take(sample(120_000, 130_000), at: 22, interval: 2), 0, 0, "intermediate failed read")
        check(m.take(sample(124_000, 136_000), at: 24, interval: 2), 2000, 3000, "history resumes")

        var live = TrafficMeter()
        precondition(live.take(sample(1000, 2000), at: 0) == nil)
        check(live.take(sample(0, 3000), at: 1), 0, 1000, "live one-sided reset")
        check(live.take(nil, at: 2), 0, 0, "live failure")
        check(live.take(sample(5000, 6000), at: 3), 0, 0, "live recovery baseline")
        check(live.take(sample(6000, 8000), at: 4), 1000, 2000, "live recovery rate")
        #if DEMO
        // This feeds Vitals.took(), including the actual fixed-length arrays used by both charts.
        let vitals = Vitals()
        vitals.pretend(.unplugged, load: 0, heat: .nominal, pressure: 1, signal: nil)
        vitals.testTraffic(sample(1000, 2000), at: 0)
        vitals.testTraffic(sample(4000, 6000), at: 2)
        precondition(vitals.downs.last == 1500 && vitals.ups.last == 2000 && vitals.beats == 1)
        vitals.testTraffic(sample(1, 8000), at: 4)
        precondition(vitals.downs.last == 0 && vitals.ups.last == 1000)
        vitals.testTraffic(nil, at: 6)
        vitals.testTraffic(sample(100_000, 200_000), at: 8)
        precondition(vitals.downs.last == 0 && vitals.ups.last == 0)
        for i in 1...Vitals.span {
            vitals.testTraffic(sample(100_000 + UInt64(i * 2000), 200_000 + UInt64(i * 4000)), at: 8 + Double(i * 2))
        }
        precondition(vitals.beats == 4 + Vitals.span)
        precondition(vitals.downs.count == Vitals.span && vitals.downs.allSatisfy { $0 == 1000 })
        precondition(vitals.ups.count == Vitals.span && vitals.ups.allSatisfy { $0 == 2000 })
        #endif
        print("ALL TRAFFIC COUNTER TESTS PASSED")
    }
}
