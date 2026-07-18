// Two distinct auth mechanisms, deliberately not conflated:
//
// 1. Sign in with Apple: verified ONCE at POST /v1/auth/apple against
//    Apple's JWKS, to establish/find the account. core-api then mints its
//    OWN short-lived session JWT (HS256, our own secret) for the app to
//    send on every subsequent request -- re-verifying Apple's identity
//    token (which is meant for a one-time exchange, ~10min lifetime) on
//    every API call would be both wrong and slow.
// 2. A static bearer token for support-agent-api's calls to /internal/v1 --
//    a service credential, not a user session. Scoped separately so a
//    compromised session JWT secret and a compromised internal-service
//    token are independent blast radii.
import type { NextFunction, Request, Response } from "express";
import jwt from "jsonwebtoken";
import jwksClient from "jwks-rsa";

const APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys";
const APPLE_ISSUER = "https://appleid.apple.com";

const appleJwks = jwksClient({ jwksUri: APPLE_JWKS_URL, cache: true, cacheMaxAge: 3600_000 });

function getAppleSigningKey(kid: string): Promise<string> {
  return new Promise((resolve, reject) => {
    appleJwks.getSigningKey(kid, (err, key) => {
      if (err || !key) return reject(err ?? new Error("no signing key"));
      resolve(key.getPublicKey());
    });
  });
}

export interface AppleIdentity {
  sub: string;
  email?: string;
}

/** Verifies a Sign in with Apple identity token. Throws on any failure. */
export async function verifyAppleIdentityToken(identityToken: string): Promise<AppleIdentity> {
  const clientId = process.env.APPLE_CLIENT_ID;
  if (!clientId) throw new Error("APPLE_CLIENT_ID is not set");

  const decoded = jwt.decode(identityToken, { complete: true });
  const kid = decoded?.header?.kid;
  if (!kid) throw new Error("identity token missing kid");

  const publicKey = await getAppleSigningKey(kid);
  const payload = jwt.verify(identityToken, publicKey, {
    algorithms: ["RS256"],
    issuer: APPLE_ISSUER,
    audience: clientId,
  }) as jwt.JwtPayload;

  if (typeof payload.sub !== "string") throw new Error("identity token missing sub");
  return { sub: payload.sub, email: typeof payload.email === "string" ? payload.email : undefined };
}

const SESSION_JWT_ALG = "HS256" as const;

export function issueSessionToken(accountId: string): string {
  const secret = process.env.SESSION_JWT_SECRET;
  if (!secret) throw new Error("SESSION_JWT_SECRET is not set");
  return jwt.sign({ accountId }, secret, { algorithm: SESSION_JWT_ALG, expiresIn: "180d" });
}

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      accountId?: string;
    }
  }
}

/** Requires a valid core-api session JWT; attaches req.accountId. */
export function requireAccount(req: Request, res: Response, next: NextFunction) {
  const secret = process.env.SESSION_JWT_SECRET;
  const header = req.header("authorization");
  const token = header?.startsWith("Bearer ") ? header.slice("Bearer ".length) : undefined;
  if (!secret || !token) {
    res.status(401).json({ error: "unauthorized" });
    return;
  }
  try {
    const payload = jwt.verify(token, secret, { algorithms: [SESSION_JWT_ALG] }) as jwt.JwtPayload;
    if (typeof payload.accountId !== "string") throw new Error("malformed session token");
    req.accountId = payload.accountId;
    next();
  } catch {
    res.status(401).json({ error: "unauthorized" });
  }
}

/**
 * Like requireAccount, but never rejects -- attaches req.accountId when a
 * valid session token is present, otherwise just moves on. Used for guest
 * checkout: buying a physical toy shouldn't require an account, but a
 * buyer who happens to already be signed in (e.g. from the iOS app)
 * should still have their order linked to it.
 */
export function optionalAccount(req: Request, _res: Response, next: NextFunction) {
  const secret = process.env.SESSION_JWT_SECRET;
  const header = req.header("authorization");
  const token = header?.startsWith("Bearer ") ? header.slice("Bearer ".length) : undefined;
  if (secret && token) {
    try {
      const payload = jwt.verify(token, secret, { algorithms: [SESSION_JWT_ALG] }) as jwt.JwtPayload;
      if (typeof payload.accountId === "string") req.accountId = payload.accountId;
    } catch {
      // Invalid/expired token on an optional-auth route: proceed as guest
      // rather than failing the request.
    }
  }
  next();
}

/** Requires the static internal-service bearer token -- support-agent-api only. */
export function requireInternalService(req: Request, res: Response, next: NextFunction) {
  const expected = process.env.INTERNAL_SERVICE_TOKEN;
  const header = req.header("authorization");
  const token = header?.startsWith("Bearer ") ? header.slice("Bearer ".length) : undefined;
  if (!expected || !token || token !== expected) {
    res.status(401).json({ error: "unauthorized" });
    return;
  }
  next();
}
