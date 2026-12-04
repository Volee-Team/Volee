# Apple Root certificates for App Store Server Notification verification

`storekit_notifications/index.ts` verifies Apple's JWS signature by validating
the x5c certificate chain up to an Apple root. Put the root cert(s) here.

**Required** (the current App Store root):

```
curl -o AppleRootCA-G3.cer https://www.apple.com/certificateauthority/AppleRootCA-G3.cer
```

**Optional** older roots (loaded automatically if present):

- `AppleRootCA-G2.cer`            — https://www.apple.com/certificateauthority/AppleRootCA-G2.cer
- `AppleIncRootCertificate.cer`   — https://www.apple.com/certificateauthority/AppleIncRootCertificate.cer
- `AppleComputerRootCertificate.cer`

These are public DER (`.cer`) certificates and are safe to commit. The function
fails closed (500) if none are present, and rejects (401) any payload whose
chain doesn't validate to one of them.
