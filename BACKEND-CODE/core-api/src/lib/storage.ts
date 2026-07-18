// S3-compatible object storage (MinIO locally, any real S3-compatible
// provider in prod -- swapped via config, never code). Holds firmware DFU
// zips and sound-pack master/preview audio assets.
import { GetObjectCommand, S3Client } from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";

const BUCKET = process.env.STORAGE_BUCKET ?? "powercore-assets";
const PRESIGN_TTL_SECONDS = 300;

let cachedClient: S3Client | undefined;

function client(): S3Client {
  if (cachedClient) return cachedClient;
  cachedClient = new S3Client({
    endpoint: process.env.STORAGE_ENDPOINT, // e.g. http://minio.powercore.svc:9000 -- unset for real AWS S3
    region: process.env.STORAGE_REGION ?? "us-east-1",
    forcePathStyle: process.env.STORAGE_FORCE_PATH_STYLE !== "false", // MinIO needs path-style; real S3 doesn't
    credentials: {
      accessKeyId: process.env.STORAGE_ACCESS_KEY_ID ?? "",
      secretAccessKey: process.env.STORAGE_SECRET_ACCESS_KEY ?? "",
    },
  });
  return cachedClient;
}

/** Short-lived download URL for an object storage key. Callers are responsible for entitlement gating before calling this. */
export async function presignDownloadUrl(key: string): Promise<string> {
  const command = new GetObjectCommand({ Bucket: BUCKET, Key: key });
  return getSignedUrl(client(), command, { expiresIn: PRESIGN_TTL_SECONDS });
}
