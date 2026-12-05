import AppKit
import SwiftUI

struct SchemeIcon: View {
    let scheme: String?
    let kinds: [String: SchemeKind]
    let appIcon: NSImage?
    var size: CGFloat = 16
    var usesPackageSymbol = false

    var body: some View {
        Group {
            if let appIcon, let scheme, kinds[scheme]?.isApp == true {
                Image(nsImage: appIcon)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            } else if usesPackageSymbol, let scheme, kinds[scheme]?.isPackageOrLibrary == true {
                Image(systemName: "building.columns")
                    .resizable()
                    .scaledToFit()
            } else if let scheme, let kind = kinds[scheme], let image = XcodeIconProvider.image(for: kind) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: SchemeKind.symbol(for: scheme ?? "", in: kinds))
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
    }
}
