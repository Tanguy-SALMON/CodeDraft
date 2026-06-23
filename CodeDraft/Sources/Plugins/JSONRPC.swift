// JSONRPC.swift — Foundation-only JSON-RPC 2.0 types + Content-Length framing
// Part of the CodeDraft plugin protocol core (PRP 32).
// NO AppKit / SwiftUI / Combine — compiles with plain swiftc.

import Foundation

// MARK: - JSONValue

/// Represents any JSON value. Codable, Sendable, Equatable.
enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

// MARK: JSONValue — Ergonomic accessors

extension JSONValue {
    var stringValue: String? {
        if case .string(let str) = self { return str }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let num) = self { return num }
        return nil
    }

    var intValue: Int? {
        if case .number(let num) = self {
            let integer = Int(num)
            // Only return when the double is exactly representable as Int
            return Double(integer) == num ? integer : nil
        }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let flag) = self { return flag }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let arr) = self { return arr }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let obj) = self { return obj }
        return nil
    }

    subscript(_ key: String) -> JSONValue? {
        objectValue?[key]
    }
}

// MARK: JSONValue — Codable

extension JSONValue: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let flag = try? container.decode(Bool.self) {
            self = .bool(flag)
        } else if let num = try? container.decode(Double.self) {
            self = .number(num)
        } else if let str = try? container.decode(String.self) {
            self = .string(str)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unrecognised JSON token"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
            case .null:
                try container.encodeNil()
            case .bool(let flag):
                try container.encode(flag)
            case .number(let num):
                try container.encode(num)
            case .string(let str):
                try container.encode(str)
            case .array(let arr):
                try container.encode(arr)
            case .object(let obj):
                try container.encode(obj)
        }
    }
}

// MARK: - JSONRPCID

/// The `id` field in a JSON-RPC message — either an integer or a string.
enum JSONRPCID: Codable, Sendable, Hashable {
    case int(Int)
    case string(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let integer = try? container.decode(Int.self) {
            self = .int(integer)
        } else if let str = try? container.decode(String.self) {
            self = .string(str)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "JSONRPCID must be Int or String"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
            case .int(let integer):
                try container.encode(integer)
            case .string(let str):
                try container.encode(str)
        }
    }
}

// MARK: - JSONRPCError

/// A JSON-RPC error object. Conforms to `Error` so it can be thrown directly.
struct JSONRPCError: Codable, Sendable, Error {
    let code: Int
    let message: String
    let data: JSONValue?

    init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    // Standard pre-defined error codes (JSON-RPC 2.0 spec).
    static let parseError     = -32700
    static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams  = -32602
    static let internalError  = -32603

    // Host-defined range (server errors: -32000 to -32099).
    static let capabilityDenied = -32000
    static let staleVersion     = -32001
}

// MARK: - JSONRPCRequest

/// A JSON-RPC 2.0 request (expects a response).
struct JSONRPCRequest: Codable, Sendable {
    let jsonrpc: String
    let id: JSONRPCID
    let method: String
    let params: JSONValue?

    init(id: JSONRPCID, method: String, params: JSONValue? = nil) {
        self.jsonrpc = "2.0"
        self.id = id
        self.method = method
        self.params = params
    }

    // Custom CodingKeys so `jsonrpc` defaults to "2.0" when absent in older messages.
    private enum CodingKeys: String, CodingKey {
        case jsonrpc, id, method, params
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        jsonrpc = (try? container.decode(String.self, forKey: .jsonrpc)) ?? "2.0"
        id      = try container.decode(JSONRPCID.self, forKey: .id)
        method  = try container.decode(String.self, forKey: .method)
        params  = try container.decodeIfPresent(JSONValue.self, forKey: .params)
    }
}

// MARK: - JSONRPCNotification

/// A JSON-RPC 2.0 notification (no response expected — no `id`).
struct JSONRPCNotification: Codable, Sendable {
    let jsonrpc: String
    let method: String
    let params: JSONValue?

    init(method: String, params: JSONValue? = nil) {
        self.jsonrpc = "2.0"
        self.method = method
        self.params = params
    }

    private enum CodingKeys: String, CodingKey {
        case jsonrpc, method, params
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        jsonrpc = (try? container.decode(String.self, forKey: .jsonrpc)) ?? "2.0"
        method  = try container.decode(String.self, forKey: .method)
        params  = try container.decodeIfPresent(JSONValue.self, forKey: .params)
    }
}

// MARK: - JSONRPCResponse

/// A JSON-RPC 2.0 response (always carries an `id`).
struct JSONRPCResponse: Codable, Sendable {
    let jsonrpc: String
    let id: JSONRPCID
    let result: JSONValue?
    let error: JSONRPCError?

    init(id: JSONRPCID, result: JSONValue) {
        self.jsonrpc = "2.0"
        self.id = id
        self.result = result
        self.error = nil
    }

    init(id: JSONRPCID, error: JSONRPCError) {
        self.jsonrpc = "2.0"
        self.id = id
        self.result = nil
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case jsonrpc, id, result, error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        jsonrpc = (try? container.decode(String.self, forKey: .jsonrpc)) ?? "2.0"
        id      = try container.decode(JSONRPCID.self, forKey: .id)
        result  = try container.decodeIfPresent(JSONValue.self, forKey: .result)
        error   = try container.decodeIfPresent(JSONRPCError.self, forKey: .error)
    }
}

// MARK: - JSONRPCMessage

/// Union type returned by the decode helper. Use this at the transport layer.
enum JSONRPCMessage: Sendable {
    case request(JSONRPCRequest)
    case notification(JSONRPCNotification)
    case response(JSONRPCResponse)
}

extension JSONRPCMessage {
    // MARK: Decode

    /// Inspect the raw JSON to decide which message type this is, then decode.
    ///
    /// Rules:
    ///   - Has `id`  + `method`           → request
    ///   - Has `method`   (no `id`)        → notification
    ///   - Has `id`  + (`result`|`error`)  → response
    static func decode(_ data: Data) throws -> JSONRPCMessage {
        // First pass: peek at the keys present.
        guard let raw = try? JSONDecoder().decode([String: JSONValue].self, from: data) else {
            throw JSONRPCError(code: JSONRPCError.parseError, message: "Invalid JSON")
        }

        let hasID     = raw["id"] != nil
        let hasMethod = raw["method"] != nil

        if hasID && hasMethod {
            let req = try JSONDecoder().decode(JSONRPCRequest.self, from: data)
            return .request(req)
        } else if hasMethod {
            let note = try JSONDecoder().decode(JSONRPCNotification.self, from: data)
            return .notification(note)
        } else if hasID {
            let resp = try JSONDecoder().decode(JSONRPCResponse.self, from: data)
            return .response(resp)
        } else {
            throw JSONRPCError(code: JSONRPCError.invalidRequest,
                               message: "Cannot determine message type")
        }
    }

    // MARK: Encode helpers

    static func encode(_ request: JSONRPCRequest) throws -> Data {
        try JSONEncoder().encode(request)
    }

    static func encode(_ notification: JSONRPCNotification) throws -> Data {
        try JSONEncoder().encode(notification)
    }

    static func encode(_ response: JSONRPCResponse) throws -> Data {
        try JSONEncoder().encode(response)
    }
}

// MARK: - Framing

/// Content-Length framing, compatible with the Language Server Protocol wire format.
///
/// Frame format:
/// ```
/// Content-Length: <byte-count>\r\n
/// \r\n
/// <body bytes>
/// ```
enum Framing {

    /// Wrap `payload` in a `Content-Length` header frame.
    /// Content-Length is the **byte count** of `payload`, not character count.
    static func encode(_ payload: Data) -> Data {
        let header = "Content-Length: \(payload.count)\r\n\r\n"
        var result = Data(header.utf8)
        result.append(payload)
        return result
    }

    // MARK: FrameReader

    /// Stateful, streaming buffer that reassembles framed messages from a byte stream.
    ///
    /// Handles:
    /// - Partial header delivery
    /// - Partial body delivery
    /// - Multiple frames in a single append
    /// - Bodies that contain `\r\n\r\n`
    /// - Multibyte UTF-8 / emoji (operates on raw `Data`, never splits sequences)
    /// - Case-insensitive `Content-Length` header
    /// - Extra headers between `Content-Length` and the blank line
    final class FrameReader {
        private var buffer = Data()

        // The double-CRLF separator as bytes.
        private static let separator: [UInt8] = [0x0D, 0x0A, 0x0D, 0x0A]

        init() {}

        /// Append new bytes received from the transport.
        func append(_ data: Data) {
            buffer.append(data)
        }

        /// Returns the next complete frame body, or `nil` if the buffer doesn't yet
        /// contain a full frame. Call repeatedly until `nil` to drain all frames.
        func next() -> Data? {
            // Find the header/body boundary: first occurrence of \r\n\r\n.
            guard let sepRange = findSeparator(in: buffer) else {
                return nil   // Header not complete yet.
            }

            // Extract and parse the header block (bytes before the separator).
            let headerData = buffer[buffer.startIndex ..< sepRange.lowerBound]
            guard let headerString = String(data: headerData, encoding: .utf8),
                  let bodyLength = parseContentLength(from: headerString),
                  bodyLength >= 0
            else {
                // Malformed header (or a negative/garbage Content-Length from a misbehaving
                // plugin) — skip past the separator and try the next frame rather than feeding
                // a negative offset into `index(offsetBy:)`, which would trap.
                buffer.removeSubrange(buffer.startIndex ..< sepRange.upperBound)
                return next()
            }

            // Check we have the full body.
            let bodyStart = sepRange.upperBound
            let bodyEnd   = buffer.index(bodyStart, offsetBy: bodyLength, limitedBy: buffer.endIndex)
            guard let end = bodyEnd, end <= buffer.endIndex else {
                return nil   // Body not complete yet.
            }

            // Extract the body, trim the consumed bytes.
            let body = buffer[bodyStart ..< end]
            buffer.removeSubrange(buffer.startIndex ..< end)
            return Data(body)
        }

        // MARK: Private helpers

        /// Search for the first occurrence of \r\n\r\n in `data`.
        private func findSeparator(in data: Data) -> Range<Data.Index>? {
            let sep = Self.separator
            guard data.count >= sep.count else { return nil }

            let searchEnd = data.index(data.endIndex, offsetBy: -sep.count + 1, limitedBy: data.startIndex) ?? data.startIndex

            for idx in data.startIndex ..< searchEnd where data[idx] == sep[0] {
                let candidateEnd = data.index(idx, offsetBy: sep.count, limitedBy: data.endIndex)
                guard let end = candidateEnd else { continue }
                if Data(data[idx ..< end]) == Data(sep) {
                    return idx ..< end
                }
            }
            return nil
        }

        /// Parse `Content-Length: <n>` from a header block string.
        /// Case-insensitive; ignores other headers on other lines.
        private func parseContentLength(from header: String) -> Int? {
            for line in header.components(separatedBy: "\r\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                // Case-insensitive prefix check.
                let lower = trimmed.lowercased()
                if lower.hasPrefix("content-length:") {
                    let value = trimmed
                        .dropFirst("content-length:".count)
                        .trimmingCharacters(in: .whitespaces)
                    return Int(value)
                }
            }
            return nil
        }
    }
}
