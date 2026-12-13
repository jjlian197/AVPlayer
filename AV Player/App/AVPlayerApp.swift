import SwiftUI

@main
struct AVPlayerApp: App {
    @StateObject private var videoWallStore = VideoWallStore()
    @State private var immersionStyle: ImmersionStyle = .mixed

    var body: some Scene {
        WindowGroup(id: "main-controls") {
            VideoWallView()
                .environmentObject(videoWallStore)
        }
        .defaultSize(width: 1_400, height: 860)

        WindowGroup(id: "mini-controls") {
            MiniControlBarView()
                .environmentObject(videoWallStore)
        }
        .defaultSize(width: 680, height: 110)
        .windowResizability(.contentSize)

        ImmersiveSpace(id: "video-wall-immersive") {
            ImmersiveVideoWallView()
                .environmentObject(videoWallStore)
        }
        .immersionStyle(selection: $immersionStyle, in: .mixed)
    }
}
