import { PutObjectCommand, S3Client } from "@aws-sdk/client-s3";

export interface StoredFile {
  key: string;
  body: Uint8Array;
  contentType: string;
  cacheControl: string;
}

export type Put = (file: StoredFile) => Promise<void>;

export function s3Put(bucket: string, client = new S3Client({})): Put {
  return async ({ key, body, contentType, cacheControl }) => {
    await client.send(
      new PutObjectCommand({ Bucket: bucket, Key: key, Body: body, ContentType: contentType, CacheControl: cacheControl }),
    );
  };
}

export function requireEnv(name: string): string {
  const value = process.env[name];
  if (!value) throw new Error(`${name} is not set`);
  return value;
}
