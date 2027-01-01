import os

enum Log {
    static let app = Logger(subsystem: AppPaths.bundleID, category: "app")
    static let ime = Logger(subsystem: AppPaths.bundleID, category: "ime")
    static let rime = Logger(subsystem: AppPaths.bundleID, category: "rime")
    static let agent = Logger(subsystem: AppPaths.bundleID, category: "agent")
    static let mlx = Logger(subsystem: AppPaths.bundleID, category: "mlx")
    static let update = Logger(subsystem: AppPaths.bundleID, category: "update")
}
