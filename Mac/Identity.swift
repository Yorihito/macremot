import Foundation
import RemoteCore
import Security

func makeIdentity() -> (SecIdentity, String)? {
  let tag = Data("MacRemote.server.v1".utf8)
  let query: [CFString: Any] = [
    kSecClass: kSecClassKey, kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrApplicationTag: tag,
    kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecReturnRef: true,
  ]
  var existing: CFTypeRef?
  let key: SecKey
  if SecItemCopyMatching(query as CFDictionary, &existing) == errSecSuccess {
    key = existing as! SecKey
  } else {
    let attrs: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
      kSecPrivateKeyAttrs: [kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag]
        as [CFString: Any],
    ]
    guard let created = SecKeyCreateRandomKey(attrs as CFDictionary, nil) else { return nil }
    key = created
  }
  let saved: Data? = Vault.read("cert")
  guard let (identity, bytes) = serverIdentity(key, saved: saved),
    saved != nil || Vault.save("cert", bytes),
    let cert = SecCertificateCreateWithData(nil, bytes as CFData)
  else { return nil }
  return (identity, fingerprint(cert))
}
