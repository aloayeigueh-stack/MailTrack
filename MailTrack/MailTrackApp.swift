import SwiftUI
import BackgroundTasks
import UserNotifications

@main
struct MailTrackApp: App {
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: AppModel.refreshTaskID, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await AppModel.shared.refreshTracker()
                refresh.setTaskCompleted(success: true)
                AppModel.scheduleBackgroundRefresh()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { await model.onForeground() }
                    } else if phase == .background {
                        AppModel.scheduleBackgroundRefresh()
                    }
                }
        }
    }
}
