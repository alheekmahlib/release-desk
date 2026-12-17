import Foundation
import Testing
@testable import ReleaseKit

private let settings = """
Command line invocation:
    /usr/bin/xcodebuild -project ios/Runner.xcodeproj -alltargets -showBuildSettings -json
[
  {"target": "Runner", "buildSettings": {"FULL_PRODUCT_NAME": "Runner.app",
    "CODE_SIGN_ENTITLEMENTS": "Runner/Runner.entitlements", "SRCROOT": "/work/app/ios"}},
  {"target": "RunnerTests", "buildSettings": {"FULL_PRODUCT_NAME": "RunnerTests.xctest", "SRCROOT": "/work/app/ios"}},
  {"target": "Widget", "buildSettings": {"FULL_PRODUCT_NAME": "Widget.appex",
    "CODE_SIGN_ENTITLEMENTS": "Widget.entitlements", "SRCROOT": "/work/app/ios"}},
  {"target": "Share", "buildSettings": {"FULL_PRODUCT_NAME": "Share.appex",
    "CODE_SIGN_ENTITLEMENTS": "/elsewhere/Share.entitlements", "SRCROOT": "/work/app/ios"}},
  {"target": "Plain", "buildSettings": {"FULL_PRODUCT_NAME": "Plain.appex", "SRCROOT": "/work/app/ios"}}
]
"""

@Test func extensionsMapToTheirOwnEntitlements() {
    let map = ExtensionEntitlements.parse(settings)
    #expect(map["Widget.appex"]?.path == "/work/app/ios/Widget.entitlements")
    #expect(map["Share.appex"]?.path == "/elsewhere/Share.entitlements")
    #expect(map["Plain.appex"] == nil, "a target with no entitlements file stays unsigned-for-entitlements")
    #expect(map["Runner.app"] == nil, "the app is signed with the recipe's file")
    #expect(map.count == 2)
}

@Test func unreadableSettingsGiveNoEntitlements() {
    #expect(ExtensionEntitlements.parse("xcodebuild: error: no project").isEmpty)
}

@Test func workflowSignsEachExtensionWithItsEntitlements() {
    let y = CloudWorkflow.yaml(projectDir: "mobile", recipe: IOSRecipe(), teamID: "ABCDE12345", flutterVersion: "3.50.0")
    #expect(y.contains("-alltargets -configuration Release -showBuildSettings -json"))
    #expect(y.contains(#"codesign -f -s - --entitlements "$ENT" "$f""#))
    #expect(!y.contains(#""$APP"/PlugIns/*.appex; do"# + "\n" + #"                    [ -e "$f" ] && codesign -f -s - "$f""#))
}
