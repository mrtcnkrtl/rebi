import { useEffect, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { useTranslation } from "react-i18next";
import { AlertTriangle, ArrowLeft, CheckCircle2, Clock, Loader2, Package, XCircle } from "lucide-react";
import LegalLinks from "../components/LegalLinks";
import { useAuth } from "../context/AuthContext";
import { clearCart } from "../lib/storeCart";
import {
  fetchMyOrder,
  fetchMyOrders,
  forgetCheckoutKey,
  formatMoney,
  openReturnRequest,
  orderStage,
  RETURN_PHOTO_LIMIT,
  RETURN_REASONS,
  sellerIdentityLine,
  uploadReturnPhoto,
  withdrawalDeadline,
} from "../lib/shopApi";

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

function shortDate(d, lang) {
  return d.toLocaleDateString(String(lang).startsWith("en") ? "en-GB" : "tr-TR", { day: "numeric", month: "long" });
}

/** Paketin iade talepleri ve (teslim edilmişse) yeni talep formu. */
function ReturnSection({ sub, currency, lang, t, onChanged }) {
  const { user } = useAuth();
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("unopened_withdrawal");
  const [sealIntact, setSealIntact] = useState(false);
  const [description, setDescription] = useState("");
  const [itemId, setItemId] = useState("");
  const [photos, setPhotos] = useState([]);
  const [uploading, setUploading] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const disputes = sub.disputes || [];
  const deadline = withdrawalDeadline(sub.delivered_at);
  const withdrawalOpen = deadline ? deadline.getTime() > Date.now() : true;
  const isWithdrawal = reason === "unopened_withdrawal";
  const canSend = isWithdrawal ? sealIntact && withdrawalOpen : description.trim().length >= 10;
  const items = sub.items || [];
  // Teslim onayından sonra da (ayıplı mal, 2 yıl) bir talep açılabilir; sonuçlanmış talep yeniden açılmaz.
  const canReport = sub.status === "delivered" || (sub.status === "completed" && disputes.length === 0);

  const send = async (e) => {
    e.preventDefault();
    if (!user || !canSend) return;
    setBusy(true);
    setError("");
    try {
      await openReturnRequest(user.id, sub.id, {
        reason,
        hygieneSealIntact: isWithdrawal ? sealIntact : false,
        description: description.trim(),
        itemId,
        photos: isWithdrawal ? [] : photos.map((p) => p.path),
      });
      setOpen(false);
      onChanged?.();
    } catch (err) {
      setError(err?.message || t("shop.returnFailed"));
    } finally {
      setBusy(false);
    }
  };

  const addPhotos = async (e) => {
    const files = Array.from(e.target.files || []).slice(0, RETURN_PHOTO_LIMIT - photos.length);
    e.target.value = "";
    if (!user || !files.length) return;
    setUploading(true);
    setError("");
    try {
      for (const file of files) {
        const { path } = await uploadReturnPhoto(user.id, sub.id, file);
        setPhotos((prev) => [...prev, { path, name: file.name }]);
      }
    } catch (err) {
      setError(err?.message || t("shop.returnPhotoFailed"));
    } finally {
      setUploading(false);
    }
  };

  return (
    <div className="mt-3 border-t border-dashed border-rule pt-3">
      {disputes.map((d) => (
        <div key={d.id} className="mb-2 rounded-lg bg-white px-3 py-2 text-xs" role="status">
          <p className="font-semibold text-ink">
            {t(`shop.reason_${d.reason}`)} · {t(`shop.returnStatus_${d.status}`)}
          </p>
          {d.photo_count ? <p className="text-ink-soft">{t("shop.returnPhotoCount", { count: d.photo_count })}</p> : null}
          {d.status === "approved_refund" && d.refunded_minor ? (
            <p className="text-ink-soft">{t("shop.returnRefunded", { amount: formatMoney(d.refunded_minor, currency, lang) })}</p>
          ) : null}
          {d.resolution_note && (d.status === "approved_refund" || d.status === "rejected") ? (
            <p className="text-ink-soft">“{d.resolution_note}”</p>
          ) : null}
          {d.status === "merchant_review" || d.status === "admin_arbitration" || d.status === "opened" ? (
            <p className="text-ink-soft">{t("shop.returnNext")}</p>
          ) : null}
          {d.status === "return_shipping" ? (
            <>
              <p className="text-ink-soft">{t("shop.returnShipBack")}</p>
              {d.return_instructions ? <p className="mt-1 rounded bg-paper p-1.5 text-ink">“{d.return_instructions}”</p> : null}
            </>
          ) : null}
        </div>
      ))}

      {canReport && !open ? (
        <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
          <button type="button" onClick={() => setOpen(true)} className="text-sm font-semibold text-teal-800 underline underline-offset-2">
            {t("shop.returnOpen")}
          </button>
          {deadline ? (
            <span className="text-xs text-ink-soft">
              {withdrawalOpen ? t("shop.returnDeadline", { date: shortDate(deadline, lang) }) : t("shop.returnDeadlinePassed")}
            </span>
          ) : null}
        </div>
      ) : null}
      {sub.status === "completed" && !canReport ? <p className="text-xs text-ink-soft">{t("shop.returnByEmail")}</p> : null}

      {canReport && open ? (
        <form onSubmit={send} className="space-y-3 text-sm" aria-label={t("shop.returnTitle")}>
          <p className="font-semibold text-ink">{t("shop.returnTitle")}</p>
          <fieldset className="space-y-1.5">
            <legend className="sr-only">{t("shop.returnReason")}</legend>
            {RETURN_REASONS.map((r) => (
              <label key={r} className="flex items-start gap-2">
                <input type="radio" name={`reason-${sub.id}`} value={r} checked={reason === r} onChange={() => setReason(r)} className="mt-1 accent-teal-700" />
                <span>
                  {t(`shop.reason_${r}`)}
                  {r === "unopened_withdrawal" ? <span className="block text-xs text-ink-soft">{t("shop.reasonWithdrawalHint")}</span> : null}
                </span>
              </label>
            ))}
          </fieldset>
          {items.length > 1 ? (
            <label className="block">
              <span className="text-xs font-semibold">{t("shop.returnItem")}</span>
              <select value={itemId} onChange={(e) => setItemId(e.target.value)} className="mt-1 block w-full rounded-lg border border-rule bg-white px-2 py-2">
                <option value="">{t("shop.returnAllItems")}</option>
                {items.map((it) => (
                  <option key={it.id} value={it.id}>
                    {it.quantity}× {it.product_snapshot?.name_tr || ""}
                  </option>
                ))}
              </select>
            </label>
          ) : null}
          {isWithdrawal ? (
            <>
              <label className="flex items-start gap-2">
                <input type="checkbox" checked={sealIntact} onChange={(e) => setSealIntact(e.target.checked)} className="mt-0.5 h-4 w-4 accent-teal-700" />
                <span>{t("shop.sealIntactConfirm")}</span>
              </label>
              {!withdrawalOpen ? <p className="text-xs text-red-700">{t("shop.returnDeadlinePassed")}</p> : null}
              <p className="text-xs text-ink-soft">{t("shop.returnShippingNote")}</p>
            </>
          ) : (
            <>
              <label className="block">
                <span className="text-xs font-semibold">{t("shop.returnDescribe")}</span>
                <textarea
                  value={description}
                  onChange={(e) => setDescription(e.target.value)}
                  rows={3}
                  maxLength={1000}
                  className="mt-1 block w-full rounded-lg border border-rule bg-white px-2 py-2"
                />
              </label>
              <div>
                <span className="text-xs font-semibold">{t("shop.returnPhotos")}</span>
                {photos.length ? (
                  <ul className="mt-1 space-y-1 text-xs">
                    {photos.map((p) => (
                      <li key={p.path} className="flex items-center justify-between gap-2 rounded-lg bg-white px-2 py-1">
                        <span className="truncate">{p.name}</span>
                        <button type="button" className="font-semibold text-ink-soft underline" onClick={() => setPhotos((prev) => prev.filter((x) => x.path !== p.path))}>
                          {t("shop.returnPhotoRemove")}
                        </button>
                      </li>
                    ))}
                  </ul>
                ) : null}
                {photos.length < RETURN_PHOTO_LIMIT ? (
                  <label className="mt-1 inline-flex min-h-[36px] cursor-pointer items-center gap-1.5 rounded-xl border border-rule bg-white px-3 text-xs font-bold">
                    {uploading ? <Loader2 className="h-4 w-4 animate-spin" /> : null}
                    {t("shop.returnPhotoAdd")}
                    <input type="file" accept="image/jpeg,image/png,image/webp,image/heic" multiple className="sr-only" disabled={uploading} onChange={addPhotos} />
                  </label>
                ) : null}
                <p className="mt-1 text-xs text-ink-soft">{t("shop.returnPhotoHint", { count: RETURN_PHOTO_LIMIT })}</p>
              </div>
            </>
          )}
          {error ? (
            <p className="rounded-lg bg-red-50 px-3 py-2 text-xs text-red-800" role="alert">
              {error}
            </p>
          ) : null}
          <div className="flex gap-2">
            <button type="submit" disabled={!canSend || busy || uploading} className="inline-flex min-h-[40px] items-center gap-1.5 rounded-xl bg-ink px-3.5 text-sm font-bold text-paper disabled:opacity-50">
              {busy ? <Loader2 className="h-4 w-4 animate-spin" /> : null}
              {t("shop.returnSend")}
            </button>
            <button type="button" onClick={() => setOpen(false)} className="min-h-[40px] rounded-xl border border-rule bg-white px-3.5 text-sm font-bold">
              {t("shop.returnCancel")}
            </button>
          </div>
        </form>
      ) : null}
    </div>
  );
}

export function OrderCard({ order, lang, t, open = false, onChanged }) {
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
                  {t("shop.tracking")}: <span className="font-semibold text-ink">{t(`panel.carrier_${sub.cargo.carrier_code}`, { defaultValue: sub.cargo.carrier_code })} {sub.cargo.tracking_number}</span>
                </p>
              ) : null}
              {sub.status === "delivered" || sub.status === "completed" || (sub.disputes || []).length ? (
                <ReturnSection sub={sub} currency={order.currency} lang={lang} t={t} onChanged={onChanged} />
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
  const [version, setVersion] = useState(0);

  useEffect(() => {
    if (!user) return undefined;
    let cancelled = false;
    fetchMyOrders(user.id)
      .then((data) => !cancelled && setOrders(Array.isArray(data.orders) ? data.orders : []))
      .catch(() => !cancelled && setFailed(true));
    return () => {
      cancelled = true;
    };
  }, [user, version]);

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
            <OrderCard key={o.id} order={o} lang={lang} t={t} onChanged={() => setVersion((v) => v + 1)} />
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
