import Foundation
import RimeEngine

public final class WebDAVClient: Sendable {
    public enum WebDAVError: Error, LocalizedError {
        case invalidURL
        case invalidResponse
        case notAuthenticated
        case fileTooLarge
        case serverError(statusCode: Int)

        public var errorDescription: String? {
            switch self {
            case .invalidURL: return "服务器地址无效。"
            case .fileTooLarge: return "同步文件超出 64 MB 限制。"
            case .invalidResponse: return "服务器返回了无法识别的目录信息。"
            case .notAuthenticated: return "用户名或密码不正确。"
            case .serverError(let code): return "服务器响应异常（HTTP \(code)）。"
            }
        }
    }

    public struct Entry: Sendable, Equatable {
        public let name: String
        public let isDirectory: Bool
    }

    private let credentials: WebDAVCredentials
    private let session: URLSession

    public init(credentials: WebDAVCredentials, requestTimeout: TimeInterval = 120, resourceTimeout: TimeInterval = 300) {
        self.credentials = credentials
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    deinit {
        session.invalidateAndCancel()
    }

    private var authHeader: String {
        let data = Data("\(credentials.username):\(credentials.password)".utf8)
        return "Basic \(data.base64EncodedString())"
    }

    static func isSafeRelativePath(_ path: String) -> Bool {
        RimeSyncFiles.isSafeRelativePath(path, allowHidden: true)
    }

    func makeURL(relativePath: String) -> URL? {
        guard Self.isSafeRelativePath(relativePath),
              let base = WebDAVCredentials.httpsURL(credentials.normalizedBaseURL) else { return nil }
        return relativePath.split(separator: "/").reduce(base) {
            $0.appendingPathComponent(String($1))
        }
    }

    private func authorized(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        return request
    }

    private func validate(_ response: URLResponse, accepted: (Int) -> Bool) throws {
        guard let http = response as? HTTPURLResponse else {
            throw WebDAVError.serverError(statusCode: -1)
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw WebDAVError.notAuthenticated
        }
        guard accepted(http.statusCode) else {
            throw WebDAVError.serverError(statusCode: http.statusCode)
        }
    }

    private func perform(_ request: URLRequest, accepted: (Int) -> Bool) async throws -> Data {
        let (data, response) = try await session.data(for: authorized(request))
        try validate(response, accepted: accepted)
        return data
    }

    private func validateFileSize(_ file: URL) throws {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 64 * 1024 * 1024 else { throw WebDAVError.fileTooLarge }
    }

    public func listDirectory(relativePath: String) async throws -> [Entry] {
        guard let url = makeURL(relativePath: relativePath) else {
            throw WebDAVError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("""
        <?xml version="1.0"?>
        <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>
        """.utf8)

        let data = try await perform(request) { (200..<300).contains($0) }
        return try PROPFINDParser(data: data, basePath: url.path, baseAbsoluteURL: url).parse()
    }

    public func download(relativePath: String, to file: URL) async throws {
        guard let url = makeURL(relativePath: relativePath) else {
            throw WebDAVError.invalidURL
        }
        let (temporary, response) = try await session.download(for: authorized(URLRequest(url: url)))
        defer { try? FileManager.default.removeItem(at: temporary) }
        try validate(response) { $0 == 200 }
        try validateFileSize(temporary)
        try FileManager.default.moveItem(at: temporary, to: file)
    }

    public func upload(relativePath: String, file: URL) async throws {
        guard let url = makeURL(relativePath: relativePath) else {
            throw WebDAVError.invalidURL
        }
        try validateFileSize(file)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.upload(for: authorized(request), fromFile: file)
        try validate(response) { (200..<300).contains($0) }
    }

    public func createDirectory(relativePath: String) async throws {
        guard let url = makeURL(relativePath: relativePath) else {
            throw WebDAVError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "MKCOL"
        _ = try await perform(request) { $0 == 405 || (200..<300).contains($0) }
    }
}

final class PROPFINDParser: NSObject, XMLParserDelegate {
    private enum Element {
        case multistatus, response, href, status, propstat, prop, resourcetype, collection, other

        init(name: String, namespaceURI: String?) {
            guard namespaceURI == "DAV:" else { self = .other; return }
            switch name {
            case "multistatus": self = .multistatus
            case "response": self = .response
            case "href": self = .href
            case "status": self = .status
            case "propstat": self = .propstat
            case "prop": self = .prop
            case "resourcetype": self = .resourcetype
            case "collection": self = .collection
            default: self = .other
            }
        }
    }

    private let parser: XMLParser
    private let basePath: String
    private let baseAbsoluteURL: URL

    private var stack: [Element] = []
    private var sawMultiStatus = false
    private var text = ""
    private var href = ""
    private var responseStatus: Int?
    private var propertyStatus: Int?
    private var propertyIsCollection: Bool?
    private var isCollection: Bool?
    private var propertyFailure: Int?
    private var listingError: WebDAVClient.WebDAVError?
    private var entries: [WebDAVClient.Entry] = []

    convenience init(xml: String, basePath: String, baseAbsoluteURL: URL) {
        self.init(data: Data(xml.utf8), basePath: basePath, baseAbsoluteURL: baseAbsoluteURL)
    }

    init(data: Data, basePath: String, baseAbsoluteURL: URL) {
        self.parser = XMLParser(data: data)
        self.basePath = basePath
        self.baseAbsoluteURL = baseAbsoluteURL
        super.init()
        self.parser.shouldProcessNamespaces = true
        self.parser.delegate = self
    }

    func parse() throws -> [WebDAVClient.Entry] {
        let parsed = parser.parse()
        if let listingError { throw listingError }
        guard parsed, sawMultiStatus else { throw WebDAVClient.WebDAVError.invalidResponse }
        return entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        let element = Element(name: elementName, namespaceURI: namespaceURI)
        stack.append(element)
        switch (stack.count, element) {
        case (1, .multistatus):
            sawMultiStatus = true
        case (2, .response) where stack[0] == .multistatus:
            href = ""
            responseStatus = nil
            isCollection = nil
            propertyFailure = nil
        case (3, .propstat) where stack[1] == .response:
            propertyStatus = nil
            propertyIsCollection = nil
        case (5, .resourcetype) where stack[2] == .propstat && stack[3] == .prop:
            propertyIsCollection = false
        case (6, .collection) where stack[4] == .resourcetype:
            propertyIsCollection = true
        case (3, .href) where stack[1] == .response,
             (3, .status) where stack[1] == .response,
             (4, .status) where stack[2] == .propstat:
            text = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if stack.last == .href || stack.last == .status { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        defer { stack.removeLast() }
        guard let element = stack.last else { return }
        switch (stack.count, element) {
        case (3, .href) where stack[1] == .response:
            href = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case (3, .status) where stack[1] == .response:
            responseStatus = statusCode()
        case (4, .status) where stack[2] == .propstat:
            propertyStatus = statusCode()
        case (3, .propstat) where stack[1] == .response:
            if let propertyIsCollection {
                if let propertyStatus, (200..<300).contains(propertyStatus) {
                    isCollection = propertyIsCollection
                } else {
                    propertyFailure = propertyStatus ?? -1
                }
            }
        case (2, .response) where stack[0] == .multistatus:
            guard let name = relativeName(fromHref: href) else { return }
            if let responseStatus, !(200..<300).contains(responseStatus) {
                if responseStatus == -1 || (responseStatus == 404 && !name.isEmpty) {
                    listingError = .invalidResponse
                } else {
                    listingError = .serverError(statusCode: responseStatus)
                }
            } else if let isCollection {
                if !name.isEmpty { entries.append(.init(name: name, isDirectory: isCollection)) }
            } else if let propertyFailure, propertyFailure != -1 {
                listingError = propertyFailure == 404 ? .invalidResponse : .serverError(statusCode: propertyFailure)
            } else {
                listingError = .invalidResponse
            }
            if listingError != nil { parser.abortParsing() }
        default:
            break
        }
    }

    private func statusCode() -> Int {
        let fields = text.split(whereSeparator: \.isWhitespace)
        guard fields.count >= 2, fields[0].hasPrefix("HTTP/"),
              let code = Int(fields[1]), (100...599).contains(code) else { return -1 }
        return code
    }

    private func relativeName(fromHref href: String) -> String? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed, relativeTo: baseAbsoluteURL.appendingPathComponent(""))?.absoluteURL,
              url.host == baseAbsoluteURL.host else { return nil }
        let base = basePath.hasSuffix("/") ? basePath : basePath + "/"
        let path = url.path
        if path == basePath || path == base { return "" }
        guard path.hasPrefix(base) else { return nil }
        let name = String(path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard WebDAVClient.isSafeRelativePath(name), !name.contains("/") else { return nil }
        return name
    }
}
