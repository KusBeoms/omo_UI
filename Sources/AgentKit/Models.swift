import Foundation

public struct AgentModel: Identifiable, Equatable {
    public let modelID: String
    public let provider: String
    public let name: String
    public let supportsImages: Bool
    public let localEndpoint: String?
    public let levels: [String]

    public var id: String { "\(provider)/\(modelID)" }

    public init(modelID: String, provider: String, name: String, supportsImages: Bool, localEndpoint: String?, levels: [String]) {
        self.modelID = modelID
        self.provider = provider
        self.name = name
        self.supportsImages = supportsImages
        self.localEndpoint = localEndpoint
        self.levels = levels
    }
}

public struct ToolActivity: Equatable {
    public let id: String
    public var name: String
    public var input: String
    public var output: String
    public var done: Bool
    public var failed: Bool

    public init(id: String, name: String, input: String, output: String = "", done: Bool = false, failed: Bool = false) {
        self.id = id
        self.name = name
        self.input = input
        self.output = output
        self.done = done
        self.failed = failed
    }
}

public struct TranscriptItem: Identifiable, Equatable {
    public enum Kind: Equatable { case user, assistant, tool(ToolActivity), notice }
    public let id = UUID()
    public var kind: Kind
    public var text: String

    public init(kind: Kind, text: String = "") {
        self.kind = kind
        self.text = text
    }
}

public struct EngineDialog: Identifiable {
    public enum Kind: String { case select, confirm, input, editor, question }

    public let id: String
    public let kind: Kind
    public let title: String
    public let message: String
    public let options: [String]
    public let prefill: String
    public let placeholder: String
    public let secret: Bool

    public init(id: String, kind: Kind, title: String, message: String, options: [String], prefill: String, placeholder: String, secret: Bool) {
        self.id = id
        self.kind = kind
        self.title = title
        self.message = message
        self.options = options
        self.prefill = prefill
        self.placeholder = placeholder
        self.secret = secret
    }
}

public struct ContextUsage: Equatable {
    public let tokens: Int
    public let window: Int
    public let percent: Double

    public init(tokens: Int, window: Int, percent: Double) {
        self.tokens = tokens
        self.window = window
        self.percent = percent
    }
}
