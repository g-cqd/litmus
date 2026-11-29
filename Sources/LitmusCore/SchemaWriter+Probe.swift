internal import Foundation

extension SchemaWriter {
    /// The runtime's side of ``XcodeTestProbe``: looks the probe up once (`dlsym`), and turns a reach under it into a
    /// trace line naming the test, once per (mutant, test) pair: `{"litmusReach":"<id>","test":"<record>"}`, or
    /// `{"litmusReach":"<id>"}` when no test runs on the calling task or thread. A raw literal, with `%S%` for the
    /// file's symbol and `%U%`/`%AU%` for the strict-memory-safety markers, so the generated code's escapes stay as
    /// written.
    static func probeBlock(symbol: String, atUnsafe: String, kwUnsafe: String) -> String {
        #"""
        %AU%@_silgen_name("dlsym") nonisolated private func %S%_dlsym(_ handle: Swift.UnsafeMutableRawPointer?, _ name: Swift.UnsafePointer<Swift.CChar>) -> Swift.UnsafeMutableRawPointer?
        private typealias %S%_Probe = @convention(c) (Swift.UnsafeMutablePointer<Swift.CChar>, Swift.Int) -> Swift.Int
        nonisolated private func %S%_probe() -> %S%_Probe? {
            "%PROBE%".withCString { name in
                %U%%S%_dlsym(%U%Swift.UnsafeMutableRawPointer(bitPattern: -2), name).map { %U%Swift.unsafeBitCast($0, to: %S%_Probe.self) }
            }
        }
        nonisolated private func %S%_probeLine(_ id: Swift.String, _ probe: %S%_Probe, _ pairs: inout Swift.Set<Swift.String>) -> Swift.String? {
            var buffer = Swift.Array<Swift.CChar>(repeating: 0, count: 4096)
            let length = buffer.withUnsafeMutableBufferPointer { raw in
                %U%raw.baseAddress.map { %U%probe($0, raw.count) } ?? -1
            }
            let test: Swift.String? =
                length > 0 && length < buffer.count
                ? Swift.String(decoding: buffer[0..<length].map { Swift.UInt8(bitPattern: $0) }, as: Swift.UTF8.self) : nil
            guard pairs.insert(id + "\u{0}" + (test ?? "")).inserted else { return nil }
            guard let test else { return "{\"litmusReach\":\"" + id + "\"}\n" }
            var escaped = ""
            for scalar in test.unicodeScalars {
                switch scalar {
                case "\"": escaped += "\\\""
                case "\\": escaped += "\\\\"
                default:
                    if scalar.value < 0x20 {
                        let hex = Swift.String(scalar.value, radix: 16)
                        escaped += "\\u" + Swift.String(repeating: "0", count: 4 - hex.count) + hex
                    } else {
                        escaped.unicodeScalars.append(scalar)
                    }
                }
            }
            return "{\"litmusReach\":\"" + id + "\",\"test\":\"" + escaped + "\"}\n"
        }

        """#
        .replacingOccurrences(of: "%PROBE%", with: XcodeTestProbe.symbol)
        .replacingOccurrences(of: "%AU%", with: atUnsafe)
        .replacingOccurrences(of: "%U%", with: kwUnsafe)
        .replacingOccurrences(of: "%S%", with: symbol)
    }
}
