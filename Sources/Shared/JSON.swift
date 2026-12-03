import Foundation

/// JSON in and out of the socket, the web view and the sidecar files, without force-unwraps.
enum JSON {
    /// A JavaScript literal for `value`, safe to splice into code passed to `evaluateJavaScript`.
    static func literal(_ value: Any) -> String {
        guard let d = data(value), let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }

    /// Serialized `value` (an object, array or plain string/number), or nil after logging when it can't be encoded.
    static func data(_ value: Any) -> Data? {
        guard JSONSerialization.isValidJSONObject([value]) else {
            Log.app.error("value is not JSON-encodable: \(String(describing: type(of: value)), privacy: .public)")
            return nil
        }
        do { return try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) } catch {
            Log.app.error("JSON encoding failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// An Encodable model as a plain JSON value (dictionary / array), for building socket replies and web pushes.
    static func value<T: Encodable>(_ model: T) -> Any {
        do { return try JSONSerialization.jsonObject(with: JSONEncoder().encode(model), options: [.fragmentsAllowed]) } catch {
            Log.app.error("model encoding failed: \(String(describing: T.self), privacy: .public) \(error.localizedDescription, privacy: .public)")
            return NSNull()
        }
    }

    /// Decode a plain JSON value (as received from the web view or the socket) into a model.
    static func decode<T: Decodable>(_ type: T.Type, from value: Any?) -> T? {
        guard let value = value, JSONSerialization.isValidJSONObject([value]) else { return nil }
        do { return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])) } catch {
            Log.app.error("model decoding failed: \(String(describing: T.self), privacy: .public) \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
