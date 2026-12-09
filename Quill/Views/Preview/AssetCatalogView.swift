import AppKit
import SwiftUI

struct AssetCatalogView: View {
    let url: URL

    @State private var catalog: AssetCatalog?
    @State private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("assetCatalog")
        .task(id: url) {
            catalog = await Task.detached(priority: .userInitiated) {
                AssetCatalog.load(url: url)
            }.value
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled")
                .foregroundStyle(.secondary)
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            if let catalog {
                Text("\(catalog.assetCount) assets")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            TextField("Filter", text: $filter)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .frame(width: 180)
                .accessibilityIdentifier("assetCatalog.filter")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        if let catalog {
            let groups = visibleGroups(in: catalog)
            if catalog.groups.isEmpty {
                PaneEmptyState(
                    title: "No Assets",
                    systemImage: "photo.on.rectangle.angled",
                    message: "This catalog has no image or color sets."
                )
            } else if groups.isEmpty {
                PaneEmptyState(title: "No Matches", systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.name.uppercased())
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 120, maximum: 170), spacing: 12)],
                                    alignment: .leading,
                                    spacing: 12
                                ) {
                                    ForEach(group.assets) { asset in
                                        AssetTile(asset: asset)
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func visibleGroups(in catalog: AssetCatalog) -> [AssetCatalog.Group] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return catalog.groups }
        return catalog.groups.compactMap { group in
            let assets = group.assets.filter {
                $0.name.lowercased().contains(query) || $0.kind.rawValue.lowercased().contains(query)
            }
            return assets.isEmpty ? nil : AssetCatalog.Group(id: group.id, name: group.name, assets: assets)
        }
    }
}

private struct AssetTile: View {
    let asset: AssetCatalog.Asset

    @State private var image: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            preview
                .frame(height: 96)
                .frame(maxWidth: .infinity)
            Text(asset.name)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .help(asset.url.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(asset.name), \(asset.kind.rawValue)")
        .accessibilityIdentifier("assetCatalog.tile.\(asset.name)")
        .task(id: asset.previewURL) {
            image = asset.previewURL.flatMap(NSImage.init(contentsOf:))
        }
    }

    @ViewBuilder
    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.16))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06))
                }

            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(8)
            } else if let color = asset.colors.first {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: NSColor(
                        srgbRed: color.red,
                        green: color.green,
                        blue: color.blue,
                        alpha: color.alpha
                    )))
                    .padding(12)
            } else {
                Image(systemName: asset.kind.icon)
                    .font(.system(size: 24))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var subtitle: String {
        if let color = asset.colors.first {
            return color.hex
        }
        if asset.kind == .data {
            return "\(asset.files.count) files"
        }
        if asset.images.count > 1 {
            return "\(asset.kind.rawValue) · \(asset.images.count) images"
        }
        return asset.kind.rawValue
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
