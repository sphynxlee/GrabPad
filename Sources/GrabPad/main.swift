import AppKit

let controller = AppController()
if !controller.acquireInstance() {
    DistributedNotificationCenter.default().post(name: .grabpadShow, object: nil)
    exit(0)
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
application.delegate = controller
application.run()
