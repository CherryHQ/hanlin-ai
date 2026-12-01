import HLTools
import Testing

@Test func toolErrorsIdentifyFieldsAndAllowACorrectedCall() {
    let schema = ToolArgumentSchema(parameters: [
        "type": "object", "required": ["mode", "labels"],
        "properties": ["mode": ["type": "string", "enum": ["text", "sql"]],
                       "labels": ["type": "array", "items": ["type": "string"]],
                       "count": ["type": "integer"], "value": ["type": "number"]]
    ])
    #expect(schema.violation(in: #"{"labels":[]}"#)?.contains("$.mode") == true)
    #expect(schema.violation(in: #"{"mode":"js","labels":[]}"#)?.contains("text, sql") == true)
    #expect(schema.violation(in: #"{"mode":"sql","labels":["a",1]}"#)?.contains("$.labels[1]") == true)
    for bad in ["true", "false", "1.5", "null", #""1""#] {
        #expect(schema.violation(in: "{\"mode\":\"sql\",\"labels\":[],\"count\":" + bad + "}") != nil)
    }
    #expect(schema.violation(in: #"{"mode":"sql","labels":[],"value":true}"#) != nil)
    #expect(schema.violation(in: #"{"mode":"sql","labels":["a"],"count":1.0,"value":-0.5,"extra":1}"#) == nil)
}

@Test func datesAndTimesFollowTheAdvertisedFormat() {
    let schema = ToolArgumentSchema(parameters: [
        "type": "object", "properties": ["day": ["type": "string", "format": "date"],
                                         "time": ["type": "string", "format": "date-time"]]
    ])
    #expect(schema.violation(in: #"{"day":"2024-02-29","time":"2024-02-29T15:23:12.05+08:00"}"#) == nil)
    for bad in [#"{"day":"2026-02-29"}"#, #"{"time":"2024-02-29T15:23:12"}"#,
                #"{"time":"2024-02-29T30:23:12Z"}"#, #"{"day":"2024-2-9"}"#] {
        #expect(schema.violation(in: bad) != nil)
    }
}

@Test func advertisedToolsValidateNestedArgumentsAndRespectSettings() throws {
    func catalog(_ definitions: [[String: Any]]) throws -> [String: ToolArgumentSchema] {
        var schemas: [String: ToolArgumentSchema] = [:]
        for definition in definitions {
            let function = try #require(definition["function"] as? [String: Any])
            let name = try #require(function["name"] as? String)
            let parameters = try #require(function["parameters"] as? [String: Any])
            #expect(schemas[name] == nil)
            schemas[name] = ToolArgumentSchema(parameters: parameters)
        }
        return schemas
    }
    let tools = try catalog(buildMemoryTools())
    let route = try #require(tools["get_route"])
    #expect(route.violation(in: #"{"start":{"latitude":5},"end":{"latitude":1,"longitude":2},"mode":"walking"}"#)?.contains("$.start.longitude") == true)
    #expect(route.violation(in: #"{"start":{"latitude":5,"longitude":0},"end":{"latitude":1,"longitude":2},"mode":"walking"}"#) == nil)
    let memory = try #require(tools["save_memory"])
    #expect(memory.violation(in: #"{"content":12}"#) != nil)
    #expect(memory.violation(in: #"{"content":"hello"}"#) == nil)
    #expect(memory.violation(in: #"{"content":"hello","confidence":1.1}"#) != nil)
    #expect(memory.violation(in: #"{"content":"hello","confidence":-0.1}"#) != nil)
    #expect(memory.violation(in: #"{"content":"hello","confidence":0,"category":"fact"}"#) == nil)
    let limited = try catalog(buildMemoryTools(memoryEnabled: false, mapEnabled: false))
    #expect(limited["save_memory"] == nil && limited["get_route"] == nil && limited["query_weather"] != nil)
}
