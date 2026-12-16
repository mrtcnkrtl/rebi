import { useEffect, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { useTranslation } from "react-i18next";
import { AlertTriangle, ArrowLeft, CheckCircle2, Clock, Loader2, Package, XCircle } from "lucide-react";
import LegalLinks from "../components/LegalLinks";
import { useAuth } from "../context/AuthContext";
import { clearCart } from "../lib/storeCart";
import { fetchMyOrder, fetchMyOrders, forgetCheckoutKey, formatMoney, orderStage, sellerIdentityLine } from "../lib/shopApi";

const STAGE_STEPS = ["paid", "preparing", "in_transit", "delivered"];

function stageIndex(stage) {
  if (stage === "accepted") return 1;
  if (stage === "ready_for_pickup") return 1;
  if (stage === "completed") return 3;
  return STAGE_STEPS.indexOf(stage);
}

function StageBadge({ stage, t }) {
  const tone =
    stage === "failed"
      ? "bg-red-50 text-red-800"
      : stage === "pending" || stage === "review"
        ? "bg-honey/25 text-ink"
        : "bg-teal-50 text-teal-900";
  return <span className={`inline-flex rounded-full px-2.5 py-1 text-xs font-bold ${tone}`}>{t(`shop.stage_${stage}`)}</span>;
}

function Progress({ stage, t }) {
  const at = stageIndex(stage);
  if (at < 0) return null;
  return (
    <ol className="mt-4 grid grid-cols-4 gap-1.5" aria-label={t("shop.progressLabel")}>
      {STAGE_STEPS.map((s, i) => (
        <li key={s}>
          <span className={`block h-1.5 rounded-full ${i <= at ? "bg-teal-700" : "bg-rule"}`} />
          <span className={`mt-1.5 block text-[11px] font-semibold ${i <= at ? "text-ink" : "text-ink-soft"}`}>{t(`shop.stage_${s}`)}</span>
        </li>
      ))}
    </ol>
  );
}

function fmtAccepted(iso, lang) {
  if (!iso) return "";
  try {
    return new Date(iso).toLocaleString(String(lang).startsWith("en") ? "en-GB" : "tr-TR", {
      day: "numeric",
      month: "long",
      year: "numeric",
      hour: "2-digit",
      minute: "2-digit",
    });
  } catch {
    return "";
  }
}

export function OrderCard({ order, lang, t, open = false }) {
  const stage = orderStage(order);
  const date = order.created_at ? new Date(order.created_at) : null;
  return (
    <article className="rounded-2xl border border-rule bg-white p-5">
      <header className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <p className="font-semibold text-ink">{order.order_no}</p>
          {date ? (
            <p className="text-xs text-ink-soft">
              {date.toLocaleDateString(String(lang).startsWith("en") ? "en-GB" : "tr-TR", { day: "numeric", month: "long", year: "numeric" })}
            </p>
          ) : null}
        </div>
        <div className="text-right">
          <StageBadge stage={stage} t={t} />
          <p className="mt-1 font-display text-lg tabular-nums">{formatMoney(order.grand_total_minor, order.currency, lang)}</p>
        </div>
      </header>
      <Progress stage={stage} t={t} />
      <details className="mt-4 group" open={open}>
        <summary className="cursor-pointer text-sm font-semibold text-teal-800">{t("shop.orderDetails")}</summary>
        <div className="mt-3 space-y-3">
          {(order.sub_orders || []).map((sub) => (
            <div key={sub.id} className="rounded-xl bg-paper p-3 text-sm">
              <div className="flex justify-between gap-2">
                <span className="font-semibold">{sub.merchant_name}</span>
                <StageBadge stage={sub.status === "payment_failed" ? "failed" : sub.status === "pending_payment" ? "pending" : sub.status} t={t} />
              </div>
              <ul className="mt-2 space-y-1">
                {(sub.items || []).map((it) => (
                  <li key={it.id} className="flex justify-between gap-3">
                    <span>
                      {it.quantity}× {it.product_snapshot?.name_tr || ""}
                    </span>
                    <span className="tabular-nums">{formatMoney(it.line_gross_minor, order.currency, lang)}</span>
                  </li>
                ))}
              </ul>
              {sub.cargo?.tracking_number ? (
                <p className="mt-2 text-xs text-ink-soft">
                  {t("shop.tracking")}: <span className="font-semibold text-ink">{sub.cargo.carrier_code} {sub.cargo.tracking_number}</span>
                </p>
              ) : null}
            </div>
          ))}
          {order.shipping_address_snapshot ? (
            <p className="text-xs text-ink-soft">
              {t("shop.deliverTo")}: {order.shipping_address_snapshot.recipient_name} · {order.shipping_address_snapshot.district} /{" "}
              {order.shipping_address_snapshot.city}
            </p>
          ) : null}
          {order.sales_contract?.pre_info ? (
            <div className="rounded-xl border border-rule p-3 text-xs text-ink-soft">
              <p className="font-semibold text-ink">{t("shop.preInfoAccepted", { date: fmtAccepted(order.sales_contract.accepted_at, lang) })}</p>
              {(order.sales_contract.pre_info.packages || []).map((p, i) => (
                <p key={i} className="mt-1">
                  {t("shop.soldBy")}: {sellerIdentityLine(p.seller, t)}
                </p>
              ))}
              <p className="mt-1">
                <Link to="/urun-on-bilgilendirme" className="font-semibold text-teal-800 underline underline-offset-2">
                  {t("legal.goodsPreInfoTitle")}
                </Link>
                {" · "}
                <Link to="/urun-mesafeli-satis" className="font-semibold text-teal-800 underline underline-offset-2">
                  {t("legal.goodsDistanceTitle")}
                </Link>
              </p>
            </div>
          ) : null}
        </div>
      </details>
    </article>
  );
}

function Shell({ title, children, t }) {
  return (
    <div className="min-h-screen bg-paper text-ink">
      <div className="mx-auto max-w-3xl px-4 py-8 sm:px-6 sm:py-10">
        <Link to="/magaza" className="inline-flex items-center gap-1.5 text-sm font-medium text-teal-700 hover:text-teal-800">
          <ArrowLeft className="h-4 w-4" />
          {t("store.backToStore")}
        </Link>
        <h1 className="mt-4 font-display text-4xl font-medium tracking-tight">{title}</h1>
        {children}
        <div className="mt-12 border-t border-rule pt-6">
          <LegalLinks />
        </div>
      </div>
    </div>
  );
}

const RESULT_ICON = { paid: CheckCircle2, failed: XCircle, review: AlertTriangle, pending: Clock };

/** iyzico dönüşü: /magaza/siparis?order=…&status=… — durum sunucudan yeniden okunur, adresteki değere güvenilmez. */
export function OrderResult() {
  const { t, i18n } = useTranslation();
  const lang = i18n.resolvedLanguage || i18n.language || "tr";
  const { user } = useAuth();
  const [params] = useSearchParams();
  const orderId = params.get("order") || "";
  const [order, setOrder] = useState(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    if (!orderId || !user) return undefined;
    let cancelled = false;
    let tries = 0;
    let timer = null;
    const load = async () => {
      try {
        const { order: o } = await fetchMyOrder(user.id, orderId);
        if (cancelled) return;
        setOrder(o);
        if (o.payment_status === "paid") {
          clearCart();
          forgetCheckoutKey();
        } else if (o.payment_status === "pending" && !o.needs_attention && tries < 5) {
          tries += 1;
          timer = setTimeout(load, 2500);
        }
      } catch {
        if (!cancelled) setFailed(true);
      }
    };
    load();
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
    };
  }, [orderId, user]);

  const stage = order ? orderStage(order) : orderId ? "loading" : "unknown";
  const head = order ? (stage === "failed" || stage === "review" || stage === "pending" ? stage : "paid") : stage;
  const Icon = RESULT_ICON[head] || Package;

  return (
    <Shell title={t("shop.resultTitle")} t={t}>
      <div className="mt-6 rounded-[1.75rem] border border-rule bg-white p-6" role="status">
        {stage === "loading" && !failed ? (
          <p className="flex items-center gap-2 text-ink-soft">
            <Loader2 className="h-5 w-5 animate-spin" />
            {t("shop.checkingPayment")}
          </p>
        ) : (
          <div className="flex gap-4">
            <Icon className={`h-9 w-9 shrink-0 ${head === "failed" ? "text-red-700" : head === "paid" ? "text-teal-700" : "text-amber-600"}`} />
            <div>
              <h2 className="font-display text-2xl font-medium">{t(`shop.result_${failed || !order ? "unknown" : head}`)}</h2>
              <p className="mt-1 text-sm text-ink-soft">{t(`shop.resultBody_${failed || !order ? "unknown" : head}`)}</p>
            </div>
          </div>
        )}
      </div>
      {order ? (
        <div className="mt-6">
          <OrderCard order={order} lang={lang} t={t} open />
        </div>
      ) : null}
      <div className="mt-6 flex flex-wrap gap-3">
        {head === "failed" ? (
          <Link to="/magaza/odeme" className="rounded-xl bg-ink px-4 py-2.5 text-sm font-bold text-paper">
            {t("shop.retryPayment")}
          </Link>
        ) : null}
        <Link to="/magaza/siparislerim" className="rounded-xl border border-rule bg-white px-4 py-2.5 text-sm font-bold text-ink">
          {t("shop.myOrders")}
        </Link>
      </div>
    </Shell>
  );
}

export default function MyOrders() {
  const { t, i18n } = useTranslation();
  const lang = i18n.resolvedLanguage || i18n.language || "tr";
  const { user } = useAuth();
  const [orders, setOrders] = useState(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    if (!user) return undefined;
    let cancelled = false;
    fetchMyOrders(user.id)
      .then((data) => !cancelled && setOrders(Array.isArray(data.orders) ? data.orders : []))
      .catch(() => !cancelled && setFailed(true));
    return () => {
      cancelled = true;
    };
  }, [user]);

  return (
    <Shell title={t("shop.myOrders")} t={t}>
      {failed ? (
        <p className="mt-6 rounded-xl bg-red-50 px-4 py-3 text-sm text-red-800" role="alert">
          {t("shop.errOrders")}
        </p>
      ) : orders === null ? (
        <p className="mt-6 flex items-center gap-2 text-ink-soft" role="status">
          <Loader2 className="h-5 w-5 animate-spin" />
          {t("shop.loadingOrders")}
        </p>
      ) : orders.length === 0 ? (
        <div className="mt-6 rounded-2xl border border-rule bg-white p-6">
          <p className="text-ink">{t("shop.noOrders")}</p>
          <Link to="/magaza" className="mt-4 inline-flex rounded-xl bg-ink px-4 py-2.5 text-sm font-bold text-paper">
            {t("store.backToStore")}
          </Link>
        </div>
      ) : (
        <div className="mt-6 space-y-4">
          {orders.map((o) => (
            <OrderCard key={o.id} order={o} lang={lang} t={t} />
          ))}
        </div>
      )}
      <p className="mt-8 text-sm text-ink-soft">
        {t("shop.helpNote")}{" "}
        <Link to="/destek" className="font-semibold text-teal-800 underline underline-offset-2">
          {t("shop.support")}
        </Link>
      </p>
    </Shell>
  );
}
