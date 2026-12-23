// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "PlannerUI", defaultLocalization: "en", platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PlannerUI", targets: ["PlannerUI"])],
    dependencies: [.package(path: "../PlannerData"), .package(path: "../PlannerCore"),
                   .package(path: "../PlannerCatalog"), .package(path: "../PlannerTransfer")],
    targets: [.target(name: "PlannerUI",
                      dependencies: ["PlannerData", "PlannerCore", "PlannerCatalog", "PlannerTransfer"],
                      exclude: ["CatalogPreview/README.txt"],
                      resources: [.process("Resources"), .copy("CatalogPreview/catalog-preview.json")]),
              .testTarget(name: "PlannerUITests",
                          dependencies: ["PlannerUI", "PlannerData", "PlannerCore", "PlannerCatalog", "PlannerTransfer"],
                          resources: [.process("Fixtures")])],
    swiftLanguageModes: [.v6]
)
