import SwiftUI

@MainActor
final class AppEnvironment {
    let store: AppStore
    let nav: NavState
    let api: APIClient

    init(store: AppStore = .shared,
         nav: NavState = .shared,
         api: APIClient = .shared) {
        self.store = store
        self.nav = nav
        self.api = api
    }
}
