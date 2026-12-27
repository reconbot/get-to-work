import CommuteCore
import SwiftUI

extension View {
    /// Keeps `commute` on time, live and located while the app is on screen.
    @ViewBuilder func live(_ commute: Commute) -> some View {
        if commute.isDemo { self } else { modifier(Live(commute: commute)) }
    }

    /// Goes on the words for a Switch, which clear a while after you've seen them. `isShown` is false while something covers them.
    func news(of change: Switch, in commute: Commute, isShown: Bool) -> some View {
        modifier(SwitchNews(commute: commute, change: change, isShown: isShown))
    }
}

private struct SwitchNews: ViewModifier {
    let commute: Commute
    let change: Switch
    let isShown: Bool
    @Environment(\.scenePhase) private var phase

    private struct Seeing: Equatable { var change: Switch; var isSeen: Bool }

    func body(content: Content) -> some View {
        content.onChange(of: Seeing(change: change, isSeen: isShown && phase == .active), initial: true) { _, new in
            if new.isSeen { commute.sawSwitch() }
        }
    }
}

private struct Live: ViewModifier {
    let commute: Commute
    @State private var whereabouts = Whereabouts()
    #if os(iOS)
    @State private var follower = RideFollower()
    #endif
    @Environment(\.scenePhase) private var phase

    private struct Following: Equatable { var isActive, isRiding: Bool }
    private struct Forecasting: Equatable { var isActive: Bool; var ends: TripEnds }
    private struct Measuring: Equatable { var isActive: Bool; var places: Places }
    private struct Riding: Equatable { var phase: ScenePhase; var option: Option?; var mayFollow = true }
    #if os(iOS)
    private struct Alerting: Equatable { var phase: ScenePhase; var option: Option?; var hasRoutine: Bool }
    #endif

    func body(content: Content) -> some View {
        content
            .task(id: phase) {
                guard phase == .active else { return }
                await commute.keepTime()
            }
            .task(id: phase) {
                guard phase == .active else { return }
                await commute.keepLive()
            }
            .task(id: Forecasting(isActive: phase == .active, ends: commute.ends)) {
                guard phase == .active else { return }
                await commute.keepForecast()
            }
            #if os(iOS)
            .task(id: phase) {
                guard phase == .active else { return }
                await commute.keepScheduleCurrent()
            }
            .task(id: Measuring(isActive: phase == .active, places: commute.places)) {
                guard phase == .active else { return }
                await commute.measureWalks()
            }
            .task(id: Alerting(phase: phase, option: commute.ride?.option, hasRoutine: commute.wantsNotices)) {
                guard phase == .active else { return }
                await commute.prepareAlerts()
            }
            .onChange(of: Riding(phase: phase, option: commute.ride?.option, mayFollow: commute.usesBackgroundLocation), initial: true) { _, new in
                switch new.phase {
                case .active: follower.appeared(commute)
                case .inactive: follower.leaving()
                case .background: follower.disappeared()
                default: break
                }
            }
            #endif
            .task(id: Following(isActive: phase == .active, isRiding: commute.ride != nil)) {
                guard phase == .active else { return }
                await whereabouts.follow(commute)
            }
            .onChange(of: phase) { old, new in
                Debug.phase("\(new)", isOnScreen: new == .active)
                if old == .background || new == .background { commute.returned() }
                #if os(watchOS)
                if new == .background { commute.sendDebugReport() }
                #endif
            }
    }
}
