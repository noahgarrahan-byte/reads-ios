import BackgroundTasks
import Foundation

enum BackgroundRefreshManager {
    static let taskIdentifier = "com.local.croissant.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let appRefreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleAppRefresh(task: appRefreshTask)
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Silently ignore if background refresh is disabled in system settings or simulator.
        }
    }

    private static func handleAppRefresh(task: BGAppRefreshTask) {
        schedule()

        let workTask = Task {
            let limit = UserDefaults.standard.integer(forKey: AppStorageKeys.offlineLimit)
            let effectiveLimit = limit > 0 ? limit : 100
            _ = await FeedSyncService.shared.syncAllFeeds()
            await OfflineDownloadManager.shared.syncOfflineQueue(unreadLimit: effectiveLimit)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: AppStorageKeys.lastSyncAt)
            task.setTaskCompleted(success: !Task.isCancelled)
        }

        task.expirationHandler = {
            workTask.cancel()
        }
    }
}
