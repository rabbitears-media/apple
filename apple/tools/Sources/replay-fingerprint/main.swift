// Prints the request shapes the server replays from a client's action
// queue, as a spec declares them, hashed: for each operation marked
// x-replayable, its id, method, path, parameters and request body, every
// $ref resolved, without the prose (description, summary, title, examples).
// Two specs whose replayed requests a client builds alike hash alike.
// Usage: replay-fingerprint <openapi.yaml>
import CryptoKit
import Foundation
import Yams

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: replay-fingerprint <openapi.yaml>\n".utf8))
    exit(64)
}
let text = try String(contentsOfFile: arguments[1], encoding: .utf8)
guard let spec = try Yams.load(yaml: text) as? [String: Any], let paths = spec["paths"] as? [String: Any] else {
    FileHandle.standardError.write(Data("\(arguments[1]) is not an OpenAPI document\n".utf8))
    exit(65)
}

let prose: Set<String> = ["description", "summary", "title", "example", "examples", "x-deprecated-reason"]
let methods = ["get", "put", "post", "delete", "patch"]

func target(_ ref: String) -> Any? {
    guard ref.hasPrefix("#/") else { return nil }
    return ref.dropFirst(2).split(separator: "/").reduce(spec as Any?) { node, part in
        (node as? [String: Any])?[String(part).replacingOccurrences(of: "~1", with: "/")]
    }
}

/// `node` with every $ref replaced by what it names; a ref met again inside itself stays a ref.
func resolved(_ node: Any, _ open: Set<String> = []) -> Any {
    if let map = node as? [String: Any] {
        if let ref = map["$ref"] as? String, !open.contains(ref), let named = target(ref) {
            return resolved(named, open.union([ref]))
        }
        return map.filter { !prose.contains($0.key) }.mapValues { resolved($0, open) }
    }
    if let list = node as? [Any] { return list.map { resolved($0, open) } }
    return node
}

/// JSON with sorted keys, which YAML's own scalars survive as Foundation reads them.
func canonical(_ node: Any) -> String {
    if let map = node as? [String: Any] {
        return "{" + map.keys.sorted().map { "\(canonical($0)):\(canonical(map[$0]!))" }.joined(separator: ",") + "}"
    }
    if let list = node as? [Any] { return "[" + list.map(canonical).joined(separator: ",") + "]" }
    if let text = node as? String {
        return (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    if node is NSNull { return "null" }
    return "\(node)"
}

var operations: [String: Any] = [:]
for (path, item) in paths {
    guard let item = item as? [String: Any] else { continue }
    let shared = item["parameters"] as? [Any] ?? []
    for method in methods {
        guard let operation = item[method] as? [String: Any], operation["x-replayable"] as? Bool == true,
            let id = operation["operationId"] as? String
        else { continue }
        operations[id] = resolved([
            "method": method, "path": path,
            "parameters": shared + (operation["parameters"] as? [Any] ?? []),
            "requestBody": operation["requestBody"] ?? NSNull(),
        ])
    }
}
let digest = SHA256.hash(data: Data(canonical(operations).utf8))
print(digest.map { String(format: "%02x", $0) }.joined())
