import SwiftUI

@main
struct LuxIDEApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 720)
        #endif
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Lux") {
                Button("Run") {
                    NotificationCenter.default.post(name: .luxRun, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)
                #if os(macOS)
                Button("Open Project Folder…") {
                    NotificationCenter.default.post(name: .luxOpenProject, object: nil)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                #endif
                Button("Find…") {
                    NotificationCenter.default.post(name: .luxFind, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)
                Button("Chat…") {
                    NotificationCenter.default.post(name: .luxChat, object: nil)
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}

extension Notification.Name {
    static let luxRun = Notification.Name("lux.run")
    static let luxOpenProject = Notification.Name("lux.openProject")
    static let luxFind = Notification.Name("lux.find")
    static let luxChat = Notification.Name("lux.chat")
}
