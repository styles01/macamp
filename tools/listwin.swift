import CoreGraphics
import Foundation
let pid = Int32(CommandLine.arguments[1]) ?? 0
if let list = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] {
    for w in list {
        if let p = w[kCGWindowOwnerPID as String] as? Int32, p == pid { print(w) }
    }
}
