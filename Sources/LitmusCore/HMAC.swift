internal import AemiDigest

/// HMAC-SHA256 (RFC 2104) delegated to `AemiDigest` + compiler-proof `CAemiKernels/aemi_ct_memeq`.
enum HMAC {
    static func sha256Hex(key: [UInt8], message: [UInt8]) -> String {
        ContentDigest.hmacSHA256Hex(key: key, message: message)
    }

    static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        ContentDigest.constantTimeEqual(Array(lhs.utf8), Array(rhs.utf8))
    }
}
