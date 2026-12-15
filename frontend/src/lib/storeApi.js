import { API_URL } from "./supabase";

let statusPromise = null;

/** Satış durumu: `{ open, marketplace }`. Sayfa ömrü boyunca bir kez sorulur. */
export function fetchStoreStatus() {
  if (!statusPromise) {
    statusPromise = fetch(`${API_URL}/store/status`)
      .then((res) => (res.ok ? res.json() : {}))
      .then((data) => ({ open: Boolean(data.open), marketplace: Boolean(data.marketplace) }))
      .catch(() => {
        statusPromise = null;
        return { open: false, marketplace: false };
      });
  }
  return statusPromise;
}

/**
 * Pazaryeri ürününü vitrinin beklediği biçime çevirir. Fiyat ve stok “öne çıkan teklif”ten (buybox) gelir;
 * sepet slug tutar, ödeme anında bu teklifin kimliği kullanılır.
 */
export function fromMarketplaceProduct(product, extra = {}) {
  if (!product) return null;
  const offer = extra.buybox_winner || product.buybox_winner || null;
  const stock = offer ? Number(offer.available_stock || 0) : 0;
  const cargo = Boolean(offer?.cargo_eligible);
  return {
    ...product,
    price_minor: offer ? offer.price_minor : null,
    compare_at_minor: offer?.compare_at_minor ?? null,
    currency: offer?.currency || "TRY",
    offer_id: offer?.offer_id || null,
    seller_name: offer?.merchant_name || "",
    in_stock: stock > 0 && cargo,
    purchasable: Boolean(offer) && stock > 0 && cargo,
    status: offer && stock > 0 ? "active" : "out_of_stock",
  };
}

/** Vitrin listesi / detay. Auth gerekmez. Pazaryeri açıksa ürünler ve fiyatlar oradan gelir. */
export async function fetchStoreProducts(params = {}) {
  const { marketplace } = await fetchStoreStatus();
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v != null && v !== "") q.set(k, String(v));
  }
  const qs = q.toString();
  const base = marketplace ? "/marketplace/products" : "/store/products";
  const res = await fetch(`${API_URL}${base}${qs ? `?${qs}` : ""}`);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.detail?.message || data.detail || "store_list_failed");
  if (!marketplace) return data;
  const products = (Array.isArray(data.products) ? data.products : []).map((p) => fromMarketplaceProduct(p));
  return { open: true, marketplace: true, products };
}

export async function fetchStoreProduct(slug) {
  const { marketplace } = await fetchStoreStatus();
  const base = marketplace ? "/marketplace/products" : "/store/products";
  const res = await fetch(`${API_URL}${base}/${encodeURIComponent(slug)}`);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.detail?.message || data.detail || "store_detail_failed");
  if (!marketplace) return data;
  return { open: true, marketplace: true, product: fromMarketplaceProduct(data.product, data) };
}

export function productLabel(product, lang = "tr") {
  if (!product) return "";
  const en = String(lang || "tr").startsWith("en");
  return (en ? product.name_en : product.name_tr) || product.name_tr || product.slug;
}

export function productSummary(product, lang = "tr") {
  if (!product) return "";
  const en = String(lang || "tr").startsWith("en");
  return (en ? product.summary_en : product.summary_tr) || product.summary_tr || "";
}

/** Gerçek ürün fotoğrafı mı (katalog SVG yer tutucusu değil). */
function isPackshotUrl(url) {
  const u = String(url || "");
  if (!u) return false;
  if (/\.svg(\?|#|$)/i.test(u)) return false;
  if (/\/store\/[a-z0-9_-]+\.svg/i.test(u)) return false;
  return true;
}

/** Katalogda yüklenmiş gerçek ürün fotoğrafı var mı. */
export function hasPackshot(product) {
  const first = Array.isArray(product?.images) ? product.images[0] : null;
  return isPackshotUrl(first?.url);
}

/** İlk stok görseli; yoksa visual’dan /store/{visual}.svg üretir. */
export function productImage(product, lang = "tr") {
  if (!product) return null;
  const en = String(lang || "tr").startsWith("en");
  const first = Array.isArray(product.images) ? product.images[0] : null;
  if (first?.url) {
    const packshot = isPackshotUrl(first.url);
    return {
      url: first.url,
      alt: (en ? first.alt_en : first.alt_tr) || productLabel(product, lang),
      packshot,
    };
  }
  if (product.visual) {
    return {
      url: `/store/${product.visual}.svg`,
      alt: productLabel(product, lang),
      packshot: false,
    };
  }
  return null;
}

/** Fiyat kuruştan; yoksa null (UI “yakında” gösterir). */
export function formatPrice(product, lang = "tr") {
  const minor = product?.price_minor;
  if (typeof minor !== "number" || minor <= 0) return null;
  const amount = minor / 100;
  const locale = String(lang || "tr").startsWith("en") ? "en-TR" : "tr-TR";
  const currency = product.currency || "TRY";
  try {
    return new Intl.NumberFormat(locale, { style: "currency", currency, maximumFractionDigits: 0 }).format(amount);
  } catch {
    return `₺${amount.toFixed(0)}`;
  }
}

export const TYPE_I18N = {
  cleanser: "store.typeCleanser",
  toner: "store.typeToner",
  serum: "store.typeSerum",
  moisturizer: "store.typeMoisturizer",
  sunscreen: "store.typeSunscreen",
  mask: "store.typeMask",
  other: "store.typeOther",
};
