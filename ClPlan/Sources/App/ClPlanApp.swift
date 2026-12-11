import Combine
import SwiftUI
import UIKit

@main @MainActor
struct ClPlanApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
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
            .modifier(FamilyTextEnvironment(step: FamilyTextSize.planValue(store.preferences)))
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
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var bindable = store
        TabView(selection: $selection) {
            NavigationStack { CalendarFeature() }.tint(ClPlanColor.accent)
                .tabItem { BottomTabLabel(title: Text(verbatim: store.text("日历")), symbol: "calendar") }.tag(0)
            NavigationStack { PlansFeature() }.tint(ClPlanColor.accent)
                .tabItem { BottomTabLabel(title: Text(verbatim: store.text("计划")), symbol: "checklist") }.tag(1)
            NavigationStack { StatisticsFeature() }.tint(ClPlanColor.accent)
                .tabItem { BottomTabLabel(title: Text(verbatim: store.text("统计")), symbol: "chart.bar.xaxis") }.tag(2)
            NavigationStack { SettingsFeature() }.tint(ClPlanColor.accent)
                .tabItem { BottomTabLabel(title: Text(verbatim: store.text("设置")), symbol: "gearshape") }.tag(3)
        }
        .tint(Color(uiColor: .systemBlue))
        .background {
            RootTabBarIconRepair(selectedTab: selection, symbols: ["calendar", "checklist", "chart.bar.xaxis", "gearshape"], scenePhase: scenePhase)
                .frame(width: 0, height: 0)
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



private struct FamilyTextEnvironment: ViewModifier {
    let step: Int
    @Environment(\.dynamicTypeSize) private var systemSize

    func body(content: Content) -> some View {
        content
            .environment(\.familySystemTextSize, systemSize)
            .dynamicTypeSize(FamilyTextSize.size(step) ?? systemSize)
    }
}

private struct FamilySystemTextSizeKey: EnvironmentKey {
    static let defaultValue: DynamicTypeSize = .large
}
extension EnvironmentValues {
    var familySystemTextSize: DynamicTypeSize {
        get { self[FamilySystemTextSizeKey.self] }
        set { self[FamilySystemTextSizeKey.self] = newValue }
    }
}

private struct BottomTabLabel: View {
    let title: Text
    let symbol: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast

    var body: some View {
        Label {
            title
        } icon: {
            if let image = UIImage(systemName: symbol) {
                Image(uiImage: image.withTintColor(iconColor, renderingMode: .alwaysOriginal))
                    .renderingMode(.original)
            }
        }
    }

    private var iconColor: UIColor {
        rootTabNormalIconColor(colorScheme: colorScheme, colorContrast: colorContrast)
    }
}

private func rootTabNormalIconColor(colorScheme: ColorScheme, colorContrast: ColorSchemeContrast) -> UIColor {
    if colorScheme == .dark {
        return UIColor(red: 0.78, green: 0.80, blue: 0.84, alpha: 1)
    }
    return colorContrast == .increased
        ? UIColor(red: 0.27, green: 0.29, blue: 0.32, alpha: 1)
        : UIColor(red: 0.36, green: 0.38, blue: 0.41, alpha: 1)
}

private struct RootTabBarIconRepair: UIViewRepresentable {
    let selectedTab: Int
    let symbols: [String]
    let scenePhase: ScenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast

    func makeUIView(context: Context) -> RootTabBarIconRepairView {
        let view = RootTabBarIconRepairView()
        view.symbols = symbols
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: RootTabBarIconRepairView, context: Context) {
        uiView.update(
            normalIconColor: rootTabNormalIconColor(colorScheme: colorScheme, colorContrast: colorContrast),
            selectedIconColor: .systemBlue,
            selectedTab: selectedTab,
            scenePhase: scenePhase
        )
    }
}

private final class RootTabBarIconRepairView: UIView {
    var symbols: [String] = []
    private var normalIconColor = UIColor(red: 0.36, green: 0.38, blue: 0.41, alpha: 1)
    private var selectedIconColor = UIColor.systemBlue
    private var refreshRevision = 0

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    func update(
        normalIconColor: UIColor,
        selectedIconColor: UIColor,
        selectedTab: Int,
        scenePhase: ScenePhase
    ) {
        self.normalIconColor = normalIconColor
        self.selectedIconColor = selectedIconColor
        _ = selectedTab
        _ = scenePhase
        refresh()
    }

    private func refresh() {
        refreshRevision += 1
        let revision = refreshRevision
        for delay in [0.0, 0.05, 0.2, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.refreshRevision == revision else { return }
                self.applyIconImages()
            }
        }
    }

    private func applyIconImages() {
        guard let window,
              let tabBar = findTabBar(in: window),
              let items = tabBar.items,
              items.count == symbols.count else { return }

        for (item, symbol) in zip(items, symbols) {
            guard let image = UIImage(systemName: symbol) else { continue }
            item.image = image.withTintColor(normalIconColor, renderingMode: .alwaysOriginal)
            item.selectedImage = image.withTintColor(selectedIconColor, renderingMode: .alwaysOriginal)
        }
    }

    private func findTabBar(in view: UIView) -> UITabBar? {
        if let tabBar = view as? UITabBar {
            return tabBar
        }
        for subview in view.subviews {
            if let tabBar = findTabBar(in: subview) {
                return tabBar
            }
        }
        return nil
    }
}

