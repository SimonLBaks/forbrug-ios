import BackgroundTasks
import UIKit

@MainActor
final class RefreshDelegate: NSObject, UIApplicationDelegate {
    static let identifier = "dk.personal.forbrug.ios.refresh"

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
            let operation = Task { @MainActor in
                let success = await Book.shared.backgroundRefresh()
                task.setTaskCompleted(success: success && !Task.isCancelled)
            }
            task.expirationHandler = { operation.cancel() }
        }
        return true
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }

    static func schedule(_ date: Date) -> Bool {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = date
        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch { return false }
    }
}

enum ProtectedInbox {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Forbrug", isDirectory: true)
    }

    private static func files() throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("incoming-") && $0.pathExtension == "json" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile { return [] }
    }

    static func prepare() throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try folder.setResourceValues(options)
    }

    static func save(_ delivery: BankDelivery) throws {
        try prepare()
        // Keep each download until it is committed. A rolling statement window
        // can lose its oldest rows while the phone remains locked.
        let stamp = Int64(delivery.received.timeIntervalSince1970 * 1000)
        let url = directory.appendingPathComponent("incoming-\(stamp)-\(UUID().uuidString).json")
        try JSONEncoder().encode(delivery).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    static func drain(_ accept: (BankDelivery) throws -> Void) throws {
        for url in try files() {
            let item = try JSONDecoder().decode(BankDelivery.self, from: Data(contentsOf: url))
            try accept(item)
            try FileManager.default.removeItem(at: url)
        }
    }

    static func clear() throws {
        for url in try files() { try FileManager.default.removeItem(at: url) }
    }
}
