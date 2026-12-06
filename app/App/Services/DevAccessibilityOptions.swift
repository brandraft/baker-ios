import SwiftUI

struct DevAccessibilityOptions {
    var dynamicTypeSize: DynamicTypeSize?
    var increaseContrast = false
    var reduceTransparency = false
    var scrollAnchor: DevProofScrollAnchor?

    static let standard = DevAccessibilityOptions()

    static func parse(_ arguments: [String]) -> DevAccessibilityOptions {
        DevAccessibilityOptions(
            dynamicTypeSize: value(after: "-dynamicType", in: arguments).flatMap(dynamicTypeSize(named:)),
            increaseContrast: boolValue(after: "-increaseContrast", in: arguments),
            reduceTransparency: boolValue(after: "-reduceTransparency", in: arguments),
            scrollAnchor: value(after: "-scrollAnchor", in: arguments).flatMap(DevProofScrollAnchor.init(rawValue:))
        )
    }

    private static func dynamicTypeSize(named value: String) -> DynamicTypeSize? {
        switch value.lowercased() {
        case "xsmall", "x-small":
            return .xSmall
        case "small":
            return .small
        case "medium":
            return .medium
        case "large":
            return .large
        case "xlarge", "x-large":
            return .xLarge
        case "xxlarge", "xx-large":
            return .xxLarge
        case "xxxlarge", "xxx-large":
            return .xxxLarge
        case "accessibility1", "accessibility-1":
            return .accessibility1
        case "accessibility2", "accessibility-2":
            return .accessibility2
        case "accessibility3", "accessibility-3":
            return .accessibility3
        case "accessibility4", "accessibility-4":
            return .accessibility4
        case "accessibility5", "accessibility-5":
            return .accessibility5
        default:
            return nil
        }
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag) else {
            return nil
        }

        let valueIndex = arguments.index(after: index)
        guard valueIndex < arguments.endIndex else {
            return nil
        }

        return arguments[valueIndex]
    }

    private static func boolValue(after flag: String, in arguments: [String]) -> Bool {
        guard let value = value(after: flag, in: arguments) else {
            return false
        }

        switch value.lowercased() {
        case "1", "true", "yes", "enabled":
            return true
        default:
            return false
        }
    }
}

enum DevProofScrollAnchor: String {
    case bottom, working, validation
    var viewID: String {
        switch self {
        case .bottom: return "native-proof-bottom"
        case .working: return "native-working-print"
        case .validation: return "native-onboarding-goal-validation-print"
        }
    }
}
