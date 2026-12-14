import SwiftUI
import BackgroundTasks
import os

private let refreshTaskID = "com.cascadiacollections.bauhaus-tv.refresh"

@main
struct BauhausApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BauhausAPI.configureSharedCache()
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTaskID, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else { return }
            handleBackgroundRefresh(task: refreshTask)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background {
                scheduleRefresh()
            }
        }
    }
}

// MARK: - Background refresh

private func handleBackgroundRefresh(task: BGAppRefreshTask) {
    scheduleRefresh() // Reschedule before doing work

    let completed = OSAllocatedUnfairLock(initialState: false)

    let completeOnce: (Bool) -> Void = { success in
        let alreadyCompleted = completed.withLock { done in
            if done { return true }
            done = true
            return false
        }
        guard !alreadyCompleted else { return }
        task.setTaskCompleted(success: success)
    }

    let fetch = Task {
        do {
            _ = try await BauhausAPI.shared.fetchMetadata()
            // Warm the image too: it's what the morning launch waits on, and with the
            // ETag a cached copy only needs a 304 to revalidate.
            await BauhausAPI.shared.prefetchImage(for: Date())
            completeOnce(true)
        } catch {
            completeOnce(false)
        }
    }

    task.expirationHandler = {
        fetch.cancel()
        completeOnce(false)
    }
}

private func scheduleRefresh() {
    let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
    // Just after the next 04:00 UTC publish, so the refresh fetches the new day instead of
    // re-reading the one already on screen. The system runs it when resources allow.
    request.earliestBeginDate = BauhausAPI.nextRefreshDate(after: Date())
    try? BGTaskScheduler.shared.submit(request)
}
