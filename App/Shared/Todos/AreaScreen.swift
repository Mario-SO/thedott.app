import DottDesign
import DottModel
import SwiftUI

/// A list's todos and notes, or the Inbox when `areaID` is nil. (Placeholder.)
struct AreaScreen: View {
    var areaID: UUID?
    var body: some View {
        Text(areaID == nil ? "Inbox" : "List").font(DottFont.display(40)).frame(maxWidth: .infinity, maxHeight: .infinity).background(Dott.canvas)
    }
}
