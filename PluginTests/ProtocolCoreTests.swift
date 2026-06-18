// ProtocolCoreTests.swift — standalone swiftc-runnable test harness for plugin protocol core.
//
// Compile + run (from repo root):
//   xcrun swiftc -O \
//     CodeDraft/Sources/Plugins/JSONRPC.swift \
//     CodeDraft/Sources/Plugins/PluginManifest.swift \
//     CodeDraft/Sources/Plugins/Tests/ProtocolCoreTests.swift \
//     -o /tmp/coretests && /tmp/coretests

import Foundation

// MARK: - Minimal test framework

final class TestRunner {
    var passed = 0
    var failed = 0

    func expect(_ label: String, _ condition: Bool, file: String = #file, line: Int = #line) {
        if condition {
            print("  PASS  \(label)")
            passed += 1
        } else {
            print("  FAIL  \(label)  (\(URL(fileURLWithPath: file).lastPathComponent):\(line))")
            failed += 1
        }
    }

    func expectThrows(_ label: String, block: () throws -> Void) {
        do {
            try block()
            print("  FAIL  \(label) — expected throw, got none")
            failed += 1
        } catch {
            print("  PASS  \(label)  (threw: \(error))")
            passed += 1
        }
    }

    func section(_ title: String) {
        print("\n--- \(title) ---")
    }

    func summary() -> Bool {
        print("\n========================================")
        print("Results: \(passed) passed, \(failed) failed")
        if failed == 0 {
            print("ALL TESTS PASSED")
            return true
        } else {
            print("SOME TESTS FAILED")
            return false
        }
    }
}

@main
struct ProtocolCoreTests {
    static func main() {
        let t = TestRunner()
        runAll(t)
        if !t.summary() { exit(1) }
    }
}

// MARK: - All tests

func runAll(_ t: TestRunner) {

    // -------------------------------------------------------------------------
    t.section("JSONValue Codable round-trip")
    // -------------------------------------------------------------------------

    do {
        // Primitives
        let values: [JSONValue] = [
            .null,
            .bool(true),
            .bool(false),
            .number(42.5),
            .number(-0.001),
            .string("hello"),
            .string(""),
        ]
        for v in values {
            let data = try JSONEncoder().encode(v)
            let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
            t.expect("primitive \(v) round-trips", decoded == v)
        }

        // Nested structure
        let nested: JSONValue = .object([
            "name":  .string("CodeDraft"),
            "count": .number(7),
            "tags":  .array([.string("editor"), .null, .bool(false)]),
            "meta":  .object(["deep": .number(99)])
        ])
        let nestedData = try JSONEncoder().encode(nested)
        let nestedDecoded = try JSONDecoder().decode(JSONValue.self, from: nestedData)
        t.expect("nested object round-trips", nestedDecoded == nested)

        // Unicode / emoji
        let emoji: JSONValue = .string("Hello 🌍 こんにちは 🎉")
        let emojiData = try JSONEncoder().encode(emoji)
        let emojiDecoded = try JSONDecoder().decode(JSONValue.self, from: emojiData)
        t.expect("emoji string round-trips", emojiDecoded == emoji)

    } catch {
        print("  ERROR in JSONValue round-trip: \(error)")
        t.failed += 1
    }

    // -------------------------------------------------------------------------
    t.section("JSONValue accessors")
    // -------------------------------------------------------------------------

    let sampleObject: JSONValue = .object(["x": .number(3), "y": .bool(true), "z": .string("hi")])
    t.expect("subscript key 'x' returns .number(3)", sampleObject["x"] == .number(3))
    t.expect("subscript key 'z' returns .string",    sampleObject["z"]?.stringValue == "hi")
    t.expect("subscript missing key returns nil",     sampleObject["nope"] == nil)

    let numVal: JSONValue = .number(5.0)
    t.expect("intValue exact",   numVal.intValue == 5)
    t.expect("doubleValue",      numVal.doubleValue == 5.0)

    let fracVal: JSONValue = .number(5.5)
    t.expect("intValue non-integer returns nil", fracVal.intValue == nil)

    t.expect("boolValue true",   JSONValue.bool(true).boolValue  == true)
    t.expect("boolValue false",  JSONValue.bool(false).boolValue == false)
    t.expect("stringValue",      JSONValue.string("abc").stringValue == "abc")

    let arrVal: JSONValue = .array([.number(1), .number(2)])
    t.expect("arrayValue count",              arrVal.arrayValue?.count == 2)
    t.expect("objectValue on non-object nil", arrVal.objectValue == nil)

    // -------------------------------------------------------------------------
    t.section("Framing.encode / FrameReader")
    // -------------------------------------------------------------------------

    // Helper: single encode+decode round-trip.
    func frameRoundTrip(_ body: Data, label: String) {
        let framed = Framing.encode(body)
        let reader = Framing.FrameReader()
        reader.append(framed)
        let result = reader.next()
        t.expect("\(label): body matches", result == body)
        t.expect("\(label): no leftover",  reader.next() == nil)
    }

    // 1. Single ASCII frame.
    frameRoundTrip(Data("hello world".utf8), label: "single ASCII frame")

    // 2. Two frames in one append.
    do {
        let body1 = Data("frame-one".utf8)
        let body2 = Data("frame-two".utf8)
        let twoFrames = Framing.encode(body1) + Framing.encode(body2)
        let reader = Framing.FrameReader()
        reader.append(twoFrames)
        let r1 = reader.next()
        let r2 = reader.next()
        let r3 = reader.next()
        t.expect("two frames: first body",  r1 == body1)
        t.expect("two frames: second body", r2 == body2)
        t.expect("two frames: no more",     r3 == nil)
    }

    // 3. Header split across two appends.
    do {
        let body   = Data("split-header".utf8)
        let framed = Framing.encode(body)
        let splitAt = 10
        let reader = Framing.FrameReader()
        reader.append(framed.prefix(splitAt))
        t.expect("header split: nil before complete", reader.next() == nil)
        reader.append(framed.dropFirst(splitAt))
        t.expect("header split: body after complete", reader.next() == body)
    }

    // 4. Body split across two appends.
    do {
        let body   = Data("abcdefghijklmnopqrstuvwxyz".utf8)
        let framed = Framing.encode(body)
        // Deliver header + 5 bytes of body, then the rest.
        let splitAt = framed.count - body.count + 5
        let reader  = Framing.FrameReader()
        reader.append(framed.prefix(splitAt))
        t.expect("body split: nil before complete", reader.next() == nil)
        reader.append(framed.dropFirst(splitAt))
        t.expect("body split: body after complete", reader.next() == body)
    }

    // 5. Body containing \r\n\r\n (the separator pattern itself).
    frameRoundTrip(Data("before\r\n\r\nafter".utf8), label: "body containing \\r\\n\\r\\n")

    // 6. Emoji body: byte length != character count.
    do {
        let emojiStr = "Hello 🌍 こんにちは 🎉🎊"
        let body     = Data(emojiStr.utf8)
        // Verify the test is meaningful.
        t.expect("emoji: bytes > chars", body.count > emojiStr.count)

        let framed = Framing.encode(body)
        // Extract the Content-Length value from the frame header.
        let sep = Data([0x0D, 0x0A, 0x0D, 0x0A])
        if let headerEnd = framed.range(of: sep) {
            let headerBytes = framed[framed.startIndex ..< headerEnd.lowerBound]
            if let headerStr = String(data: headerBytes, encoding: .utf8),
               let clLine = headerStr.components(separatedBy: "\r\n").first(where: {
                   $0.lowercased().hasPrefix("content-length:")
               }) {
                let clValue = clLine
                    .components(separatedBy: ":")
                    .dropFirst()
                    .joined(separator: ":")
                    .trimmingCharacters(in: .whitespaces)
                let clInt = Int(clValue)
                t.expect("emoji: Content-Length == byte count",  clInt == body.count)
                t.expect("emoji: Content-Length != char count",  clInt != emojiStr.count)
            } else {
                print("  FAIL  emoji: could not parse header")
                t.failed += 1
            }
        } else {
            print("  FAIL  emoji: separator not found in frame")
            t.failed += 1
        }

        // Full round-trip.
        frameRoundTrip(body, label: "emoji round-trip via FrameReader")
    }

    // 7. Case-insensitive Content-Length + extra header.
    do {
        let body        = Data("test".utf8)
        let customFrame = Data("CONTENT-LENGTH: 4\r\nX-Extra: yes\r\n\r\ntest".utf8)
        let reader      = Framing.FrameReader()
        reader.append(customFrame)
        t.expect("case-insensitive Content-Length", reader.next() == body)
    }

    // -------------------------------------------------------------------------
    t.section("JSONRPCMessage decode")
    // -------------------------------------------------------------------------

    do {
        // Request
        let reqJSON = #"{"jsonrpc":"2.0","id":1,"method":"ping","params":null}"#
        let reqMsg  = try JSONRPCMessage.decode(Data(reqJSON.utf8))
        if case .request(let r) = reqMsg {
            t.expect("request method",    r.method == "ping")
            t.expect("request id int",    r.id == .int(1))
            t.expect("request params nil", r.params == nil)
        } else {
            print("  FAIL  request decode — wrong case")
            t.failed += 1
        }

        // Notification (no id)
        let noteJSON = #"{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"x":1}}"#
        let noteMsg  = try JSONRPCMessage.decode(Data(noteJSON.utf8))
        if case .notification(let n) = noteMsg {
            t.expect("notification method", n.method == "textDocument/didChange")
            t.expect("notification params", n.params?["x"] == .number(1))
        } else {
            print("  FAIL  notification decode — wrong case")
            t.failed += 1
        }

        // Response success
        let respJSON = #"{"jsonrpc":"2.0","id":"abc","result":{"ok":true}}"#
        let respMsg  = try JSONRPCMessage.decode(Data(respJSON.utf8))
        if case .response(let r) = respMsg {
            t.expect("response id string", r.id == .string("abc"))
            t.expect("response result",    r.result?["ok"] == .bool(true))
            t.expect("response no error",  r.error == nil)
        } else {
            print("  FAIL  response decode — wrong case")
            t.failed += 1
        }

        // Response error
        let errJSON = #"{"jsonrpc":"2.0","id":2,"error":{"code":-32601,"message":"Method not found"}}"#
        let errMsg  = try JSONRPCMessage.decode(Data(errJSON.utf8))
        if case .response(let r) = errMsg {
            t.expect("error response code",    r.error?.code == JSONRPCError.methodNotFound)
            t.expect("error response message", r.error?.message == "Method not found")
        } else {
            print("  FAIL  error response decode — wrong case")
            t.failed += 1
        }

        // Invalid JSON
        t.expectThrows("bad JSON throws") {
            _ = try JSONRPCMessage.decode(Data("not json".utf8))
        }

    } catch {
        print("  ERROR in JSONRPCMessage tests: \(error)")
        t.failed += 1
    }

    // -------------------------------------------------------------------------
    t.section("PluginManifest: valid manifest")
    // -------------------------------------------------------------------------

    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("PluginTestBundle-\(Int.random(in: 100000...999999))")
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    do {
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let validJSON = """
        {
          "schemaVersion": 1,
          "id": "com.example.my-plugin",
          "name": "My Plugin",
          "version": "1.0.0",
          "author": "Test Author",
          "description": "A test plugin",
          "minHostVersion": "1.2.0",
          "entry": {
            "type": "process",
            "interpreter": "/usr/bin/env",
            "args": ["node", "dist/index.js"]
          },
          "contributes": {
            "commands":    [{"id": "myPlugin.hello", "title": "Say Hello", "category": "MyPlugin"}],
            "menus":       [{"command": "myPlugin.hello", "location": "editor/context"}],
            "keybindings": [{"command": "myPlugin.hello", "key": "cmd+shift+h"}],
            "runners":     [{"syntax": "JavaScript", "title": "Run with My Plugin"}],
            "panels":      [{"id": "myPlugin.panel", "title": "My Panel"}]
          },
          "activationEvents": ["onLanguage:javascript"],
          "capabilities": {
            "readBuffer": true,
            "modifyBuffer": false,
            "panel": true,
            "filesystem": "readonly",
            "network": ["https://api.example.com"]
          }
        }
        """

        try validJSON.data(using: .utf8)!.write(
            to: tmpDir.appendingPathComponent("codedraft.plugin.json"))
        let m = try PluginManifest.load(from: tmpDir)

        t.expect("schemaVersion == 1",       m.schemaVersion == 1)
        t.expect("id correct",               m.id == "com.example.my-plugin")
        t.expect("name correct",             m.name == "My Plugin")
        t.expect("version correct",          m.version == "1.0.0")
        t.expect("author correct",           m.author == "Test Author")
        t.expect("description correct",      m.description == "A test plugin")
        t.expect("minHostVersion correct",   m.minHostVersion == "1.2.0")
        t.expect("entry.type == process",    m.entry.type == "process")
        t.expect("entry.interpreter set",    m.entry.interpreter == "/usr/bin/env")
        t.expect("entry.args count",         m.entry.args.count == 2)
        t.expect("contributes.commands",     m.contributes?.commands?.count == 1)
        t.expect("contributes.menus",        m.contributes?.menus?.count == 1)
        t.expect("contributes.keybindings",  m.contributes?.keybindings?.count == 1)
        t.expect("contributes.runners",      m.contributes?.runners?.count == 1)
        t.expect("contributes.panels",       m.contributes?.panels?.count == 1)
        t.expect("activationEvents count",   m.activationEvents?.count == 1)
        t.expect("capabilities.readBuffer",  m.capabilities?.readBuffer == true)
        t.expect("capabilities.modifyBuffer default false", m.capabilities?.modifyBuffer == false)
        t.expect("capabilities.panel",       m.capabilities?.panel == true)
        t.expect("capabilities.process default false", m.capabilities?.process == false)
        t.expect("capabilities.filesystem",  m.capabilities?.filesystem == .readonly)
        t.expect("capabilities.network",     m.capabilities?.network.count == 1)

    } catch {
        print("  ERROR loading valid manifest: \(error)")
        t.failed += 1
    }

    // -------------------------------------------------------------------------
    t.section("PluginManifest: capability defaults")
    // -------------------------------------------------------------------------

    func makeManifestDir(name: String, json: String) throws -> URL {
        let dir = tmpDir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try json.data(using: .utf8)!.write(
            to: dir.appendingPathComponent("codedraft.plugin.json"))
        return dir
    }

    do {
        let dir2 = try makeManifestDir(name: "minimal", json: """
            {
              "schemaVersion": 1,
              "id": "com.example.minimal",
              "name": "Minimal",
              "version": "0.1.0",
              "entry": {"type": "process", "interpreter": "node"}
            }
        """)
        let m = try PluginManifest.load(from: dir2)

        t.expect("minimal: capabilities nil",      m.capabilities == nil)
        t.expect("minimal: contributes nil",       m.contributes == nil)
        t.expect("minimal: activationEvents nil",  m.activationEvents == nil)
        t.expect("minimal: author nil",            m.author == nil)
        t.expect("minimal: entry args empty",      m.entry.args.isEmpty)

        // When capabilities IS present but all fields missing → defaults.
        let dir3 = try makeManifestDir(name: "withcaps", json: """
            {
              "schemaVersion": 1,
              "id": "com.example.withcaps",
              "name": "WithCaps",
              "version": "0.1.0",
              "entry": {"type": "process", "interpreter": "node"},
              "capabilities": {}
            }
        """)
        let m3 = try PluginManifest.load(from: dir3)

        t.expect("caps: readBuffer default false",   m3.capabilities?.readBuffer   == false)
        t.expect("caps: modifyBuffer default false", m3.capabilities?.modifyBuffer == false)
        t.expect("caps: panel default false",        m3.capabilities?.panel        == false)
        t.expect("caps: process default false",      m3.capabilities?.process      == false)
        t.expect("caps: filesystem default none",    m3.capabilities?.filesystem   == PluginManifest.FileSystemAccess.none)
        t.expect("caps: network default empty",      m3.capabilities?.network.isEmpty == true)

    } catch {
        print("  ERROR in defaults test: \(error)")
        t.failed += 1
    }

    // -------------------------------------------------------------------------
    t.section("PluginManifest: invalid manifests")
    // -------------------------------------------------------------------------

    t.expectThrows("wrong schemaVersion throws") {
        let dir = try makeManifestDir(name: "bad-schema", json: """
            {"schemaVersion":2,"id":"com.x.y","name":"X","version":"1.0",
             "entry":{"type":"process","interpreter":"node"}}
        """)
        _ = try PluginManifest.load(from: dir)
    }

    t.expectThrows("invalid id (spaces) throws") {
        let dir = try makeManifestDir(name: "bad-id", json: """
            {"schemaVersion":1,"id":"bad id!","name":"X","version":"1.0",
             "entry":{"type":"process","interpreter":"node"}}
        """)
        _ = try PluginManifest.load(from: dir)
    }

    t.expectThrows("empty id throws") {
        let dir = try makeManifestDir(name: "empty-id", json: """
            {"schemaVersion":1,"id":"","name":"X","version":"1.0",
             "entry":{"type":"process","interpreter":"node"}}
        """)
        _ = try PluginManifest.load(from: dir)
    }

    t.expectThrows("empty name throws") {
        let dir = try makeManifestDir(name: "empty-name", json: """
            {"schemaVersion":1,"id":"com.x.y","name":"   ","version":"1.0",
             "entry":{"type":"process","interpreter":"node"}}
        """)
        _ = try PluginManifest.load(from: dir)
    }

    t.expectThrows("empty version throws") {
        let dir = try makeManifestDir(name: "empty-ver", json: """
            {"schemaVersion":1,"id":"com.x.y","name":"X","version":"",
             "entry":{"type":"process","interpreter":"node"}}
        """)
        _ = try PluginManifest.load(from: dir)
    }

    t.expectThrows("unsupported entry type throws") {
        let dir = try makeManifestDir(name: "bad-type", json: """
            {"schemaVersion":1,"id":"com.x.y","name":"X","version":"1.0",
             "entry":{"type":"web","interpreter":"node"}}
        """)
        _ = try PluginManifest.load(from: dir)
    }

    t.expectThrows("empty interpreter throws") {
        let dir = try makeManifestDir(name: "empty-interp", json: """
            {"schemaVersion":1,"id":"com.x.y","name":"X","version":"1.0",
             "entry":{"type":"process","interpreter":"  "}}
        """)
        _ = try PluginManifest.load(from: dir)
    }

    t.expectThrows("missing file throws") {
        _ = try PluginManifest.load(from: URL(fileURLWithPath: "/nonexistent/path/to/plugin"))
    }
}
