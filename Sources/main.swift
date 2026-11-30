import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.mainMenu = ApplicationMenu.make()
let delegate = AppDelegate()
app.delegate = delegate
app.run()
