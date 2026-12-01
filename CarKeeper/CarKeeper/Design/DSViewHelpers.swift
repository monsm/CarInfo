import SwiftUI

// Round 35 split: last leftover from the former DS.swift (see
// DSContainers.swift's header for why this file exists) - a single
// standalone navigation-title helper with no relationship to any of the
// other four slices, kept in its own small file rather than shoehorned
// into an unrelated one.

extension View {
    func dsPageTitle(_ title: String, inline: Bool = false) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(inline ? .inline : .large)
    }

}
