// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "AuraKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(
            name: "AuraKit",
            targets: [
                "CamerasEntities",
                "CamerasDomain", "CamerasData",
                "CommonNetwork", "CommonFrigate", "CommonKeychain", "CommonPlayer", "CommonDesign", "CommonFiles",
                "SettingsDomain", "SettingsData",
                "CamerasPresentation", "SettingsPresentation",
                "EventsDomain", "EventsData", "EventsPresentation",
                "ExportsDomain", "ExportsData", "ExportsPresentation",
                "FeatureFlagsDomain", "FeatureFlagsData", "FeatureFlagsPresentation",
                "TimelineDomain", "TimelineData", "TimelinePresentation",
            ]
        ),
        // Test-only, like swift-snapshot-testing: linked by the app-hosted AuraTests target,
        // never by the app (it is deliberately not part of the "AuraKit" product above).
        .library(name: "TestDoubles", targets: ["TestDoubles"]),
    ],
    targets: [
        // Shared handwritten fakes (one public Fake per domain protocol) used by every test
        // target below and by the app-hosted snapshot tests. Not a test target so it can be
        // exported as a product; contains no tests.
        .target(
            name: "TestDoubles",
            dependencies: [
                "CamerasDomain", "CamerasEntities", "EventsDomain", "ExportsDomain", "SettingsDomain", "TimelineDomain",
                "CommonNetwork", "CommonKeychain",
            ],
            path: "Tests/TestDoubles"
        ),

        .target(name: "CamerasEntities", path: "Sources/Cameras/Entities"),

        .target(
            name: "CamerasDomain",
            dependencies: ["CamerasEntities", "SettingsDomain"],
            path: "Sources/Cameras/Domain"
        ),
        .testTarget(
            name: "CamerasDomainTests",
            dependencies: ["CamerasDomain", "CamerasEntities", "SettingsDomain", "TestDoubles"],
            path: "Tests/Cameras/DomainTests"
        ),

        .target(name: "CommonNetwork", path: "Sources/Common/Network"),
        .testTarget(
            name: "CommonNetworkTests",
            dependencies: ["CommonNetwork"],
            path: "Tests/Common/NetworkTests"
        ),

        .target(name: "FeatureFlagsDomain", path: "Sources/FeatureFlags/Domain"),
        .target(
            name: "FeatureFlagsData",
            dependencies: ["FeatureFlagsDomain", "CommonNetwork"],
            path: "Sources/FeatureFlags/Data"
        ),
        .target(
            name: "FeatureFlagsPresentation",
            dependencies: ["FeatureFlagsDomain"],
            path: "Sources/FeatureFlags/Presentation"
        ),
        .testTarget(
            name: "FeatureFlagsTests",
            dependencies: ["FeatureFlagsData", "FeatureFlagsDomain", "FeatureFlagsPresentation", "TestDoubles"],
            path: "Tests/FeatureFlags"
        ),

        .target(
            name: "CommonFrigate",
            dependencies: ["CommonNetwork"],
            path: "Sources/Common/Frigate"
        ),
        .testTarget(
            name: "CommonFrigateTests",
            dependencies: ["CommonFrigate", "CommonNetwork", "TestDoubles"],
            path: "Tests/Common/FrigateTests"
        ),

        .target(
            name: "CamerasData",
            dependencies: ["CamerasDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork"],
            path: "Sources/Cameras/Data"
        ),
        .testTarget(
            name: "CamerasDataTests",
            dependencies: ["CamerasData", "CamerasDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork", "TestDoubles"],
            path: "Tests/Cameras/DataTests"
        ),

        .target(
            name: "SettingsDomain",
            dependencies: ["CamerasEntities"],
            path: "Sources/Settings/Domain"
        ),
        .testTarget(
            name: "SettingsDomainTests",
            dependencies: ["SettingsDomain", "CamerasEntities", "TestDoubles"],
            path: "Tests/Settings/DomainTests"
        ),

        .target(name: "CommonKeychain", path: "Sources/Common/Keychain"),

        // The platform's own "where do you want this?" UI — the iOS share sheet and the macOS save
        // panel. A wrapper target so the `#if os` split stays out of feature code, exactly like
        // `CommonPlayer` holds the video one.
        .target(name: "CommonFiles", path: "Sources/Common/Files"),

        .target(name: "CommonPlayer", dependencies: ["CommonDesign"], path: "Sources/Common/Player"),
        .testTarget(
            name: "CommonPlayerTests",
            dependencies: ["CommonPlayer", "CommonDesign"],
            path: "Tests/Common/PlayerTests"
        ),

        // Aurora design system: colour catalog, bundled Urbanist (OFL) and the shared chrome
        // (backgrounds, sheets, chips, badges, gradient button, segmented control, track
        // vocabulary). Pure SwiftUI/CoreText; no feature or Frigate knowledge.
        .target(
            name: "CommonDesign",
            path: "Sources/Common/Design",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "CommonDesignTests",
            dependencies: ["CommonDesign"],
            path: "Tests/Common/DesignTests"
        ),

        // CommonFrigate/CommonNetwork joined when the connection gained a second address: choosing
        // between them means asking a Frigate server whether it answers, which is Data-layer work.
        .target(
            name: "SettingsData",
            dependencies: ["SettingsDomain", "CamerasEntities", "CommonFrigate", "CommonKeychain", "CommonNetwork"],
            path: "Sources/Settings/Data"
        ),
        .testTarget(
            name: "SettingsDataTests",
            dependencies: [
                "SettingsData", "SettingsDomain", "CamerasEntities",
                "CommonFrigate", "CommonKeychain", "CommonNetwork", "TestDoubles",
            ],
            path: "Tests/Settings/DataTests"
        ),

        .target(
            name: "CamerasPresentation",
            dependencies: ["CamerasDomain", "CamerasEntities", "SettingsDomain", "CommonPlayer", "CommonDesign"],
            path: "Sources/Cameras/Presentation"
        ),
        .testTarget(
            name: "CamerasPresentationTests",
            dependencies: ["CamerasPresentation", "CamerasDomain", "CamerasEntities", "SettingsDomain", "TestDoubles"],
            path: "Tests/Cameras/PresentationTests"
        ),

        .target(
            name: "SettingsPresentation",
            dependencies: ["SettingsDomain", "CamerasDomain", "CamerasEntities", "CommonDesign"],
            path: "Sources/Settings/Presentation"
        ),
        .testTarget(
            name: "SettingsPresentationTests",
            dependencies: ["SettingsPresentation", "SettingsDomain", "CamerasDomain", "CamerasEntities", "TestDoubles"],
            path: "Tests/Settings/PresentationTests"
        ),

        .target(
            name: "EventsDomain",
            dependencies: ["CamerasEntities"],
            path: "Sources/Events/Domain"
        ),
        .testTarget(
            name: "EventsDomainTests",
            dependencies: ["EventsDomain", "CamerasEntities", "TestDoubles"],
            path: "Tests/Events/DomainTests"
        ),

        .target(
            name: "EventsData",
            dependencies: ["EventsDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork"],
            path: "Sources/Events/Data"
        ),
        .testTarget(
            name: "EventsDataTests",
            dependencies: ["EventsData", "EventsDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork", "TestDoubles"],
            path: "Tests/Events/DataTests"
        ),

        .target(
            name: "EventsPresentation",
            dependencies: ["EventsDomain", "CamerasDomain", "CamerasEntities", "CommonPlayer", "CommonDesign"],
            path: "Sources/Events/Presentation"
        ),
        .testTarget(
            name: "EventsPresentationTests",
            dependencies: ["EventsPresentation", "EventsDomain", "CamerasDomain", "CamerasEntities", "TestDoubles"],
            path: "Tests/Events/PresentationTests"
        ),

        .target(
            name: "ExportsDomain",
            dependencies: ["CamerasEntities"],
            path: "Sources/Exports/Domain"
        ),
        .testTarget(
            name: "ExportsDomainTests",
            dependencies: ["ExportsDomain", "CamerasEntities", "TestDoubles"],
            path: "Tests/Exports/DomainTests"
        ),

        .target(
            name: "ExportsData",
            dependencies: ["ExportsDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork"],
            path: "Sources/Exports/Data"
        ),
        .testTarget(
            name: "ExportsDataTests",
            dependencies: ["ExportsData", "ExportsDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork", "TestDoubles"],
            path: "Tests/Exports/DataTests"
        ),

        .target(
            name: "ExportsPresentation",
            dependencies: ["ExportsDomain", "CamerasDomain", "CamerasEntities", "CommonDesign", "CommonFiles", "CommonPlayer"],
            path: "Sources/Exports/Presentation"
        ),
        .testTarget(
            name: "ExportsPresentationTests",
            dependencies: ["ExportsPresentation", "ExportsDomain", "CamerasDomain", "CamerasEntities", "CommonDesign", "TestDoubles"],
            path: "Tests/Exports/PresentationTests"
        ),

        .target(
            name: "TimelineDomain",
            dependencies: ["CamerasEntities"],
            path: "Sources/Timeline/Domain"
        ),
        .testTarget(
            name: "TimelineDomainTests",
            dependencies: ["TimelineDomain", "CamerasEntities", "TestDoubles"],
            path: "Tests/Timeline/DomainTests"
        ),

        .target(
            name: "TimelineData",
            dependencies: ["TimelineDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork"],
            path: "Sources/Timeline/Data"
        ),
        .testTarget(
            name: "TimelineDataTests",
            dependencies: ["TimelineData", "TimelineDomain", "CamerasEntities", "CommonFrigate", "CommonNetwork", "TestDoubles"],
            path: "Tests/Timeline/DataTests"
        ),

        .target(
            name: "TimelinePresentation",
            // ExportsDomain for the export-creation use case only — the range selector submits
            // from this screen. Presentation depends on the use case, never on ExportsData or the
            // repository behind it (issue #57).
            dependencies: [
                "TimelineDomain", "CamerasDomain", "CamerasEntities", "CamerasPresentation", "SettingsDomain",
                "ExportsDomain", "CommonPlayer", "CommonDesign",
            ],
            path: "Sources/Timeline/Presentation"
        ),
        .testTarget(
            name: "TimelinePresentationTests",
            dependencies: [
                "TimelinePresentation", "TimelineDomain", "CamerasDomain", "CamerasEntities",
                "SettingsDomain", "ExportsDomain", "CommonPlayer", "CommonDesign", "TestDoubles",
            ],
            path: "Tests/Timeline/PresentationTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
