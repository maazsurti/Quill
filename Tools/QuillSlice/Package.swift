import PackageDescription

let package = Package(
    name: "QuillSliceDemo",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(name: "QuillSliceDemo", targets: ["QuillSliceDemo"])
    ],
    targets: [
        .target(
            name: "QuillSliceDemo",
            path: "Example"
        )
    ]
)
