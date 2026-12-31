import SwiftUI

@main
struct XiaozhiTVApp: App {
    @StateObject private var tv = TVModel()
    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(tv)
        }
    }
}
