# Apple root certificates

Empty on purpose. Before any endpoint that calls `src/lib/apple.ts` will
work (entitlement confirm, the App Store Server Notifications webhook, the
worker's nightly reconciliation job), download Apple's Root CA - G3
certificate (DER-encoded `.cer`) from
https://www.apple.com/certificateauthority/ and place it in this
directory. `SignedDataVerifier` validates Apple's JWS signatures against
it offline.

This is a public certificate, not a secret — safe to commit once added.
