import os

/// Centralized loggers for audio model subsystems.
public enum AudioLog {
    /// Logger for model weight loading and initialization.
    public static let modelLoading = Logger(subsystem: "app.promptback.kokoro", category: "ModelLoading")
    /// Logger for inference and generation.
    public static let inference = Logger(subsystem: "app.promptback.kokoro", category: "Inference")
    /// Logger for HuggingFace downloads and caching.
    public static let download = Logger(subsystem: "app.promptback.kokoro", category: "Download")
    /// Logger for voice pipeline events.
    public static let pipeline = Logger(subsystem: "app.promptback.kokoro", category: "Pipeline")
}
