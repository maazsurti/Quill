import AppKit
import ImageIO
import SwiftUI

private enum CatalogSelection: Hashable {
    case folder(String)
    case asset(String)
}

struct AssetCatalogView: View {
    let url: URL

    @State private var catalog: AssetCatalog?
    @State private var selection: CatalogSelection?
    @State private var filter = ""

    var body: some View {
        Group {
            if let catalog {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        CatalogOutline(catalog: catalog, selection: $selection, filter: $filter)
                            .frame(width: 230)
                        Divider()
                        detail(in: catalog)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if proxy.size.width >= 760 {
                            Divider()
                            CatalogInspector(catalog: catalog, selection: selection)
                                .frame(width: 260)
                        }
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                AssetCatalog.load(url: url)
            }.value
            catalog = loaded
            if selection == nil {
                selection = .folder(loaded.root.id)
            }
        }
        .accessibilityIdentifier("assetCatalog")
    }

    @ViewBuilder
    private func detail(in catalog: AssetCatalog) -> some View {
        switch selection {
        case .asset(let id):
            if let asset = catalog.root.asset(id: id) {
                AssetDetailView(asset: asset)
            } else {
                AssetFolderView(folder: catalog.root) { selection = .asset($0.id) }
            }
        case .folder(let id):
            if let folder = catalog.root.folder(id: id) {
                AssetFolderView(folder: folder) { selection = .asset($0.id) }
            } else {
                AssetFolderView(folder: catalog.root) { selection = .asset($0.id) }
            }
        case nil:
            AssetFolderView(folder: catalog.root) { selection = .asset($0.id) }
        }
    }
}

private struct CatalogOutline: View {
    let catalog: AssetCatalog
    @Binding var selection: CatalogSelection?
    @Binding var filter: String

    private var root: AssetCatalog.Folder {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return catalog.root }
        return filtered(catalog.root, query: query) ?? AssetCatalog.Folder(
            id: catalog.root.id,
            name: catalog.root.name,
            url: catalog.root.url,
            folders: [],
            assets: [],
            providesNamespace: catalog.root.providesNamespace
        )
    }

    private var isEmpty: Bool {
        root.folders.isEmpty && root.assets.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if isEmpty {
                Spacer()
                Text(filter.isEmpty ? "No Assets" : "No Matches")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(selection: $selection) {
                    CatalogFolderRows(folder: root, selection: $selection)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 22)
            }
            Divider()
            filterBar
        }
        .accessibilityIdentifier("assetCatalog.outline")
    }

    private var filterBar: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("Filter", text: $filter)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !filter.isEmpty {
                Button {
                    filter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        }
        .padding(8)
        .accessibilityIdentifier("assetCatalog.filter")
    }

    private func filtered(_ folder: AssetCatalog.Folder, query: String) -> AssetCatalog.Folder? {
        let folderMatches = folder.name.localizedCaseInsensitiveContains(query)
        let assets = folderMatches
            ? folder.assets
            : folder.assets.filter {
                $0.name.localizedCaseInsensitiveContains(query) || $0.kind.rawValue.localizedCaseInsensitiveContains(query)
            }
        let folders = folderMatches
            ? folder.folders
            : folder.folders.compactMap { filtered($0, query: query) }
        guard folderMatches || !assets.isEmpty || !folders.isEmpty else { return nil }
        return AssetCatalog.Folder(
            id: folder.id,
            name: folder.name,
            url: folder.url,
            folders: folders,
            assets: assets,
            providesNamespace: folder.providesNamespace
        )
    }
}

private struct CatalogFolderRows: View {
    let folder: AssetCatalog.Folder
    @Binding var selection: CatalogSelection?
    @State private var expanded = true

    private var hasChildren: Bool {
        !folder.folders.isEmpty || !folder.assets.isEmpty
    }

    var body: some View {
        if hasChildren {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(folder.folders) { child in
                    CatalogFolderRows(folder: child, selection: $selection)
                }
                ForEach(folder.assets) { asset in
                    assetRow(asset)
                }
            } label: {
                folderLabel
            }
            .tag(CatalogSelection.folder(folder.id))
        } else {
            folderLabel
                .tag(CatalogSelection.folder(folder.id))
        }
    }

    private var folderLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(folder.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { selection = .folder(folder.id) }
        .accessibilityIdentifier("assetCatalog.folder.\(folder.name)")
    }

    private func assetRow(_ asset: AssetCatalog.Asset) -> some View {
        HStack(spacing: 6) {
            Image(systemName: asset.kind.icon)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(asset.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .tag(CatalogSelection.asset(asset.id))
        .onTapGesture { selection = .asset(asset.id) }
        .accessibilityIdentifier("assetCatalog.row.\(asset.name)")
    }
}

private struct AssetFolderView: View {
    let folder: AssetCatalog.Folder
    let onOpen: (AssetCatalog.Asset) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(folder.name)
                    .font(.system(size: 13, weight: .semibold))
                if !folder.assets.isEmpty {
                    Text("\(folder.assets.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)
            Divider()
            if folder.assets.isEmpty {
                PaneEmptyState(
                    title: "No Assets",
                    systemImage: "photo.on.rectangle.angled",
                    message: "Choose another folder in the catalog."
                )
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 14)],
                        alignment: .leading,
                        spacing: 16
                    ) {
                        ForEach(folder.assets) { asset in
                            AssetTile(asset: asset) { onOpen(asset) }
                        }
                    }
                    .padding(20)
                }
                .accessibilityIdentifier("assetCatalog.grid")
            }
        }
    }
}

private struct AssetTile: View {
    let asset: AssetCatalog.Asset
    let action: () -> Void

    @State private var image: NSImage?
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    Checkerboard()
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(8)
                    } else if let color = asset.colors.first {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(nsColor: NSColor(
                                srgbRed: color.red,
                                green: color.green,
                                blue: color.blue,
                                alpha: color.alpha
                            )))
                            .padding(10)
                    } else {
                        Image(systemName: asset.kind.icon)
                            .font(.system(size: 26))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08))
                }
                Text(asset.name)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)
            }
            .padding(6)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.06 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(asset.url.path)
        .accessibilityLabel(asset.name)
        .accessibilityIdentifier("assetCatalog.tile.\(asset.name)")
        .task(id: asset.previewURL) {
            image = asset.previewURL.flatMap(NSImage.init(contentsOf:))
        }
    }
}

private struct AssetDetailView: View {
    let asset: AssetCatalog.Asset

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(asset.name)
                    .font(.system(size: 13, weight: .semibold))
                Text(asset.kind.rawValue)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)
            Divider()
            ScrollView {
                content
                    .padding(20)
            }
            .accessibilityIdentifier("assetCatalog.detail")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch asset.kind {
        case .image, .appIcon:
            if asset.images.isEmpty {
                emptyContents
            } else {
                imageWells
            }
        case .symbol:
            if asset.images.isEmpty {
                fileList
            } else {
                imageWells
            }
        case .color:
            if asset.colors.isEmpty {
                emptyContents
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 180, maximum: 220), spacing: 16)],
                    alignment: .leading,
                    spacing: 18
                ) {
                    ForEach(asset.colors) { color in
                        ColorWell(color: color)
                    }
                }
            }
        case .data, .other:
            if asset.files.isEmpty {
                emptyContents
            } else {
                fileList
            }
        }
    }

    private var imageWells: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180, maximum: 220), spacing: 16)],
            alignment: .leading,
            spacing: 18
        ) {
            ForEach(asset.images) { image in
                ImageWell(image: image)
            }
        }
    }

    private var fileList: some View {
        VStack(spacing: 0) {
            ForEach(asset.files, id: \.self) { file in
                FileRow(url: file)
                Divider()
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
    }

    private var emptyContents: some View {
        PaneEmptyState(
            title: "No Contents",
            systemImage: "square.dashed",
            message: "This set has no files."
        )
    }
}

private struct ImageWell: View {
    let image: AssetCatalog.Asset.Image
    @State private var nsImage: NSImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Checkerboard()
                if let nsImage {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .padding(10)
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                            .font(.system(size: 20))
                            .foregroundStyle(.tertiary)
                        Text("No image")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1))
            }
            Text(label)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(image.url.flatMap(pixelSize) ?? image.url?.lastPathComponent ?? "Empty well")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .task(id: image.url) {
            nsImage = image.url.flatMap(NSImage.init(contentsOf:))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }

    private var label: String {
        imageVariantLabel(image)
    }

    private func pixelSize(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(width) × \(height) px"
    }
}

private struct ColorWell: View {
    let color: AssetCatalog.Asset.Color

    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(nsColor: NSColor(
                    srgbRed: color.red,
                    green: color.green,
                    blue: color.blue,
                    alpha: color.alpha
                )))
                .frame(height: 120)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1))
                }
            Text(color.appearance == "dark" ? "Dark Appearance" : "Any Appearance")
                .font(.system(size: 11))
            Text("\(color.hex)  ·  \(rgbText)")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(color.appearance == "dark" ? "Dark Appearance" : "Any Appearance")
        .accessibilityValue(color.hex)
    }

    private var rgbText: String {
        let r = Int((min(max(color.red, 0), 1) * 255).rounded())
        let g = Int((min(max(color.green, 0), 1) * 255).rounded())
        let b = Int((min(max(color.blue, 0), 1) * 255).rounded())
        return "\(r), \(g), \(b)"
    }
}

private struct FileRow: View {
    let url: URL

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(url.lastPathComponent)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(byteCount)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
    }

    private var byteCount: String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return "" }
        return ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
    }
}

private struct CatalogInspector: View {
    let catalog: AssetCatalog
    let selection: CatalogSelection?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let asset = selectedAsset {
                    assetBody(asset)
                } else if let folder = selectedFolder {
                    folderBody(folder)
                } else {
                    PaneEmptyState(title: "Select an Asset", systemImage: "photo.on.rectangle.angled")
                }
            }
            .padding(.vertical, 6)
        }
        .background(.regularMaterial)
        .accessibilityIdentifier("assetCatalog.inspector")
    }

    private var selectedAsset: AssetCatalog.Asset? {
        guard case .asset(let id) = selection else { return nil }
        return catalog.root.asset(id: id)
    }

    private var selectedFolder: AssetCatalog.Folder? {
        guard case .folder(let id) = selection else { return nil }
        return catalog.root.folder(id: id)
    }

    private func assetBody(_ asset: AssetCatalog.Asset) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            section("Identity") {
                InspectorRow(label: "Name", value: asset.name)
                InspectorRow(label: "Type", value: asset.kind.rawValue)
                InspectorRow(label: "Folder", value: folderName(asset.url), truncation: .middle)
            }
            divider
            section("Variations") {
                if !asset.images.isEmpty {
                    ForEach(asset.images) { image in
                        CatalogVariantRow(
                            label: variantLabel(image),
                            value: image.url?.lastPathComponent ?? "No image",
                            detail: image.url.flatMap(pixelSize)
                        )
                    }
                } else if !asset.colors.isEmpty {
                    ForEach(asset.colors) { color in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color(nsColor: NSColor(
                                    srgbRed: color.red,
                                    green: color.green,
                                    blue: color.blue,
                                    alpha: color.alpha
                                )))
                                .frame(width: 18, height: 18)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.12))
                                }
                            Text(color.appearance == "dark" ? "Dark" : "Any")
                                .font(.system(size: 12))
                            Spacer(minLength: 8)
                            Text(color.hex)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .frame(minHeight: 26)
                    }
                } else if !asset.files.isEmpty {
                    ForEach(asset.files, id: \.self) { file in
                        InspectorRow(label: "", value: file.lastPathComponent, truncation: .middle)
                    }
                } else {
                    Text("No contents")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 26)
                }
            }
            divider
            section("File") {
                InspectorRow(label: "Path", value: asset.url.path, lines: 2, truncation: .middle)
            }
        }
    }

    private func folderBody(_ folder: AssetCatalog.Folder) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            section("Identity") {
                InspectorRow(label: "Name", value: folder.name)
                InspectorRow(label: "Type", value: folder.id.isEmpty ? "Asset Catalog" : "Folder")
                InspectorRow(label: "Items", value: "\(folder.allAssets.count)", monospacedDigits: true)
            }
            divider
            section("File") {
                InspectorRow(label: "Path", value: folder.url.path, lines: 2, truncation: .middle)
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.2))
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.3)
                .padding(.horizontal, 8)
                .frame(height: 26)
            content()
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
        }
    }

    private func folderName(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent()
        return parent.lastPathComponent.isEmpty ? "/" : parent.lastPathComponent
    }

    private func variantLabel(_ image: AssetCatalog.Asset.Image) -> String {
        imageVariantLabel(image)
    }

    private func pixelSize(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(width) × \(height) px"
    }
}

private func imageVariantLabel(_ image: AssetCatalog.Asset.Image) -> String {
    if let platform = image.platform {
        return [displayPlatform(platform), image.size].compactMap { $0 }.joined(separator: " · ")
    }
    let parts = [displayIdiom(image.idiom), image.scale, displayAppearance(image.appearance)].compactMap { $0 }
    return parts.isEmpty ? "Universal" : parts.joined(separator: " · ")
}

private func displayPlatform(_ value: String) -> String {
    switch value.lowercased() {
    case "ios": "iOS"
    case "ipados": "iPadOS"
    case "macos", "mac": "macOS"
    case "tvos", "tv": "tvOS"
    case "watchos": "watchOS"
    case "visionos": "visionOS"
    default: value.capitalized
    }
}

private func displayIdiom(_ value: String?) -> String? {
    guard let value else { return nil }
    switch value.lowercased() {
    case "universal": return "Universal"
    case "iphone": return "iPhone"
    case "ipad": return "iPad"
    case "mac": return "Mac"
    case "tv": return "TV"
    case "watch": return "Watch"
    case "vision": return "Vision"
    default: return value.capitalized
    }
}

private func displayAppearance(_ value: String?) -> String? {
    guard let value else { return nil }
    switch value.lowercased() {
    case "dark": return "Dark"
    case "light": return "Light"
    case "any": return "Any"
    default: return value.capitalized
    }
}

private struct CatalogVariantRow: View {
    let label: String
    let value: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Text(value)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(minHeight: 30)
    }
}

private struct Checkerboard: View {
    private let square: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: .textBackgroundColor).opacity(0.35)))
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var column = 0
                var x: CGFloat = 0
                while x < size.width {
                    if (row + column).isMultiple(of: 2) {
                        context.fill(Path(CGRect(x: x, y: y, width: square, height: square)), with: .color(.white.opacity(0.05)))
                    }
                    x += square
                    column += 1
                }
                y += square
                row += 1
            }
        }
        .drawingGroup()
    }
}

private extension AssetCatalog.Asset.Kind {
    var icon: String {
        switch self {
        case .image, .appIcon: "photo"
        case .color: "paintpalette"
        case .data: "doc"
        case .symbol: "square.on.circle"
        case .other: "shippingbox"
        }
    }
}
