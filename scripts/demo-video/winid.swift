// Prints the window id of the Connect IQ simulator (for screencapture -l).
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? ""
    let name = w[kCGWindowName as String] as? String ?? ""
    if owner.lowercased().contains("simulator") && name.contains("CIQ") || name.contains("Forerunner") {
        print(w[kCGWindowNumber as String]!, name)
    }
}
