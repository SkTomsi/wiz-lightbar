// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "WizBar", platforms: [.macOS("26.0")], products: [.executable(name: "WizBar", targets: ["WizBar"])], targets: [.executableTarget(name: "WizBar"), .testTarget(name: "WizBarTests", dependencies: ["WizBar"])], swiftLanguageModes: [.v5])
