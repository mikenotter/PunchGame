/// The punch types that can be recorded. `rawValue` is the label used for
/// folder and file names (and therefore the class name Create ML sees).
enum PunchType: String, CaseIterable, Identifiable {
    case downward = "punch_downward"
    case center = "punch_center"
    case upward = "punch_upward"
    /// Anything that isn't a punch (guard up, shuffling, resetting, arm at rest…).
    case none = "no_punch"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .downward: "Downward"
        case .center: "Center"
        case .upward: "Upward"
        case .none: "None"
        }
    }
}
