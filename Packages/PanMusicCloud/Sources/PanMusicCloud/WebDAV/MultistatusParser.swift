import Foundation
import PanMusicCore

/// One `<D:response>` entry of a WebDAV `207 Multi-Status` body.
public struct PropfindItem: Hashable, Sendable {
    /// Raw (possibly percent-encoded) `href` of the resource.
    public var href: String
    public var isCollection: Bool
    public var contentLength: Int64?
    public var lastModified: Date?
    public var displayName: String?
}

/// Tolerant parser for WebDAV `multistatus` XML bodies.
///
/// Matches element *local names* so namespace prefixes (`D:`, `d:`, none)
/// all work across servers (Alist, Nextcloud, Synology, ...).
public final class MultistatusParser: NSObject, XMLParserDelegate {
    private var items: [PropfindItem] = []
    private var currentItem: PropfindItem?
    private var textBuffer = ""
    private var capturing: CaptureField?

    private enum CaptureField {
        case href
        case contentLength
        case lastModified
        case displayName
    }

    /// Parses `data` into response items; throws on malformed XML.
    public static func parse(_ data: Data) throws -> [PropfindItem] {
        let parser = XMLParser(data: data)
        let delegate = MultistatusParser()
        parser.delegate = delegate
        guard parser.parse(), parser.parserError == nil else {
            throw CloudProviderError.network(description: "Malformed PROPFIND response")
        }
        return delegate.items
    }

    // MARK: - XMLParserDelegate

    public func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = Self.localName(of: elementName)
        textBuffer = ""
        switch localName {
        case "response":
            currentItem = PropfindItem(
                href: "",
                isCollection: false,
                contentLength: nil,
                lastModified: nil,
                displayName: nil)
        case "collection":
            currentItem?.isCollection = true
        case "href":
            capturing = .href
        case "getcontentlength":
            capturing = .contentLength
        case "getlastmodified", "creationdate":
            capturing = .lastModified
        case "displayname":
            capturing = .displayName
        default:
            capturing = nil
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard capturing != nil else { return }
        textBuffer.append(string)
    }

    public func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = Self.localName(of: elementName)
        let text = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch localName {
        case "response":
            if let item = currentItem {
                items.append(item)
            }
            currentItem = nil
        case "href":
            currentItem?.href = text
            capturing = nil
        case "getcontentlength":
            currentItem?.contentLength = Int64(text)
            capturing = nil
        case "getlastmodified", "creationdate":
            currentItem?.lastModified = Self.parseDate(text)
            capturing = nil
        case "displayname":
            currentItem?.displayName = text.isEmpty ? nil : text
            capturing = nil
        default:
            break
        }
    }

    // MARK: - Helpers

    static func localName(of elementName: String) -> String {
        if let colon = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: colon)...])
        }
        return elementName
    }

    /// Parses RFC 1123 and ISO 8601 modification dates.
    static func parseDate(_ text: String) -> Date? {
        let rfc1123 = DateFormatter()
        rfc1123.locale = Locale(identifier: "en_US_POSIX")
        rfc1123.timeZone = TimeZone(identifier: "GMT")
        rfc1123.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = rfc1123.date(from: text) {
            return date
        }
        return ISO8601DateFormatter().date(from: text)
    }
}
