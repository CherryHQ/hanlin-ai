import Foundation
import Testing
import HLFoundation

@Test func nestedValuesPreserveIntegerPrecision() throws {
    let input = Data(#"{"args":[18446744073709551615,false,null,"x",1.25]}"#.utf8)
    let value = try JSONDecoder().decode(JSONValue.self, from: input)
    #expect(value == .object(["args": .array([.unsigned(.max), .bool(false), .null, .string("x"), .number(1.25)])]))
    let encoded = try JSONEncoder().encode(value)
    #expect(try JSONDecoder().decode(JSONValue.self, from: encoded) == value)
}
