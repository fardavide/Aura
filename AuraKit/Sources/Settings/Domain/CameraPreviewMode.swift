public enum CameraPreviewMode: String, CaseIterable, Sendable {
    case automatic
    case everyTwoSeconds
    // Keep the stored value so existing selections move to the faster mode.
    case everyHalfSecond = "everySecond"
    case live
}
