import Foundation
import Security

// Encode only the fixed X.509 fields for our self-signed P-256 TLS identity.
private func der(_ tag: UInt8, _ body: Data) -> Data {
  let n = body.count
  let length: [UInt8] =
    n < 128 ? [UInt8(n)] : n < 256 ? [129, UInt8(n)] : [130, UInt8(n >> 8), UInt8(n & 255)]
  return Data([tag] + length) + body
}
public func serverIdentity(_ key: SecKey, saved: Data? = nil) -> (SecIdentity, Data)? {
  guard let pub = SecKeyCopyPublicKey(key),
    let bits = SecKeyCopyExternalRepresentation(pub, nil) as Data?
  else { return nil }
  let name = der(48, der(49, der(48, Data([6, 3, 85, 4, 3]) + der(12, Data("Mac Remote".utf8)))))
  let alg = Data([48, 10, 6, 8, 42, 134, 72, 206, 61, 4, 3, 2])
  let dates = der(48, der(23, Data("250101000000Z".utf8)) + der(23, Data("490101000000Z".utf8)))
  let ec = Data([48, 19, 6, 7, 42, 134, 72, 206, 61, 2, 1, 6, 8, 42, 134, 72, 206, 61, 3, 1, 7])
  let spki = der(48, ec + der(3, Data([0]) + bits))
  let body = der(48, Data([160, 3, 2, 1, 2, 2, 1, 1]) + alg + name + dates + name + spki)
  let bytes: Data
  if let saved {
    bytes = saved
  } else {
    guard
      let sig = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, body as CFData, nil)
        as Data?
    else { return nil }
    bytes = der(48, body + alg + der(3, Data([0]) + sig))

  }
  guard let cert = SecCertificateCreateWithData(nil, bytes as CFData) else { return nil }
  guard let id = SecIdentityCreate(nil, cert, key) else { return nil }
  return (id, bytes)
}
