import Foundation

/// Schema-only diagnostics: never emit decoding descriptions, values or unknown keys.
enum SATPlatformDecodeDiagnostics {
    static func fields(_ error: Error) -> [String: String] {
        var path: [CodingKey] = []
        var code = "decode_other"
        switch error {
        case DecodingError.keyNotFound(let key, let context): code = "decode_missing_key"; path = context.codingPath + [key]
        case DecodingError.typeMismatch(_, let context): code = "decode_type_mismatch"; path = context.codingPath
        case DecodingError.valueNotFound(_, let context): code = "decode_value_missing"; path = context.codingPath
        case DecodingError.dataCorrupted(let context): code = "decode_corrupted"; path = context.codingPath
        default: break
        }
        let schema: Set<String> = ["ok", "featureAccess", "workflows", "imagine", "build", "tenant", "plan", "status", "tenantId", "limits", "monthlyRequests", "baseMonthlyRequests", "storageBytes", "usage", "month", "day", "requests", "platformBillableRequests", "totalTokens", "workspaceAccess", "interactive", "seatTier", "role", "seatBilling", "purchased", "assigned", "lite", "core", "pro"]
        let field = path.prefix(8).map { key in key.intValue != nil ? "item" : schema.contains(key.stringValue) ? key.stringValue : "other" }.joined(separator: ".")
        return ["code": code, "field": field.isEmpty ? "root" : field]
    }
    static func bodyShape(_ data: Data) -> [String: String] {
        guard data.count <= 2_000_000 else { return ["bodyFormat":"over_diagnostic_limit"] }
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            let prefix = String(decoding: data.prefix(64), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["bodyFormat": prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html") ? "html" : "invalid_json"]
        }
        guard let object = value as? [String: Any] else { return ["bodyFormat": value is [Any] ? "json_array" : "json_scalar"] }
        var result = ["bodyFormat":"json_object"]
        for path in ["usage.month.requests", "usage.month.platformBillableRequests", "usage.month.totalTokens", "usage.day.requests", "usage.day.platformBillableRequests", "limits.monthlyRequests", "limits.baseMonthlyRequests", "limits.storageBytes", "seatBilling.purchased.lite", "seatBilling.purchased.core", "seatBilling.purchased.pro", "seatBilling.assigned.lite", "seatBilling.assigned.core", "seatBilling.assigned.pro"] {
            var entry: Any? = object
            for part in path.split(separator: ".") { entry = (entry as? [String: Any])?[String(part)] }
            if let number = entry as? NSNumber, number.doubleValue.isFinite, number.doubleValue.rounded(.towardZero) != number.doubleValue {
                result["numericField"] = path; result["numericIssue"] = "fractional_number"; break
            }
        }
        return result
    }

}
