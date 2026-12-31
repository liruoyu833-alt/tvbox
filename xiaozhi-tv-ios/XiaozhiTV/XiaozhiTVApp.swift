import SwiftUI

@main
struct XiaozhiTVApp: App {
    @StateObject private var tv = TVModel()
    @StateObject private var car = CarModel()
    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(tv).environmentObject(car)
        }
    }
}
