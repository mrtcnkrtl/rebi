import { useEffect, useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { useTranslation } from "react-i18next";
import { ArrowLeft, Loader2, Lock, PackageCheck, Snowflake, Truck } from "lucide-react";
import LegalLinks from "../components/LegalLinks";
import { useAuth } from "../context/AuthContext";
import { getCartLines } from "../lib/storeCart";
import { fetchStoreProducts } from "../lib/storeApi";
import {
  cartToMarketplaceLines,
  addressErrors,
  checkoutKey,
  formatMoney,
  loadSavedAddress,
  normalizePhone,
  quoteCart,
  saveAddress,
  startCheckout,
  sellerIdentityLine,
} from "../lib/shopApi";

const EMPTY_ADDRESS = {
  recipient_name: "",
  phone: "",
  city: "",
  district: "",
  address_line: "",
  building_floor_apt: "",
  delivery_note: "",
};

function Field({ id, label, value, onChange, error, t, autoComplete, as = "input", optional = false, inputMode }) {
  const Tag = as;
  return (
    <label htmlFor={id} className="block">
      <span className="text-sm font-semibold text-ink">
        {label}
        {optional ? <span className="ml-1 font-normal text-ink-soft">{t("shop.optional")}</span> : null}
      </span>
      <Tag
        id={id}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        autoComplete={autoComplete}
        inputMode={inputMode}
        rows={as === "textarea" ? 3 : undefined}
        aria-invalid={error ? "true" : undefined}
        aria-describedby={error ? `${id}-err` : undefined}
        className={`mt-1.5 block w-full rounded-xl border bg-white px-3.5 py-2.5 text-[15px] text-ink outline-none transition focus:border-teal-600 focus:ring-2 focus:ring-teal-600/20 ${
          error ? "border-red-400" : "border-rule"
        }`}
      />
      {error ? (
        <span id={`${id}-err`} className="mt-1 block text-xs font-medium text-red-700">
          {t(error)}
        </span>
      ) : null}
    </label>
  );
}

/** Siparişe özel ön bilgilerin satıcı ve tutar dışındaki kısmı; onay kutularından önce, ödeme ekranında görünür. */
function PreInfoNotes({ address, t }) {
  const shipTo = [address.recipient_name, address.address_line, [address.district, address.city].filter(Boolean).join(" / ")]
    .filter((x) => String(x || "").trim())
    .join(" · ");
  return (
    <div className="mt-4 rounded-2xl border border-rule bg-white p-4 text-sm" aria-labelledby="preinfo-h">
      <h3 id="preinfo-h" className="font-semibold text-ink">{t("shop.preInfoBoxTitle")}</h3>
      <ul className="mt-2 list-disc space-y-1 pl-5 text-ink-soft">
        <li>{t("shop.preInfoShipTo", { address: shipTo || t("shop.preInfoShipToEmpty") })}</li>
        <li>{t("shop.preInfoDelivery")}</li>
        <li>{t("shop.preInfoPayment")}</li>
        <li>{t("shop.preInfoWithdrawal")}</li>
        <li>{t("shop.preInfoHygiene")}</li>
        <li>{t("shop.preInfoRecord")}</li>
      </ul>
    </div>
  );
}

function SellerBox({ sub, lang, t }) {
  return (
    <section className="rounded-2xl border border-rule bg-white p-4">
      <div className="flex items-start justify-between gap-3">
        <div>
          <p className="text-xs font-bold uppercase tracking-[0.14em] text-teal-700">{t("shop.soldBy")}</p>
          <p className="font-semibold text-ink">{sub.merchant_name}</p>
          {sub.seller ? <p className="mt-0.5 text-xs leading-relaxed text-ink-soft">{sellerIdentityLine(sub.seller, t)}</p> : null}
        </div>
        <span className="inline-flex items-center gap-1 rounded-full bg-paper px-2.5 py-1 text-xs font-semibold text-ink-soft">
          <Truck className="h-3.5 w-3.5" />
          {t("shop.cargo")}
        </span>
      </div>
      <ul className="mt-3 divide-y divide-rule">
        {(sub.items || []).map((it) => (
          <li key={it.offer_id} className="flex items-baseline justify-between gap-3 py-2 text-sm">
            <span className="min-w-0 text-ink">
              <span className="font-semibold">{it.quantity}×</span> {it.name_tr}
              <span className="block text-xs text-ink-soft">{it.size_label}</span>
            </span>
            <span className="shrink-0 font-semibold tabular-nums text-ink">{formatMoney(it.line_gross_minor, "TRY", lang)}</span>
          </li>
        ))}
      </ul>
      {sub.requires_thermal_packaging ? (
        <p className="mt-2 flex items-center gap-1.5 text-xs text-teal-800">
          <Snowflake className="h-3.5 w-3.5" />
          {t("shop.thermal")}
        </p>
      ) : null}
      <div className="mt-2 flex justify-between border-t border-dashed border-rule pt-2 text-sm text-ink-soft">
        <span>{t("shop.delivery")}</span>
        <span className="tabular-nums">
          {sub.delivery_fee_buyer_minor > 0 ? formatMoney(sub.delivery_fee_buyer_minor, "TRY", lang) : t("shop.free")}
        </span>
      </div>
    </section>
  );
}

export default function Checkout() {
  const { t, i18n } = useTranslation();
  const lang = i18n.resolvedLanguage || i18n.language || "tr";
  const { user } = useAuth();
  const [stage, setStage] = useState("loading"); // loading | ready | empty | error
  const [items, setItems] = useState([]);
  const [missing, setMissing] = useState([]);
  const [quote, setQuote] = useState(null);
  const [address, setAddress] = useState(() => ({ ...EMPTY_ADDRESS, ...(loadSavedAddress(user?.id) || {}) }));
  const [showErrors, setShowErrors] = useState(false);
  const [preInfo, setPreInfo] = useState(false);
  const [distance, setDistance] = useState(false);
  const [paying, setPaying] = useState(false);
  const [payError, setPayError] = useState("");

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const lines = getCartLines();
        if (!lines.length) {
          if (!cancelled) setStage("empty");
          return;
        }
        const { products } = await fetchStoreProducts();
        const mapped = cartToMarketplaceLines(lines, products);
        if (cancelled) return;
        setMissing(mapped.missing);
        setItems(mapped.items);
        if (!mapped.items.length) {
          setStage("empty");
          return;
        }
        const q = await quoteCart(mapped.items);
        if (cancelled) return;
        setQuote(q);
        setStage("ready");
      } catch {
        if (!cancelled) setStage("error");
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  const errors = useMemo(() => addressErrors(address), [address]);
  const unavailable = (quote?.unavailable || []).length > 0;
  const canPay = stage === "ready" && !unavailable && preInfo && distance && !paying;
  const set = (key) => (value) => setAddress((a) => ({ ...a, [key]: value }));

  async function pay(e) {
    e.preventDefault();
    setShowErrors(true);
    setPayError("");
    if (Object.keys(errors).length || !canPay) return;
    const shipping = {
      recipient_name: address.recipient_name.trim(),
      phone: normalizePhone(address.phone),
      city: address.city.trim(),
      district: address.district.trim(),
      address_line: address.address_line.trim(),
      building_floor_apt: address.building_floor_apt.trim() || null,
      delivery_note: address.delivery_note.trim() || null,
    };
    setPaying(true);
    try {
      saveAddress(user.id, { ...address });
      const out = await startCheckout({
        user_id: user.id,
        items,
        shipping_address: shipping,
        return_url: `${window.location.origin}/magaza/siparis`,
        idempotency_key: checkoutKey(items),
        pre_info_accepted: preInfo,
        distance_contract_accepted: distance,
      });
      const url = out?.order?.checkout_url;
      if (!url) throw Object.assign(new Error("no_url"), { code: "payment_init_failed" });
      window.location.assign(url);
    } catch (err) {
      setPaying(false);
      const known = {
        stock_unavailable: "shop.errStock",
        payments_unavailable: "shop.errPaymentsOff",
        payment_init_failed: "shop.errPaymentInit",
        invalid_return_url: "shop.errPaymentInit",
      };
      setPayError(known[err?.code] ? t(known[err.code]) : err?.message || t("shop.errGeneric"));
    }
  }

  const shell = (children) => (
    <div className="min-h-screen bg-paper text-ink">
      <div className="mx-auto max-w-5xl px-4 py-8 sm:px-6 sm:py-10">
        <Link to="/magaza" className="inline-flex items-center gap-1.5 text-sm font-medium text-teal-700 hover:text-teal-800">
          <ArrowLeft className="h-4 w-4" />
          {t("store.backToStore")}
        </Link>
        <h1 className="mt-4 font-display text-4xl font-medium tracking-tight">{t("shop.checkoutTitle")}</h1>
        {children}
        <div className="mt-12 border-t border-rule pt-6">
          <LegalLinks />
        </div>
      </div>
    </div>
  );

  if (stage === "loading") {
    return shell(
      <div className="mt-10 flex items-center gap-2 text-ink-soft" role="status">
        <Loader2 className="h-5 w-5 animate-spin" />
        {t("shop.loadingQuote")}
      </div>,
    );
  }
  if (stage === "empty" || stage === "error") {
    return shell(
      <div className="mt-8 max-w-xl rounded-2xl border border-rule bg-white p-6">
        <p className="text-ink">{stage === "empty" ? t("shop.emptyCheckout") : t("shop.errQuote")}</p>
        <Link to="/magaza" className="mt-4 inline-flex rounded-xl bg-ink px-4 py-2.5 text-sm font-bold text-paper">
          {t("store.backToStore")}
        </Link>
      </div>,
    );
  }

  return shell(
    <form onSubmit={pay} noValidate className="mt-8 grid gap-8 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)] lg:items-start">
      <div className="space-y-8">
        <section aria-labelledby="addr-h">
          <h2 id="addr-h" className="font-display text-2xl font-medium">{t("shop.addressTitle")}</h2>
          <div className="mt-4 grid gap-4 sm:grid-cols-2">
            <div className="sm:col-span-2">
              <Field id="recipient_name" label={t("shop.recipient")} value={address.recipient_name} onChange={set("recipient_name")} error={showErrors && errors.recipient_name} t={t} autoComplete="name" />
            </div>
            <Field id="phone" label={t("shop.phone")} value={address.phone} onChange={set("phone")} error={showErrors && errors.phone} t={t} autoComplete="tel" inputMode="tel" />
            <Field id="city" label={t("shop.city")} value={address.city} onChange={set("city")} error={showErrors && errors.city} t={t} autoComplete="address-level1" />
            <Field id="district" label={t("shop.district")} value={address.district} onChange={set("district")} error={showErrors && errors.district} t={t} autoComplete="address-level2" />
            <Field id="building_floor_apt" label={t("shop.apartment")} value={address.building_floor_apt} onChange={set("building_floor_apt")} t={t} optional />
            <div className="sm:col-span-2">
              <Field id="address_line" as="textarea" label={t("shop.addressLine")} value={address.address_line} onChange={set("address_line")} error={showErrors && errors.address_line} t={t} autoComplete="street-address" />
            </div>
            <div className="sm:col-span-2">
              <Field id="delivery_note" label={t("shop.note")} value={address.delivery_note} onChange={set("delivery_note")} t={t} optional />
            </div>
          </div>
        </section>

        <section aria-labelledby="sellers-h">
          <h2 id="sellers-h" className="font-display text-2xl font-medium">{t("shop.shipmentsTitle", { count: quote.sub_orders.length })}</h2>
          {quote.sub_orders.length > 1 ? <p className="mt-1 text-sm text-ink-soft">{t("shop.splitNote")}</p> : null}
          <div className="mt-4 space-y-3">
            {quote.sub_orders.map((sub) => (
              <SellerBox key={`${sub.merchant_id}-${sub.branch_id}`} sub={sub} lang={lang} t={t} />
            ))}
          </div>
          <PreInfoNotes address={address} t={t} />
          {missing.length || unavailable ? (
            <p className="mt-3 rounded-xl bg-honey/20 px-3 py-2 text-sm text-ink" role="alert">
              {t("shop.someUnavailable")}
            </p>
          ) : null}
        </section>
      </div>

      <aside className="rounded-[1.75rem] border border-rule bg-white p-6 lg:sticky lg:top-6">
        <h2 className="font-display text-2xl font-medium">{t("shop.summaryTitle")}</h2>
        <dl className="mt-4 space-y-2 text-sm">
          <div className="flex justify-between">
            <dt className="text-ink-soft">{t("shop.subtotal")}</dt>
            <dd className="tabular-nums">{formatMoney(quote.items_subtotal_minor, quote.currency, lang)}</dd>
          </div>
          <div className="flex justify-between">
            <dt className="text-ink-soft">{t("shop.delivery")}</dt>
            <dd className="tabular-nums">
              {quote.delivery_total_minor > 0 ? formatMoney(quote.delivery_total_minor, quote.currency, lang) : t("shop.free")}
            </dd>
          </div>
          <div className="flex items-end justify-between border-t border-rule pt-3">
            <dt className="font-semibold">{t("shop.total")}</dt>
            <dd className="font-display text-2xl font-medium tabular-nums">{formatMoney(quote.grand_total_minor, quote.currency, lang)}</dd>
          </div>
          <p className="text-xs text-ink-soft">{t("shop.vatIncluded")}</p>
        </dl>

        <div className="mt-6 space-y-3 text-sm">
          <label className="flex gap-3">
            <input type="checkbox" checked={preInfo} onChange={(e) => setPreInfo(e.target.checked)} className="mt-0.5 h-5 w-5 shrink-0 accent-teal-700" />
            <span>
              <Link to="/urun-on-bilgilendirme" target="_blank" rel="noopener" className="font-semibold text-teal-800 underline underline-offset-2">
                {t("shop.preInfoLink")}
              </Link>{" "}
              {t("shop.preInfoSuffix")}
            </span>
          </label>
          <label className="flex gap-3">
            <input type="checkbox" checked={distance} onChange={(e) => setDistance(e.target.checked)} className="mt-0.5 h-5 w-5 shrink-0 accent-teal-700" />
            <span>
              <Link to="/urun-mesafeli-satis" target="_blank" rel="noopener" className="font-semibold text-teal-800 underline underline-offset-2">
                {t("shop.distanceLink")}
              </Link>{" "}
              {t("shop.distanceSuffix")}
            </span>
          </label>
          {showErrors && (!preInfo || !distance) ? (
            <p className="text-xs font-medium text-red-700">{t("shop.errContracts")}</p>
          ) : null}
        </div>

        <button
          type="submit"
          disabled={paying || unavailable}
          className="mt-6 inline-flex min-h-[52px] w-full items-center justify-center gap-2 rounded-2xl bg-ink text-[15px] font-bold text-paper shadow-[0_5px_0_#062b27] transition enabled:hover:-translate-y-0.5 disabled:opacity-60"
        >
          {paying ? <Loader2 className="h-5 w-5 animate-spin" /> : <Lock className="h-4 w-4" />}
          {paying ? t("shop.redirecting") : t("shop.payNow", { amount: formatMoney(quote.grand_total_minor, quote.currency, lang) })}
        </button>
        {payError ? (
          <p className="mt-3 rounded-xl bg-red-50 px-3 py-2 text-sm text-red-800" role="alert">
            {payError}
          </p>
        ) : null}
        <p className="mt-4 flex gap-2 text-xs leading-relaxed text-ink-soft">
          <PackageCheck className="h-4 w-4 shrink-0 text-teal-700" />
          {t("shop.secureNote")}
        </p>
      </aside>
    </form>,
  );
}
