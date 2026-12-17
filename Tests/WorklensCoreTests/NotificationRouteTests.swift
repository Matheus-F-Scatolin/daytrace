import Foundation
import Testing
@testable import WorklensCore

@Suite("A9: every notification click lands somewhere")
struct NotificationRouteTests {
    @Test("each route is its own category, and a category reads back as its route")
    func categoriesRoundTrip() {
        let categories = NotificationRoute.allCases.map(\.category)
        #expect(Set(categories).count == categories.count)
        for route in NotificationRoute.allCases {
            #expect(NotificationRoute(category: route.category) == route)
        }
        #expect(NotificationRoute(category: "") == nil)
        #expect(NotificationRoute(category: "dev.worklens.unknown") == nil)
    }

    @Test("the three routes that existed keep their identifiers, so delivered banners still route")
    func legacyIdentifiers() {
        #expect(NotificationRoute.screenRecording.category == "dev.worklens.permission")
        #expect(NotificationRoute.database.category == "dev.worklens.database")
        #expect(NotificationRoute.today.category == "dev.worklens.today")
        #expect(BannerAction.showInFinder.identifier == "dev.worklens.show-in-finder")
    }

    @Test("every route lands somewhere: a Settings row, or one of the three places outside Settings")
    func everyRouteLands() {
        for route in NotificationRoute.allCases {
            switch route {
            case .screenRecording, .database, .today:
                #expect(route.target == nil)
            default:
                let target = route.target
                #expect(target?.anchor != nil, "\(route) opens Settings without naming a row")
            }
        }
        #expect(NotificationRoute.connections.target == SettingsTarget(.providers))
        #expect(NotificationRoute.budget.target == SettingsTarget(.usage, anchor: .budget))
        #expect(NotificationRoute.pauseEnded.target == SettingsTarget(.status))
        #expect(NotificationRoute.sources.target == SettingsTarget(.sources))
    }

    @Test("the buttons: Open Connections…, Raise to the suggested raise, Pause 15 more minutes")
    func buttons() {
        #expect(NotificationRoute.connections.action == .openConnections)
        #expect(NotificationRoute.budget.action == .raiseBudget)
        #expect(NotificationRoute.pauseEnded.action == .pauseMore)
        #expect(NotificationRoute.status.action == nil)
        #expect(BannerAction.openConnections.title() == "Open Connections\u{2026}")
        #expect(BannerAction.pauseMore.title() == "Pause 15 more minutes")
        // The default budget is $1.50: the raise is never a figure written into the button.
        let raise = CostTracker.suggestedRaise(spend: 1.50)
        #expect(BannerAction.raiseBudget.title(raiseTo: raise) == "Raise to $2.50")
        #expect(BannerAction.raiseBudget.title(raiseTo: 4.5) == "Raise to $4.50")
        #expect(BannerAction.raiseBudget.title() == "Raise today's budget")
    }

    @Test("the raise and the pause run where you are; the others bring Daytrace forward")
    func foreground() {
        #expect(!BannerAction.raiseBudget.opensAWindow)
        #expect(!BannerAction.pauseMore.opensAWindow)
        #expect(BannerAction.openConnections.opensAWindow)
        for action in BannerAction.allCases {
            #expect(BannerAction(identifier: action.identifier) == action)
        }
    }

    @Test("a budget banner raises only on the day it was posted")
    func raiseOnlyToday() {
        #expect(BannerAction.raise(amount: "2.5", postedOn: "2026-12-17", today: "2026-12-17") == 2.5)
        // Pressed after midnight it would raise a day that reached nothing: it opens Usage.
        #expect(BannerAction.raise(amount: "2.5", postedOn: "2026-12-16", today: "2026-12-17") == nil)
        #expect(BannerAction.raise(amount: "2.5", postedOn: nil, today: "2026-12-17") == nil)
        #expect(BannerAction.raise(amount: nil, postedOn: "2026-12-17", today: "2026-12-17") == nil)
        #expect(BannerAction.raise(amount: "0", postedOn: "2026-12-17", today: "2026-12-17") == nil)
    }

    @Test("Pause 15 more minutes never shortens a longer pause or ends a stop")
    func pauseMoreNeverShortens() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let quarter: TimeInterval = 15 * 60
        #expect(!BannerAction.pauseMoreLeavesAlone(.running, now: now, seconds: quarter))
        #expect(!BannerAction.pauseMoreLeavesAlone(.idle, now: now, seconds: quarter))
        #expect(!BannerAction.pauseMoreLeavesAlone(.paused(until: now.addingTimeInterval(60)), now: now, seconds: quarter))
        #expect(BannerAction.pauseMoreLeavesAlone(.paused(until: nil), now: now, seconds: quarter))
        #expect(BannerAction.pauseMoreLeavesAlone(.paused(until: now.addingTimeInterval(3600)), now: now, seconds: quarter))
        #expect(BannerAction.pauseMoreLeavesAlone(.stopped, now: now, seconds: quarter))
    }
}
