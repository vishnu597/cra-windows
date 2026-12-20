import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif

/// JSON keeps booleans distinct from numbers even though Foundation bridges both to NSNumber.
public enum JSONNumber {
    public static func isBoolean(_ number: NSNumber) -> Bool {
        #if canImport(CoreFoundation)
        return CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        // Swift's Windows Foundation does not expose the CoreFoundation module. Let its JSON
        // writer distinguish the underlying value; objCType alone also calls Int8 values "c".
        guard let data = try? JSONSerialization.data(withJSONObject: [number]) else { return false }
        return data == Data("[true]".utf8) || data == Data("[false]".utf8)
        #endif
    }

    /// Whether the number holds a floating-point value (a JSON 2.0 stays a double), not an integer.
    public static func isFloat(_ number: NSNumber) -> Bool {
        // Linux has a CoreFoundation module, but NSNumber doesn't bridge to CFNumber there.
        #if canImport(Darwin)
        return CFNumberIsFloatType(number)
        #else
        let type = String(cString: number.objCType)
        return type == "f" || type == "d"
        #endif
    }
}
