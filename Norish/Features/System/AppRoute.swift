import CoreSpotlight
import Foundation
import Observation

/// Where something outside the app asked to go: a widget, a Spotlight result, a Shortcut or a
/// `norish://` link. The tabs read it and clear it once they are there.
///
///   norish://recipe/<id>   a recipe
///   norish://groceries     the grocery list
///   norish://plan          the meal plan
@Observable
final class AppRoute {
    static let shared = AppRoute()

    var tab: MainTabs.TabID?
    var recipeId: String?

    static let scheme = "norish"

    static func url(recipe id: String) -> URL { URL(string: "\(scheme)://recipe/\(id)")! }

    func open(_ url: URL) {
        guard url.scheme == Self.scheme else { return }
        switch url.host() {
        case "recipe":
            if let id = url.pathComponents.dropFirst().first { openRecipe(id) }
        case "groceries": tab = .groceries
        case "plan": tab = .plan
        default: break
        }
    }

    func openRecipe(_ id: String) {
        tab = .recipes
        recipeId = id
    }

    /// A tap on one of the app's recipes in Spotlight.
    func open(_ activity: NSUserActivity) {
        if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { openRecipe(id) }
    }
}
