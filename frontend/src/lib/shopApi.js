import { API_URL } from "./supabase";
import { apiAuthHeaders } from "./apiAuth";

/** Pazaryeri hata yanıtından okunabilir kod/mesaj. */
async function readJson(res, fallback) {
  const data = await res.json().catch(() => ({}));
  if (res.ok) return data;
  const detail = data?.detail;
  const err = new Error((detail && (detail.message || (typeof detail === "string" ? detail : ""))) || fallback);
  err.code = (detail && detail.code) || fallback;
  err.status = res.status;
  throw err;
}

/** Sepet satırları (slug+adet) → pazaryeri satırları. Teklifi olmayanlar `missing` içinde döner. */
export function cartToMarketplaceLines(lines, catalog) {
  const bySlug = new Map((catalog || []).map((p) => [p.slug, p]));
  const items = [];
  const missing = [];
  for (const line of lines || []) {
    const product = bySlug.get(line.slug);
    if (product?.offer_id && product.purchasable) {
      items.push({ offer_id: product.offer_id, quantity: line.quantity, fulfillment_type: "cargo" });
    } else {
      missing.push(line.slug);
    }
  }
  return { items, missing };
}

export async function quoteCart(items) {
  const res = await fetch(`${API_URL}/marketplace/quote`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(await apiAuthHeaders()) },
    body: JSON.stringify({ items }),
  });
  return readJson(res, "quote_failed");
}

export async function startCheckout(body) {
  const res = await fetch(`${API_URL}/marketplace/checkout`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(await apiAuthHeaders()) },
    body: JSON.stringify(body),
  });
  return readJson(res, "checkout_failed");
}

export async function fetchMyOrders(userId) {
  const res = await fetch(`${API_URL}/marketplace/orders?user_id=${encodeURIComponent(userId)}`, {
    headers: await apiAuthHeaders(),
  });
  return readJson(res, "orders_failed");
}

export async function fetchMyOrder(userId, orderId) {
  const res = await fetch(
    `${API_URL}/marketplace/orders/${encodeURIComponent(orderId)}?user_id=${encodeURIComponent(userId)}`,
    { headers: await apiAuthHeaders() },
  );
  return readJson(res, "order_failed");
}

/** Teslim edilmiş paket için cayma / sorun talebi. */
export async function openReturnRequest(userId, subOrderId, { reason, hygieneSealIntact, description, itemId, photos }) {
  const res = await fetch(`${API_URL}/marketplace/sub-orders/${encodeURIComponent(subOrderId)}/disputes`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(await apiAuthHeaders()) },
    body: JSON.stringify({
      user_id: userId,
      reason,
      hygiene_seal_intact: Boolean(hygieneSealIntact),
      description: description || null,
      sub_order_item_id: itemId || null,
      evidence_photos: photos || [],
    }),
  });
  return readJson(res, "return_failed");
}

export const RETURN_PHOTO_LIMIT = 5;

/** İade talebine fotoğraf: sunucu özel depoya kaydeder, dönen `path` talep açılırken gönderilir. */
export async function uploadReturnPhoto(userId, subOrderId, file) {
  const form = new FormData();
  form.append("file", file);
  const q = new URLSearchParams({ user_id: userId });
  const res = await fetch(`${API_URL}/marketplace/sub-orders/${encodeURIComponent(subOrderId)}/return-photos?${q}`, {
    method: "POST",
    headers: { ...(await apiAuthHeaders()) },
    body: form,
  });
  return readJson(res, "photo_upload_failed");
}

export const RETURN_REASONS = [
  "unopened_withdrawal",
  "damaged_in_transit",
  "wrong_item",
  "missing_item",
  "expired_product",
  "counterfeit_suspect",
];

/** Cayma süresinin son günü (teslimden 14 gün); teslim tarihi yoksa null. */
export function withdrawalDeadline(deliveredAt) {
  const d = deliveredAt ? new Date(deliveredAt) : null;
  if (!d || Number.isNaN(d.getTime())) return null;
  return new Date(d.getTime() + 14 * 24 * 3600 * 1000);
}

/**
 * Aynı sepet için aynı anahtar: çift tıklama ya da geri dönüp yeniden denemek ikinci sipariş açmaz.
 * Sepet değişince yeni anahtar üretilir.
 */
export function checkoutKey(items) {
  const signature = JSON.stringify(items.map((i) => [i.offer_id, i.quantity]).sort());
  const store = "rebi_checkout_key_v1";
  try {
    const saved = JSON.parse(sessionStorage.getItem(store) || "null");
    if (saved && saved.signature === signature && typeof saved.key === "string") return saved.key;
  } catch {
    /* bozuk kayıt */
  }
  const key = globalThis.crypto?.randomUUID?.() || `${Date.now()}-${Math.random().toString(36).slice(2)}`;
  try {
    sessionStorage.setItem(store, JSON.stringify({ signature, key }));
  } catch {
    /* gizli sekme */
  }
  return key;
}

export function forgetCheckoutKey() {
  try {
    sessionStorage.removeItem("rebi_checkout_key_v1");
  } catch {
    /* yok */
  }
}

/** Siparişin alıcıya gösterilecek tek durumu (alt siparişlerin en geride olanı). */
export function orderStage(order) {
  if (!order) return "pending";
  const pay = order.payment_status;
  if (pay === "failed") return "failed";
  if (pay === "refunded") return "refunded";
  if (pay !== "paid" && pay !== "partially_refunded") return order.needs_attention ? "review" : "pending";
  const subs = Array.isArray(order.sub_orders) ? order.sub_orders : [];
  const rank = ["paid", "accepted", "preparing", "ready_for_pickup", "in_transit", "delivered", "completed"];
  let low = rank.length - 1;
  for (const s of subs) {
    const i = rank.indexOf(s.status);
    if (i >= 0) low = Math.min(low, i);
  }
  return subs.length ? rank[low] : "paid";
}

/** Kuruşlu tutar (ödeme ve sipariş ekranları kuruşu yuvarlamaz). */
export function formatMoney(minor, currency = "TRY", lang = "tr") {
  if (typeof minor !== "number") return "";
  const locale = String(lang || "tr").startsWith("en") ? "en-TR" : "tr-TR";
  try {
    return new Intl.NumberFormat(locale, { style: "currency", currency, minimumFractionDigits: 2 }).format(minor / 100);
  } catch {
    return `₺${(minor / 100).toFixed(2)}`;
  }
}

const ADDRESS_KEY = "rebi_shop_address_v1";

/** Son kullanılan teslimat adresi yalnız bu cihazda, kullanıcıya bağlı tutulur. */
export function loadSavedAddress(userId) {
  try {
    const saved = JSON.parse(localStorage.getItem(ADDRESS_KEY) || "null");
    return saved && saved.userId === userId ? saved.address : null;
  } catch {
    return null;
  }
}

export function saveAddress(userId, address) {
  try {
    localStorage.setItem(ADDRESS_KEY, JSON.stringify({ userId, address }));
  } catch {
    /* kota */
  }
}

export function forgetSavedAddress() {
  try {
    localStorage.removeItem(ADDRESS_KEY);
  } catch {
    /* yok */
  }
}

/** Türkiye cep telefonu: 05xx… ya da +905xx… → +905xxxxxxxxx; geçersizse "". */
export function normalizePhone(raw) {
  const digits = String(raw || "").replace(/\D/g, "");
  let local = digits;
  if (local.startsWith("90")) local = local.slice(2);
  if (local.startsWith("0")) local = local.slice(1);
  return /^5\d{9}$/.test(local) ? `+90${local}` : "";
}

export function addressErrors(a) {
  const errors = {};
  if (String(a.recipient_name || "").trim().length < 3) errors.recipient_name = "shop.errName";
  if (!normalizePhone(a.phone)) errors.phone = "shop.errPhone";
  if (String(a.city || "").trim().length < 2) errors.city = "shop.errCity";
  if (String(a.district || "").trim().length < 2) errors.district = "shop.errDistrict";
  if (String(a.address_line || "").trim().length < 10) errors.address_line = "shop.errAddress";
  return errors;
}

/** Ön bilgilendirmedeki satıcı kimliği: unvan · adres · MERSİS · e-posta · telefon (yalnız dolu alanlar). */
export function sellerIdentityLine(seller, t) {
  if (!seller) return "";
  return [
    seller.legal_name,
    seller.address,
    seller.mersis_no ? `${t("shop.mersis")} ${seller.mersis_no}` : "",
    seller.email,
    seller.phone,
  ]
    .filter(Boolean)
    .join(" · ");
}
