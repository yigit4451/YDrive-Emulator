import SwiftUI

struct ContentView: View {
    var body: some View {
        GameLibraryView()
            .defersSystemGestures(on: [])
            .persistentSystemOverlays(.automatic)
    }
}

#Preview {
    ContentView()
        .preferredColorScheme(.dark)
}
