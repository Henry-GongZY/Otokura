import CryptoKit
import Foundation

/// WebDAV authentication flavors supported by the provider.
public enum WebDAVAuthMethod: String, Codable, CaseIterable, Hashable, Sendable {
    case none
    case basic
    case digest
}

/// Parsed `WWW-Authenticate: Digest ...` challenge parameters.
public struct DigestChallenge: Hashable, Sendable {
    public var realm: String
    public var nonce: String
    public var qop: String?
    public var algorithm: String?
    public var opaque: String?

    public init(realm: String, nonce: String, qop: String? = nil, algorithm: String? = nil, opaque: String? = nil) {
        self.realm = realm
        self.nonce = nonce
        self.qop = qop
        self.algorithm = algorithm
        self.opaque = opaque
    }
}

/// Request identity inputs for digest authentication.
public struct DigestRequestContext: Hashable, Sendable {
    public var method: String
    public var requestTarget: String
    public var username: String
    public var password: String

    public init(method: String, requestTarget: String, username: String, password: String) {
        self.method = method
        self.requestTarget = requestTarget
        self.username = username
        self.password = password
    }
}

/// RFC 7616 digest authentication helpers (MD5 and SHA-256).
public enum DigestAuth {
    /// Parses a `Digest k="v", ...` challenge header.
    public static func parseChallenge(_ header: String) -> DigestChallenge? {
        guard header.lowercased().hasPrefix("digest") else { return nil }
        let body = header.dropFirst("digest".count).trimmingCharacters(in: .whitespaces)
        let params = parseParameters(body)
        guard let realm = params["realm"], let nonce = params["nonce"] else { return nil }
        return DigestChallenge(
            realm: realm,
            nonce: nonce,
            qop: params["qop"],
            algorithm: params["algorithm"],
            opaque: params["opaque"])
    }

    /// Builds the `Authorization: Digest ...` header value for a request.
    public static func authorizationHeader(
        for context: DigestRequestContext,
        challenge: DigestChallenge,
        nonceCount: Int
    ) -> String {
        let ncValue = String(format: "%08x", nonceCount)
        let cnonce = makeCnonce()
        let response = expectedResponse(
            context: context,
            challenge: challenge,
            ncValue: ncValue,
            cnonce: cnonce)

        var parts: [String] = [
            "username=\"\(escape(context.username))\"",
            "realm=\"\(escape(challenge.realm))\"",
            "nonce=\"\(escape(challenge.nonce))\"",
            "uri=\"\(context.requestTarget)\"",
            "response=\"\(response)\"",
        ]
        if challenge.qop != nil {
            parts.append("qop=auth")
            parts.append("nc=\(ncValue)")
            parts.append("cnonce=\"\(cnonce)\"")
        }
        if let algorithm = challenge.algorithm {
            parts.append("algorithm=\(algorithm)")
        }
        if let opaque = challenge.opaque {
            parts.append("opaque=\"\(escape(opaque))\"")
        }
        return "Digest " + parts.joined(separator: ", ")
    }

    /// Computes the digest `response` value the server expects.
    public static func expectedResponse(
        context: DigestRequestContext,
        challenge: DigestChallenge,
        ncValue: String,
        cnonce: String
    ) -> String {
        let hash = hashFunction(for: challenge.algorithm)
        let ha1 = hash("\(context.username):\(challenge.realm):\(context.password)")
        let ha2 = hash("\(context.method):\(context.requestTarget)")
        if challenge.qop != nil {
            return hash("\(ha1):\(challenge.nonce):\(ncValue):\(cnonce):auth:\(ha2)")
        }
        return hash("\(ha1):\(challenge.nonce):\(ha2)")
    }

    // MARK: - Internals

    private static func hashFunction(for algorithm: String?) -> (String) -> String {
        if algorithm?.lowercased() == "sha-256" {
            return { value in
                SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
            }
        }
        return { value in
            Insecure.MD5.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    private static func makeCnonce() -> String {
        let bytes = (0..<8).map { _ in UInt8.random(in: 0...255) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Splits `k="v", k2=v2` respecting quoted commas.
    static func parseParameters(_ body: String) -> [String: String] {
        var params: [String: String] = [:]
        var current = ""
        var inQuotes = false
        var pieces: [String] = []
        for character in body {
            if character == "\"" {
                inQuotes.toggle()
                current.append(character)
            } else if character == ",", !inQuotes {
                pieces.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty {
            pieces.append(current)
        }
        for piece in pieces {
            let trimmed = piece.trimmingCharacters(in: .whitespaces)
            guard let equals = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<equals]).trimmingCharacters(in: .whitespaces).lowercased()
            var value = String(trimmed[trimmed.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            params[key] = value
        }
        return params
    }
}
