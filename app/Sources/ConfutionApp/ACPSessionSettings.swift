import Foundation

struct ACPSessionSettings {
    var value: JSONValue = .null

    var configOptions: [JSONValue] {
        if case .array(let options) = value["configOptions"] { return options }
        return []
    }

    func option(category: String) -> JSONValue? {
        configOptions.first { $0["category"].stringValue == category }
    }

    static func choices(_ value: JSONValue) -> [AgentOption] {
        guard case .array(let options) = value else { return [] }
        return options.flatMap { option -> [AgentOption] in
            if let id = option["value"].stringValue {
                return [AgentOption(id: id, name: option["name"].stringValue ?? id)]
            }
            return choices(option["options"])
        }
    }

    var models: [AgentOption] {
        if let model = option(category: "model") { return Self.choices(model["options"]) }
        if case .array(let models) = value["models"]["availableModels"] {
            return models.compactMap {
                guard let id = $0["modelId"].stringValue else { return nil }
                return AgentOption(id: id, name: $0["name"].stringValue ?? id)
            }
        }
        return []
    }

    var efforts: [AgentOption] {
        option(category: "thought_level").map { Self.choices($0["options"]) } ?? []
    }

    mutating func merge(_ result: JSONValue) {
        guard case .object(let updated) = result else { return }
        var fields = value.objectValue ?? [:]
        fields.merge(updated) { _, new in new }
        value = .object(fields)
    }
}
