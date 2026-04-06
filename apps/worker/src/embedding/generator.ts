import axios from "axios";
import { logger } from "../index";

const REGION = process.env.OCI_REGION ?? "ap-tokyo-1";
const COMPARTMENT_ID = process.env.OCI_COMPARTMENT_ID ?? "";
const MODEL_ID =
  process.env.GENAI_EMBEDDING_MODEL_ID ?? "cohere.embed-multilingual-v3.0";

const ENDPOINT = `https://inference.generativeai.${REGION}.oci.oraclecloud.com/20231130/actions/embedText`;

/**
 * generateEmbedding
 * あらすじテキストを OCI Generative AI (Cohere embed-multilingual-v3.0) で
 * 1024 次元のベクトルに変換して返す。
 *
 * 認証: Container Instances の Dynamic Group + Instance Principal
 * （OCI SDK が自動的にメタデータエンドポイントからトークンを取得する）
 */
export async function generateEmbedding(text: string): Promise<number[]> {
  // OCI Instance Principal 認証ヘッダを取得
  const authHeader = await getInstancePrincipalAuthHeader();

  const payload = {
    compartmentId: COMPARTMENT_ID,
    servingMode: {
      modelId: MODEL_ID,
      servingType: "ON_DEMAND",
    },
    inputs: [text],
    inputType: "SEARCH_DOCUMENT",
    truncate: "END",
  };

  logger.info("Embedding 生成開始", { modelId: MODEL_ID, textLength: text.length });

  const response = await axios.post(ENDPOINT, payload, {
    headers: {
      "Content-Type": "application/json",
      Authorization: authHeader,
    },
    timeout: 30_000,
  });

  const embeddings: number[][] = response.data?.embeddings?.[0]?.embeddings;
  if (!embeddings || embeddings.length === 0) {
    throw new Error("Embedding レスポンスが空でした");
  }

  logger.info("Embedding 生成完了", { dimensions: embeddings.length });
  return embeddings;
}

/**
 * getInstancePrincipalAuthHeader
 * OCI の Instance Principal 認証トークンを取得する。
 * Container Instances 上では IMDSv2 エンドポイントから一時的な認証情報を取得できる。
 *
 * 本番では @oci/oci-common の InstancePrincipalsAuthenticationDetailsProvider を使用する。
 * ここでは概念実装として IMDS エンドポイントへの直接呼び出し例を示す。
 */
async function getInstancePrincipalAuthHeader(): Promise<string> {
  try {
    // IMDSv2 トークンを取得
    const tokenResp = await axios.put(
      "http://169.254.169.254/opc/v2/identity/token",
      null,
      {
        headers: { "Authorization": "Bearer Oracle" },
        timeout: 5_000,
      }
    );
    const token: string = tokenResp.data;
    return `Bearer ${token}`;
  } catch (err) {
    // ローカル開発環境では IMDS が利用できないため環境変数にフォールバック
    const devToken = process.env.OCI_DEV_TOKEN;
    if (devToken) {
      logger.warn("IMDS が利用できません。OCI_DEV_TOKEN を使用します（開発環境のみ）");
      return `Bearer ${devToken}`;
    }
    throw new Error(`Instance Principal トークンの取得に失敗: ${err}`);
  }
}

/**
 * float32ArrayToOracleVectorLiteral
 * number[] を Oracle 23ai の TO_VECTOR() に渡せるリテラル文字列に変換する
 * 例: "[0.1,0.2,0.3,...]"
 */
export function float32ArrayToOracleVectorLiteral(vector: number[]): string {
  return `[${vector.join(",")}]`;
}
