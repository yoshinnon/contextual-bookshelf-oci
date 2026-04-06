import axios from "axios";
import { logger } from "../index";

const NAMESPACE = process.env.OBJECT_STORAGE_NAMESPACE ?? "";
const REGION    = process.env.OCI_REGION ?? "ap-tokyo-1";

const BASE_URL = `https://objectstorage.${REGION}.oraclecloud.com/n/${NAMESPACE}/b`;

/**
 * uploadToObjectStorage
 * Object Storage バケットにオブジェクトをアップロードする。
 * 認証は Instance Principal（Container Instances の Dynamic Group）。
 */
export async function uploadToObjectStorage(
  bucket: string,
  objectPath: string,
  data: Buffer,
  contentType: string
): Promise<void> {
  const url = `${BASE_URL}/${bucket}/o/${encodeURIComponent(objectPath)}`;
  const authHeader = await getAuthHeader();

  await axios.put(url, data, {
    headers: {
      "Content-Type": contentType,
      "Content-Length": data.byteLength,
      Authorization: authHeader,
    },
    timeout: 120_000, // PDF は大きいので長めに
    maxContentLength: Infinity,
    maxBodyLength: Infinity,
  });

  logger.info("Object Storage アップロード完了", { bucket, objectPath, sizeBytes: data.byteLength });
}

/**
 * downloadFromObjectStorage
 * Object Storage バケットからオブジェクトをダウンロードして Buffer で返す。
 */
export async function downloadFromObjectStorage(
  bucket: string,
  objectPath: string
): Promise<Buffer> {
  const url = `${BASE_URL}/${bucket}/o/${encodeURIComponent(objectPath)}`;
  const authHeader = await getAuthHeader();

  const response = await axios.get<ArrayBuffer>(url, {
    headers: { Authorization: authHeader },
    responseType: "arraybuffer",
    timeout: 120_000,
  });

  logger.info("Object Storage ダウンロード完了", {
    bucket,
    objectPath,
    sizeBytes: response.data.byteLength,
  });

  return Buffer.from(response.data);
}

/**
 * getAuthHeader
 * Instance Principal 認証ヘッダを取得する（IMDSv2）
 */
async function getAuthHeader(): Promise<string> {
  try {
    const tokenResp = await axios.put(
      "http://169.254.169.254/opc/v2/identity/token",
      null,
      { headers: { Authorization: "Bearer Oracle" }, timeout: 5_000 }
    );
    return `Bearer ${tokenResp.data}`;
  } catch {
    const devToken = process.env.OCI_DEV_TOKEN;
    if (devToken) return `Bearer ${devToken}`;
    throw new Error("認証トークンの取得に失敗しました");
  }
}
