import Foundation
import ProjectModel
import Testing

/// Differential test of the Swift closure against the Lean one `Covering.close_exact` proves exact
/// (proofs/Litmus/Covering.lean): `proofs/Vectors.lean` computes `Tests/Fixtures/proofs/closure-vectors.jsonl`, and CI
/// regenerates it from the proofs and fails on a difference. A difference here means the code is not the algorithm the
/// proof is about.
// @fc:proof checked lean:Litmus.Covering.close
// @fc:proof checked lean:Litmus.Covering.close_exact
@Suite struct ProofVectorTests {
    struct Vector: Decodable {
        let edges: [[Int]]
        let sources: [Int]
        let closed: [Int]
    }

    static let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/proofs/closure-vectors.jsonl").path

    @Test func `the Swift closure computes what the proved Lean closure computes, on every vector`() throws {
        let text = try String(contentsOfFile: Self.path, encoding: .utf8)
        let vectors = try text.split(separator: "\n").map {
            try JSONDecoder().decode(Vector.self, from: Data($0.utf8))
        }
        #expect(vectors.count == 500)
        for (index, vector) in vectors.enumerated() {
            let edges = vector.edges.map { ($0[0], $0[1]) }
            let closed = ReverseClosure.close(edges: edges, sources: vector.sources)
            #expect(closed.sorted() == vector.closed, "vector \(index + 1)")
        }
    }
}
