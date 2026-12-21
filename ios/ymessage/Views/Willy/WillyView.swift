import SwiftUI
import YMCore

extension WillyMood {
    /// Linked: the happy blue light. Anything else, paired or not: red and sad (the owner's rule).
    init(_ state: YMLink.State) { self = state.isConnected ? .connected : .apart }
}

/// Willy as a page's hero: the face where the light is centred, and the frame the full-screen light follows.
struct WillyHero: View {
    let mood: WillyMood
    let anchor: WillyAnchor
    var size: CGFloat = 212

    var body: some View {
        WillyFace(mood: mood)
            .frame(width: size, height: size)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { anchor.frame = g.frame(in: .global) }
                    .onChangeCompat(of: g.frame(in: .global)) { anchor.frame = $0 }
            })
    }
}
