import Combine
import SwiftUI
import UIKit

@main @MainActor
struct ClPlanApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var systemTypeSize
    @State private var store = ClPlanStore()

    var body: some Scene {
        WindowGroup {
            Group {
                if let error = store.loadError {
                    ContentUnavailableView {
                        Label("本地数据库加载失败", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(verbatim: error)
                    } actions: {
                        Button("重试") { Task { await store.load() } }
                        ShareLink(item: "ClPlan V3\n\(error)") { Label("导出诊断", systemImage: "square.and.arrow.up") }
                    }
                } else if !store.ready {
                    ProgressView()
                } else if store.locked {
                    ContentUnavailableView {
                        Label("ClPlan", systemImage: "lock.shield")
                    } actions: {
                        Button("解锁") { Task { await store.unlock() } }.disabled(store.authenticating)
                    }
                } else {
                    RootTabs()
                }
            }
            .environment(store)
            .environment(\.locale, store.locale)
            .environment(\.dynamicTypeSize, fontSize)
            .preferredColorScheme(colorScheme)
            .tint(ClPlanColor.accent)
            .overlay {
                if scenePhase != .active, store.ready, !store.locked {
                    ZStack {
                        Color(uiColor: .systemBackground).ignoresSafeArea()
                        Text("ClPlan").font(.title2.weight(.semibold))
                    }
                    .accessibilityHidden(true)
                }
            }
            .task { await store.load() }
            .task { await TipPurchaseService.shared.observe() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, store.ready { store.refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in store.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in store.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NotificationInbox.changed)) { _ in store.drainNotifications() }
            .alert("操作失败", isPresented: Binding(get: { store.operationError != nil }, set: { if !$0 { store.operationError = nil } })) {
                Button("好", role: .cancel) { store.operationError = nil }
            } message: { Text(verbatim: store.operationError ?? "") }
        }
    }

    private var colorScheme: ColorScheme? {
        switch store.preferences["theme"] {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    private var fontSize: DynamicTypeSize {
        let preferences = store.preferences
        let follow = preferences["follow_system_font_scale"] ?? (["small", "large"].contains(preferences["font"] ?? "") ? "false" : "true")
        guard follow == "false" else { return systemTypeSize }
        let scale = Double(preferences["font_scale"] ?? "") ?? (preferences["font"] == "small" ? 0.88 : preferences["font"] == "large" ? 1.14 : 1)
        switch scale {
        case ..<0.85: return .xSmall
        case ..<0.95: return .medium
        case ..<1.08: return .large
        case ..<1.17: return .xLarge
        case ..<1.27: return .xxLarge
        default: return .xxxLarge
        }
    }
}

enum ClPlanColor {
    static let accent = argb(0xffde583f)
    static func argb(_ value: Int) -> Color {
        Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255, opacity: Double((value >> 24) & 255) / 255)
    }
}

struct RootTabs: View {
    @Environment(ClPlanStore.self) private var store
    @State private var selection = 0

    var body: some View {
        @Bindable var bindable = store
        TabView(selection: $selection) {
            NavigationStack { CalendarFeature() }.tabItem { Label("日历", systemImage: "calendar") }.tag(0)
            NavigationStack { PlansFeature() }.tabItem { Label("计划", systemImage: "checklist") }.tag(1)
            NavigationStack { StatisticsFeature() }.tabItem { Label("统计", systemImage: "chart.bar.xaxis") }.tag(2)
            NavigationStack { SettingsFeature() }.tabItem { Label("设置", systemImage: "gearshape") }.tag(3)
        }
        .sheet(item: $bindable.notificationRoute) { route in
            NavigationStack { RecordDetail(route: route).recordNavigation() }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let issue = store.reminderError {
                HStack {
                    Label(issue, systemImage: "bell.badge").font(.footnote)
                    Spacer()
                    Button("重试") { store.scheduleReminders() }.font(.footnote.weight(.semibold))
                }
                .padding(8)
                .background(.regularMaterial)
            }
        }
    }
}
