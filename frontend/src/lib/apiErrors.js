/**
 * FastAPI / Starlette hata gövdesi: { detail: string | { msg }[] | ... }
 * Kullanıcıya teknik jargon (Bearer, access_token, Internal Server Error) sızdırılmaz.
 */

const TECHNICAL_LEAK =
  /authorization\s*:\s*bearer|access_token|bearer\s+<|internal server error|traceback|stack trace|jwt|jwks/i;

function looksTechnical(text) {
  const s = String(text || "").trim();
  if (!s) return true;
  if (TECHNICAL_LEAK.test(s)) return true;
  if (s.length > 220 && (s.includes("{") || s.includes("[") || s.includes("|"))) return true;
  return false;
}

function rawDetail(data) {
  if (data == null) return "";
  const d = data.detail;
  if (typeof d === "string") return d.trim();
  if (Array.isArray(d)) {
    return d
      .map((e) => (typeof e === "string" ? e : e?.msg || e?.message || ""))
      .filter(Boolean)
      .join(" ")
      .trim();
  }
  if (d && typeof d === "object" && typeof d.msg === "string") return d.msg.trim();
  if (typeof data.message === "string") return data.message.trim();
  return "";
}

/**
 * Ham ayrıntıyı güvenli şekilde okur; teknik sızıntıysa boş döner.
 * Tercihen friendlyChatError / status ile sabit cümle kullan.
 */
export function formatApiErrorDetail(data) {
  const raw = rawDetail(data);
  if (!raw || looksTechnical(raw)) {
    return "İşlem tamamlanamadı. Bir süre sonra tekrar dene.";
  }
  return raw;
}

export function isNetworkError(err) {
  const raw = err?.message || String(err);
  return (
    raw === "Failed to fetch" ||
    raw.includes("NetworkError") ||
    err?.name === "TypeError"
  );
}

/**
 * Sohbet / kullanıcı yüzü için durum koduna göre sabit özür cümlesi anahtarı.
 * @returns {"auth"|"network"|"server"|"rateLimited"|"generic"}
 */
export function classifyFriendlyError(status, err) {
  if (err && isNetworkError(err)) return "network";
  if (status === 401 || status === 403) return "auth";
  if (status === 429) return "rateLimited";
  if (status === 408 || status === 502 || status === 503 || status === 504 || (status >= 500)) {
    return "server";
  }
  return "generic";
}

/** i18n `sorry.*` anahtarı için body metni üretir (t fonksiyonu verilir). */
export function friendlySorryBody(t, status, err) {
  const kind = classifyFriendlyError(status, err);
  if (kind === "auth") return t("sorry.auth");
  if (kind === "network") return t("sorry.network");
  if (kind === "server") return t("sorry.server");
  if (kind === "rateLimited") return t("sorry.rateLimited");
  return t("sorry.body");
}
