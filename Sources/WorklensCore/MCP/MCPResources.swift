import Foundation

/// One entry of `resources/list` (#52).
public struct MCPResource: Sendable, Equatable {
    public var uri: String
    public var name: String
    public var title: String?
    public var description: String?
    public var mimeType: String

    public init(uri: String, name: String, title: String? = nil, description: String? = nil, mimeType: String = "text/markdown") {
        self.uri = uri
        self.name = name
        self.title = title
        self.description = description
        self.mimeType = mimeType
    }

    public var listEntry: JSONValue {
        var entry: [String: JSONValue] = ["uri": .string(uri), "name": .string(name), "mimeType": .string(mimeType)]
        if let title { entry["title"] = .string(title) }
        if let description { entry["description"] = .string(description) }
        return .object(entry)
    }
}

/// One entry of `resources/templates/list`: a URI with a `{placeholder}` a client fills in.
public struct MCPResourceTemplate: Sendable, Equatable {
    public var uriTemplate: String
    public var name: String
    public var title: String?
    public var description: String?
    public var mimeType: String

    public init(
        uriTemplate: String, name: String, title: String? = nil, description: String? = nil,
        mimeType: String = "text/markdown"
    ) {
        self.uriTemplate = uriTemplate
        self.name = name
        self.title = title
        self.description = description
        self.mimeType = mimeType
    }

    public var listEntry: JSONValue {
        var entry: [String: JSONValue] = [
            "uriTemplate": .string(uriTemplate), "name": .string(name), "mimeType": .string(mimeType),
        ]
        if let title { entry["title"] = .string(title) }
        if let description { entry["description"] = .string(description) }
        return .object(entry)
    }
}

/// The resources one server exposes (#52): a list, the templates behind it, and a reader. Pure
/// over its closures, so a test can hand in two fixed resources and drive the protocol.
public struct MCPResources: Sendable {
    public let templates: [MCPResourceTemplate]
    private let listing: @Sendable () throws -> [MCPResource]
    /// Nil text for a URI this server does not know.
    private let reader: @Sendable (String) throws -> String?
    private let mimeType: @Sendable (String) -> String

    public init(
        templates: [MCPResourceTemplate] = [],
        list: @escaping @Sendable () throws -> [MCPResource],
        read: @escaping @Sendable (String) throws -> String?,
        mimeType: @escaping @Sendable (String) -> String = { _ in "text/markdown" }
    ) {
        self.templates = templates
        self.listing = list
        self.reader = read
        self.mimeType = mimeType
    }

    public func listJSON() throws -> JSONValue {
        .object(["resources": .array(try listing().map(\.listEntry))])
    }

    public var templatesJSON: JSONValue {
        .object(["resourceTemplates": .array(templates.map(\.listEntry))])
    }

    /// `resources/read`. A URI nobody serves is the spec's "resource not found" error.
    public func readJSON(uri: String) throws -> JSONValue {
        guard let text = try reader(uri) else { throw JSONRPCError.resourceNotFound(uri) }
        return .object([
            "contents": .array([
                .object(["uri": .string(uri), "mimeType": .string(mimeType(uri)), "text": .string(text)]),
            ]),
        ])
    }
}
