import Foundation

public enum MainsReference: Int, CaseIterable { case off = 0, hz50 = 50, hz60 = 60 }
public enum FlickerCandidateKind: String { case mainsAndDouble, doubleOnly }
public struct FlickerCandidate: Equatable {
    public let seconds: Double
    public let kind: FlickerCandidateKind
    public var denominator: Double { 1 / seconds }
}
public struct ShutterRange {
    public let min: Double
    public let max: Double
    public let fps: Double
    public init?(min: Double, max: Double, fps: Double) {
        guard min.isFinite, max.isFinite, fps.isFinite, min > 0, max >= min, fps > 0 else { return nil }
        let capped = Swift.min(max, 1 / fps)
        guard capped >= min else { return nil }
        self.min = min; self.max = capped; self.fps = fps
    }
    public func supports(_ seconds: Double) -> Bool {
        seconds.isFinite && seconds >= min && seconds <= max
    }
    public func candidates(_ reference: MainsReference) -> [FlickerCandidate] {
        guard reference != .off else { return [] }
        let hz = Double(reference.rawValue) * 2
        // Real camera FPS is >= 1. Bound iteration even on malformed input.
        let limit = Swift.min(10_000, floor(max * hz + 1e-10))
        guard limit >= 1 else { return [] }
        return (1...Int(limit)).compactMap { n in
            let t = Double(n) / hz
            guard supports(t) else { return nil }
            return FlickerCandidate(seconds: t, kind: n.isMultiple(of: 2) ? .mainsAndDouble : .doubleOnly)
        }.sorted { $0.seconds > $1.seconds }
    }
    // Logarithmic interaction: a fine adjustment changes exposure by a fraction of a stop.
    // Returns a REQUEST only; display the hardware-reported duration after applying it.
    public func adjusted(_ seconds: Double, stops: Double) -> Double? {
        guard supports(seconds), stops.isFinite else { return nil }
        let target = log2(seconds) + stops
        return Swift.min(max, Swift.max(min, pow(2, target)))
    }
    public var shutter180: Double? { let t = 0.5 / fps; return supports(t) ? t : nil }
}
