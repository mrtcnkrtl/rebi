import { API_URL } from "./supabase";
import { apiAuthHeaders } from "./apiAuth";

/** Satıcı ve yönetim paneli uçları. Yetki sunucuda denetlenir; burada yalnız çağrı ve hata okuma var. */

async function call(path, { method = "GET", body, userId } = {}) {
  const url = new URL(`${API_URL}${path}`, window.location.origin);
  // Yerel geliştirmede (JWT kapalı) sunucu kullanıcıyı sorgudan okur; canlıda yok sayılır.
  if (userId && import.meta.env.DEV) url.searchParams.set("user_id", userId);
  const res = await fetch(url.toString(), {
    method,
    headers: { ...(body ? { "Content-Type": "application/json" } : {}), ...(await apiAuthHeaders()) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const detail = data?.detail;
    const message =
      (detail && (detail.message || (typeof detail === "string" ? detail : ""))) ||
      (Array.isArray(detail) ? detail.map((d) => d.msg).join(" ") : "") ||
      `HTTP ${res.status}`;
    const err = new Error(message);
    err.code = detail?.code || "";
    err.status = res.status;
    throw err;
  }
  return data;
}

export const panelApi = {
  // Pazaryeri kapalıyken uç yoktur (404): panel "yetkin yok" der, hata göstermez.
  me: (userId) =>
    call("/merchant/me", { userId }).catch((err) => {
      if (err.status === 404) return { merchants: [], is_admin: false };
      throw err;
    }),
  subOrders: (merchantId) => call(`/merchant/${merchantId}/sub-orders`),
  decide: (merchantId, subId, accept, reason) =>
    call(`/merchant/${merchantId}/sub-orders/${subId}/decision`, { method: "POST", body: { accept, reason: reason || null } }),
  dispatch: (merchantId, subId, carrierCode, trackingNumber) =>
    call(`/merchant/${merchantId}/sub-orders/${subId}/dispatch`, {
      method: "POST",
      body: { carrier_code: carrierCode, tracking_number: trackingNumber },
    }),
  markDelivered: (merchantId, subId) =>
    call(`/merchant/${merchantId}/sub-orders/${subId}/shipment-status`, { method: "POST", body: { status: "delivered" } }),
  respondDispute: (merchantId, disputeId, accept, note) =>
    call(`/merchant/${merchantId}/disputes/${disputeId}/respond`, { method: "POST", body: { accept, note } }),
  returnReceived: (merchantId, disputeId) => call(`/merchant/${merchantId}/disputes/${disputeId}/return-received`, { method: "POST" }),
  offers: (merchantId) => call(`/merchant/${merchantId}/offers`),
  updateOffer: (merchantId, offerId, patch) => call(`/merchant/${merchantId}/offers/${offerId}`, { method: "PATCH", body: patch }),
  overview: () => call("/admin/marketplace/overview"),
  reviewOrder: (orderId, note) => call(`/admin/marketplace/orders/${orderId}/review`, { method: "POST", body: { note } }),
  decideKyc: (merchantId, approve, reason) =>
    call(`/admin/marketplace/merchants/${merchantId}/kyc`, { method: "POST", body: { approve, reason: reason || null } }),
  resolveDispute: (disputeId, approveRefund, note) =>
    call(`/admin/marketplace/disputes/${disputeId}/resolve`, {
      method: "POST",
      body: { approve_refund: approveRefund, resolution_note: note },
    }),
};

export const CARRIERS = ["yurtici", "aras", "mng", "ptt", "surat", "hepsijet", "kolaygelsin"];

/** Satıcı siparişlerini iş sırasına göre gruplar: önce onay bekleyen, sonra hazırlanacak, yolda, biten. */
export function groupSubOrders(subs) {
  const groups = { returns: [], new: [], prepare: [], shipped: [], done: [], closed: [] };
  for (const s of subs || []) {
    if (s.status === "dispute_opened") groups.returns.push(s);
    else if (s.status === "paid") groups.new.push(s);
    else if (s.status === "accepted" || s.status === "preparing") groups.prepare.push(s);
    else if (s.status === "ready_for_pickup" || s.status === "in_transit") groups.shipped.push(s);
    else if (s.status === "delivered" || s.status === "completed") groups.done.push(s);
    else groups.closed.push(s);
  }
  return groups;
}

/** "549,90" / "549.9" / "549" → kuruş; geçersizse null. */
export function parsePriceInput(text) {
  const clean = String(text || "").trim().replace(/\s|₺/g, "").replace(/\.(?=\d{3}(\D|$))/g, "").replace(",", ".");
  if (!/^\d+(\.\d{1,2})?$/.test(clean)) return null;
  const minor = Math.round(Number(clean) * 100);
  return minor > 0 ? minor : null;
}
