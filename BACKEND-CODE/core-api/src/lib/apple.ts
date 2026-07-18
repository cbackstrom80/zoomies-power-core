// Thin wrapper around Apple's official app-store-server-library. Every
// entitlement change in this service traces back to one of the two verify
// calls here -- neither ever trusts a client-supplied claim, both
// independently re-derive trust from Apple's own signature chain.
//
// Setup required before this actually works (deliberately not faked):
// download Apple's Root CA - G3 certificate (.cer, DER-encoded) from
// https://www.apple.com/certificateauthority/ and place it at
// BACKEND-CODE/core-api/certs/AppleRootCA-G3.cer -- the library validates
// signatures against this offline, it is not fetched at runtime.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  AppStoreServerAPIClient,
  Environment,
  SignedDataVerifier,
  type JWSTransactionDecodedPayload,
  type ResponseBodyV2DecodedPayload,
} from "@apple/app-store-server-library";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const CERTS_DIR = path.join(__dirname, "..", "..", "certs");

function loadRootCertificates(): Buffer[] {
  if (!fs.existsSync(CERTS_DIR)) {
    throw new Error(
      `${CERTS_DIR} does not exist -- download Apple's Root CA - G3 cert ` +
        `(see this file's header comment) before calling any Apple verify/API function.`
    );
  }
  const files = fs.readdirSync(CERTS_DIR).filter((f) => f.endsWith(".cer"));
  if (files.length === 0) {
    throw new Error(`No .cer files found in ${CERTS_DIR} -- see this file's header comment.`);
  }
  return files.map((f) => fs.readFileSync(path.join(CERTS_DIR, f)));
}

function environment(): Environment {
  return process.env.APPLE_SANDBOX === "true" ? Environment.SANDBOX : Environment.PRODUCTION;
}

let cachedVerifier: SignedDataVerifier | undefined;

function verifier(): SignedDataVerifier {
  if (cachedVerifier) return cachedVerifier;
  const bundleId = process.env.APPLE_BUNDLE_ID;
  if (!bundleId) throw new Error("APPLE_BUNDLE_ID is not set");
  // enableOnlineChecks=true: also checks Apple's live OCSP revocation
  // status, not just the offline chain -- worth the extra round trip for
  // something that grants paid entitlements.
  cachedVerifier = new SignedDataVerifier(loadRootCertificates(), true, environment(), bundleId);
  return cachedVerifier;
}

/** Verifies a StoreKit 2 signed transaction (the JWS from Transaction.jwsRepresentation). */
export async function verifySignedTransaction(
  signedTransactionInfo: string
): Promise<JWSTransactionDecodedPayload> {
  return verifier().verifyAndDecodeTransaction(signedTransactionInfo);
}

/** Verifies an App Store Server Notifications V2 payload (the request body's signedPayload field). */
export async function verifySignedNotification(
  signedPayload: string
): Promise<ResponseBodyV2DecodedPayload> {
  return verifier().verifyAndDecodeNotification(signedPayload);
}

let cachedApiClient: AppStoreServerAPIClient | undefined;

/** For the nightly reconciliation job (core-worker) -- calls Apple's App Store Server API directly. */
export function appStoreServerApiClient(): AppStoreServerAPIClient {
  if (cachedApiClient) return cachedApiClient;
  const issuerId = process.env.APPLE_ISSUER_ID;
  const keyId = process.env.APPLE_KEY_ID;
  const privateKey = process.env.APPLE_PRIVATE_KEY?.replace(/\\n/g, "\n");
  const bundleId = process.env.APPLE_BUNDLE_ID;
  if (!issuerId || !keyId || !privateKey || !bundleId) {
    throw new Error("APPLE_ISSUER_ID, APPLE_KEY_ID, APPLE_PRIVATE_KEY, APPLE_BUNDLE_ID must all be set");
  }
  cachedApiClient = new AppStoreServerAPIClient(privateKey, keyId, issuerId, bundleId, environment());
  return cachedApiClient;
}
