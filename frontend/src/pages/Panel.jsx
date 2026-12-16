import { useCallback, useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { useTranslation } from "react-i18next";
import { AlertTriangle, ArrowLeft, Check, Copy, Loader2, PackageCheck, RefreshCw, Truck, X } from "lucide-react";
import { useAuth } from "../context/AuthContext";
import { formatMoney } from "../lib/shopApi";
import { CARRIERS, groupSubOrders, panelApi, parsePriceInput } from "../lib/panelApi";

const btn = "inline-flex min-h-[40px] items-center justify-center gap-1.5 rounded-xl px-3.5 text-sm font-bold transition disabled:opacity-50";
const btnPrimary = `${btn} bg-ink text-paper hover:-translate-y-0.5`;
const btnGhost = `${btn} border border-rule bg-white text-ink hover:border-ink/40`;
const input = "min-h-[40px] rounded-xl border border-rule bg-white px-3 text-sm text-ink outline-none focus:border-teal-600 focus:ring-2 focus:ring-teal-600/20";

function fmtDate(iso, lang) {
  if (!iso) return "";
  try {
    return new Date(iso).toLocaleString(String(lang).startsWith("en") ? "en-GB" : "tr-TR", {
      day: "numeric",
      month: "short",
      hour: "2-digit",
      minute: "2-digit",
    });
  } catch {
    return "";
  }
}

function useAction() {
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const run = useCallback(async (key, fn) => {
    setBusy(key);
    setError("");
    try {
      await fn();
      return true;
    } catch (err) {
      setError(err?.message || "Hata");
      return false;
    } finally {
      setBusy("");
    }
  }, []);
  return { busy, error, run, setError };
}

function ErrorLine({ text }) {
  if (!text) return null;
  return (
    <p className="mt-3 rounded-xl bg-red-50 px-3 py-2 text-sm text-red-800" role="alert">
      {text}
    </p>
  );
}

function Section({ title, count, children, hint }) {
  return (
    <section className="mt-8">
      <h2 className="flex items-baseline gap-2 font-display text-2xl font-medium">
        {title}
        {typeof count === "number" ? <span className="text-base font-semibold text-ink-soft">({count})</span> : null}
      </h2>
      {hint ? <p className="mt-1 text-sm text-ink-soft">{hint}</p> : null}
      <div className="mt-3 space-y-3">{children}</div>
    </section>
  );
}

function Empty({ text }) {
  return <p className="rounded-2xl border border-dashed border-rule px-4 py-5 text-sm text-ink-soft">{text}</p>;
}

function AddressBlock({ shipTo, t }) {
  const [copied, setCopied] = useState(false);
  if (!shipTo) return null;
  const lines = [
    shipTo.recipient_name,
    shipTo.phone,
    [shipTo.address_line, shipTo.building_floor_apt].filter(Boolean).join(" "),
    [shipTo.neighborhood, shipTo.district, shipTo.city].filter(Boolean).join(" / "),
  ].filter(Boolean);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(lines.join("\n"));
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {
      /* pano izni yok */
    }
  };
  return (
    <div className="rounded-xl bg-paper p-3 text-sm">
      <div className="flex items-start justify-between gap-3">
        <div>
          <p className="text-xs font-bold uppercase tracking-[0.12em] text-teal-700">{t("panel.shipTo")}</p>
          {lines.map((l) => (
            <p key={l} className="text-ink">
              {l}
            </p>
          ))}
          {shipTo.delivery_note ? <p className="mt-1 text-ink-soft">“{shipTo.delivery_note}”</p> : null}
        </div>
        <button type="button" onClick={copy} className={btnGhost} aria-label={t("panel.copyAddress")}>
          <Copy className="h-4 w-4" />
          {copied ? t("panel.copied") : t("panel.copy")}
        </button>
      </div>
    </div>
  );
}

/** Satıcının yanıt vereceği iade talebi: kabul / itiraz; cayma kabulünden sonra "ürün geri ulaştı". */
function DisputeBox({ dispute, merchantId, onChanged, lang, t }) {
  const { busy, error, run } = useAction();
  const [mode, setMode] = useState("");
  const [note, setNote] = useState("");
  const act = async (key, fn) => {
    if (await run(key, fn)) onChanged();
  };
  const withdrawal = dispute.reason === "unopened_withdrawal";
  return (
    <div className="mt-3 rounded-xl border border-amber-300 bg-amber-50/60 p-3 text-sm">
      <p className="font-semibold text-ink">
        {t(`panel.reason_${dispute.reason}`, { defaultValue: dispute.reason })} · {t(`shop.returnStatus_${dispute.status}`)}
      </p>
      <p className="text-xs text-ink-soft">
        {fmtDate(dispute.created_at, lang)}
        {withdrawal ? ` · ${dispute.hygiene_seal_intact ? t("panel.sealIntact") : t("panel.sealOpen")}` : ""}
      </p>
      {dispute.description ? <p className="mt-2 rounded-lg bg-white p-2">{dispute.description}</p> : null}
      {dispute.photos?.length ? (
        <div className="mt-2 flex flex-wrap gap-2">
          {dispute.photos.map((url, i) => (
            <a key={url} href={url} target="_blank" rel="noopener noreferrer" className="text-xs font-semibold text-teal-800 underline">
              {t("panel.photoN", { n: i + 1 })}
            </a>
          ))}
        </div>
      ) : null}
      {dispute.merchant_note ? (
        <p className="mt-2 text-xs text-ink-soft">
          {t("panel.yourNote")}: “{dispute.merchant_note}”
        </p>
      ) : null}

      {dispute.status === "merchant_review" ? (
        mode ? (
          <div className="mt-3 space-y-2">
            <textarea
              value={note}
              onChange={(e) => setNote(e.target.value)}
              rows={2}
              maxLength={500}
              placeholder={mode === "accept" ? (withdrawal ? t("panel.acceptReturnNoteHint") : t("panel.acceptRefundNoteHint")) : t("panel.objectNoteHint")}
              aria-label={t("panel.note")}
              className={`${input} w-full py-2`}
            />
            <p className="text-xs text-ink-soft">
              {mode === "accept" ? (withdrawal ? t("panel.acceptReturnExplain") : t("panel.acceptRefundExplain")) : t("panel.objectExplain")}
            </p>
            <div className="flex gap-2">
              <button
                type="button"
                className={btnPrimary}
                disabled={busy !== "" || note.trim().length < 3}
                onClick={() => act("respond", () => panelApi.respondDispute(merchantId, dispute.id, mode === "accept", note.trim()))}
              >
                {busy ? <Loader2 className="h-4 w-4 animate-spin" /> : null}
                {mode === "accept" ? t("panel.confirmAcceptReturn") : t("panel.confirmObject")}
              </button>
              <button type="button" className={btnGhost} onClick={() => setMode("")}>
                {t("panel.cancel")}
              </button>
            </div>
          </div>
        ) : (
          <div className="mt-3 flex flex-wrap gap-2">
            <button type="button" className={btnPrimary} onClick={() => setMode("accept")}>
              <Check className="h-4 w-4" />
              {t("panel.acceptReturn")}
            </button>
            <button type="button" className={btnGhost} onClick={() => setMode("object")}>
              {t("panel.object")}
            </button>
          </div>
        )
      ) : null}

      {dispute.status === "return_shipping" ? (
        <div className="mt-3">
          <button type="button" className={btnPrimary} disabled={busy !== ""} onClick={() => act("received", () => panelApi.returnReceived(merchantId, dispute.id))}>
            {busy === "received" ? <Loader2 className="h-4 w-4 animate-spin" /> : <PackageCheck className="h-4 w-4" />}
            {t("panel.returnReceived")}
          </button>
          <p className="mt-1 text-xs text-ink-soft">{t("panel.returnReceivedHint")}</p>
        </div>
      ) : null}
      {dispute.status === "admin_arbitration" ? <p className="mt-2 text-xs text-ink-soft">{t("panel.withRebi")}</p> : null}
      <ErrorLine text={error} />
    </div>
  );
}

function SubOrderCard({ sub, merchantId, onChanged, lang, t }) {
  const { busy, error, run } = useAction();
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const [carrier, setCarrier] = useState("yurtici");
  const [tracking, setTracking] = useState("");
  const total = (sub.items || []).reduce((n, it) => n + (it.line_gross_minor || 0), 0);
  const cargo = sub.cargo_shipment;

  const act = async (key, fn) => {
    if (await run(key, fn)) onChanged();
  };

  return (
    <article className="rounded-2xl border border-rule bg-white p-4">
      <header className="flex flex-wrap items-start justify-between gap-2">
        <div>
          <p className="font-semibold text-ink">{sub.sub_order_no}</p>
          <p className="text-xs text-ink-soft">
            {fmtDate(sub.created_at, lang)}
            {sub.status === "paid" && sub.accept_deadline_at
              ? ` · ${t("panel.acceptBy", { time: fmtDate(sub.accept_deadline_at, lang) })}`
              : ""}
          </p>
        </div>
        <span className="rounded-full bg-teal-50 px-2.5 py-1 text-xs font-bold text-teal-900">{t(`shop.stage_${sub.status}`)}</span>
      </header>

      <ul className="mt-3 divide-y divide-rule text-sm">
        {(sub.items || []).map((it) => (
          <li key={it.id} className="flex justify-between gap-3 py-1.5">
            <span>
              <span className="font-semibold">{it.quantity}×</span> {it.product_snapshot?.name_tr}
              {it.product_snapshot?.batch_lot_no ? (
                <span className="ml-1 text-xs text-ink-soft">({t("panel.lot")} {it.product_snapshot.batch_lot_no})</span>
              ) : null}
            </span>
            <span className="tabular-nums">{formatMoney(it.line_gross_minor, "TRY", lang)}</span>
          </li>
        ))}
      </ul>
      <p className="mt-1 text-right text-sm font-semibold tabular-nums">{formatMoney(total, "TRY", lang)}</p>
      {sub.requires_thermal_packaging ? <p className="mt-1 text-xs font-semibold text-teal-800">{t("panel.thermal")}</p> : null}
      {sub.requires_fragile_packaging ? <p className="mt-1 text-xs font-semibold text-teal-800">{t("panel.fragile")}</p> : null}

      {sub.ship_to ? (
        <div className="mt-3">
          <AddressBlock shipTo={sub.ship_to} t={t} />
        </div>
      ) : null}

      {(sub.disputes || [])
        .filter((d) => ["merchant_review", "return_shipping", "admin_arbitration", "opened"].includes(d.status))
        .map((d) => (
          <DisputeBox key={d.id} dispute={d} merchantId={merchantId} onChanged={onChanged} lang={lang} t={t} />
        ))}

      {cargo?.tracking_number ? (
        <p className="mt-3 text-sm">
          <Truck className="mr-1 inline h-4 w-4 text-teal-700" />
          {t(`panel.carrier_${cargo.carrier_code}`, { defaultValue: cargo.carrier_code })} · <span className="font-semibold">{cargo.tracking_number}</span>
        </p>
      ) : null}

      {sub.status === "paid" ? (
        <div className="mt-4">
          {rejecting ? (
            <div className="space-y-2">
              <textarea
                value={reason}
                onChange={(e) => setReason(e.target.value)}
                rows={2}
                maxLength={240}
                placeholder={t("panel.rejectReason")}
                aria-label={t("panel.rejectReason")}
                className={`${input} w-full py-2`}
              />
              <p className="text-xs text-ink-soft">{t("panel.rejectNote")}</p>
              <div className="flex gap-2">
                <button
                  type="button"
                  className={`${btn} bg-red-700 text-white`}
                  disabled={busy !== "" || reason.trim().length < 3}
                  onClick={() => act("reject", () => panelApi.decide(merchantId, sub.id, false, reason.trim()))}
                >
                  {busy === "reject" ? <Loader2 className="h-4 w-4 animate-spin" /> : <X className="h-4 w-4" />}
                  {t("panel.rejectConfirm")}
                </button>
                <button type="button" className={btnGhost} onClick={() => setRejecting(false)}>
                  {t("panel.cancel")}
                </button>
              </div>
            </div>
          ) : (
            <div className="flex flex-wrap gap-2">
              <button
                type="button"
                className={btnPrimary}
                disabled={busy !== ""}
                onClick={() => act("accept", () => panelApi.decide(merchantId, sub.id, true))}
              >
                {busy === "accept" ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}
                {t("panel.accept")}
              </button>
              <button type="button" className={btnGhost} onClick={() => setRejecting(true)}>
                {t("panel.reject")}
              </button>
            </div>
          )}
        </div>
      ) : null}

      {(sub.status === "accepted" || sub.status === "preparing") && sub.fulfillment_type === "cargo" ? (
        <form
          className="mt-4 flex flex-wrap items-end gap-2"
          onSubmit={(e) => {
            e.preventDefault();
            act("ship", () => panelApi.dispatch(merchantId, sub.id, carrier, tracking.trim()));
          }}
        >
          <label className="text-sm">
            <span className="block font-semibold">{t("panel.carrier")}</span>
            <select value={carrier} onChange={(e) => setCarrier(e.target.value)} className={`${input} mt-1`}>
              {CARRIERS.map((c) => (
                <option key={c} value={c}>
                  {t(`panel.carrier_${c}`)}
                </option>
              ))}
            </select>
          </label>
          <label className="min-w-[12rem] flex-1 text-sm">
            <span className="block font-semibold">{t("panel.trackingNumber")}</span>
            <input
              value={tracking}
              onChange={(e) => setTracking(e.target.value)}
              pattern="[A-Za-z0-9\-]{6,40}"
              required
              className={`${input} mt-1 w-full`}
            />
          </label>
          <button type="submit" className={btnPrimary} disabled={busy !== "" || tracking.trim().length < 6}>
            {busy === "ship" ? <Loader2 className="h-4 w-4 animate-spin" /> : <Truck className="h-4 w-4" />}
            {t("panel.ship")}
          </button>
        </form>
      ) : null}

      {sub.status === "in_transit" && cargo?.provider === "manual" ? (
        <div className="mt-4">
          <button
            type="button"
            className={btnGhost}
            disabled={busy !== ""}
            onClick={() => act("delivered", () => panelApi.markDelivered(merchantId, sub.id))}
          >
            {busy === "delivered" ? <Loader2 className="h-4 w-4 animate-spin" /> : <PackageCheck className="h-4 w-4" />}
            {t("panel.markDelivered")}
          </button>
          <p className="mt-1 text-xs text-ink-soft">{t("panel.markDeliveredHint")}</p>
        </div>
      ) : null}
      <ErrorLine text={error} />
    </article>
  );
}

function SellerOrders({ merchant, lang, t }) {
  const [subs, setSubs] = useState(null);
  const [error, setError] = useState("");
  const load = useCallback(() => {
    panelApi
      .subOrders(merchant.id)
      .then((d) => {
        setError("");
        setSubs(d.sub_orders || []);
      })
      .catch((e) => setError(e.message));
  }, [merchant.id]);
  useEffect(load, [load]);

  if (error) return <ErrorLine text={error} />;
  if (!subs) return <Loading t={t} />;
  const g = groupSubOrders(subs);
  const list = (rows) =>
    rows.length ? (
      rows.map((s) => <SubOrderCard key={s.id} sub={s} merchantId={merchant.id} onChanged={load} lang={lang} t={t} />)
    ) : (
      <Empty text={t("panel.none")} />
    );
  return (
    <div>
      <button type="button" className={`${btnGhost} mt-4`} onClick={load}>
        <RefreshCw className="h-4 w-4" />
        {t("panel.refresh")}
      </button>
      {g.returns.length ? (
        <Section title={t("panel.groupReturns")} count={g.returns.length} hint={t("panel.groupReturnsHint")}>
          {list(g.returns)}
        </Section>
      ) : null}
      <Section title={t("panel.groupNew")} count={g.new.length} hint={t("panel.groupNewHint")}>
        {list(g.new)}
      </Section>
      <Section title={t("panel.groupPrepare")} count={g.prepare.length} hint={t("panel.groupPrepareHint")}>
        {list(g.prepare)}
      </Section>
      <Section title={t("panel.groupShipped")} count={g.shipped.length}>
        {list(g.shipped)}
      </Section>
      <Section title={t("panel.groupDone")} count={g.done.length + g.closed.length}>
        {list([...g.done, ...g.closed].slice(0, 30))}
      </Section>
    </div>
  );
}

function OfferRow({ offer, merchantId, onSaved, lang, t }) {
  const { busy, error, run } = useAction();
  const [price, setPrice] = useState(((offer.price_minor || 0) / 100).toFixed(2).replace(".", ","));
  const [stock, setStock] = useState(String(offer.stock_qty ?? 0));
  const priceMinor = parsePriceInput(price);
  const stockNum = /^\d+$/.test(stock.trim()) ? Number(stock.trim()) : null;
  const dirty = priceMinor !== offer.price_minor || stockNum !== offer.stock_qty;
  const save = () =>
    run("save", async () => {
      await panelApi.updateOffer(merchantId, offer.id, { price_minor: priceMinor, stock_qty: stockNum });
      onSaved();
    });
  const toggle = () =>
    run("toggle", async () => {
      await panelApi.updateOffer(merchantId, offer.id, { status: offer.status === "active" ? "paused" : "active" });
      onSaved();
    });
  return (
    <tr className="border-t border-rule align-top">
      <td className="py-2 pr-3">
        <p className="font-semibold text-ink">{offer.product_name}</p>
        <p className="text-xs text-ink-soft">
          {offer.size_label}
          {offer.reserved_qty ? ` · ${t("panel.reserved", { n: offer.reserved_qty })}` : ""}
        </p>
        <ErrorLine text={error} />
      </td>
      <td className="py-2 pr-3">
        <input
          value={price}
          onChange={(e) => setPrice(e.target.value)}
          inputMode="decimal"
          aria-label={t("panel.price")}
          aria-invalid={priceMinor == null ? "true" : undefined}
          className={`${input} w-28 ${priceMinor == null ? "border-red-400" : ""}`}
        />
        {priceMinor != null && priceMinor !== offer.price_minor ? (
          <p className="mt-1 text-xs text-ink-soft">{formatMoney(priceMinor, "TRY", lang)}</p>
        ) : null}
      </td>
      <td className="py-2 pr-3">
        <input
          value={stock}
          onChange={(e) => setStock(e.target.value)}
          inputMode="numeric"
          aria-label={t("panel.stock")}
          aria-invalid={stockNum == null ? "true" : undefined}
          className={`${input} w-20 ${stockNum == null ? "border-red-400" : ""}`}
        />
      </td>
      <td className="py-2">
        <div className="flex flex-wrap gap-2">
          <button type="button" className={btnPrimary} disabled={!dirty || priceMinor == null || stockNum == null || busy !== ""} onClick={save}>
            {busy === "save" ? <Loader2 className="h-4 w-4 animate-spin" /> : null}
            {t("panel.save")}
          </button>
          <button type="button" className={btnGhost} disabled={busy !== ""} onClick={toggle}>
            {offer.status === "active" ? t("panel.pause") : t("panel.activate")}
          </button>
        </div>
        {offer.status !== "active" ? <p className="mt-1 text-xs font-semibold text-amber-700">{t("panel.paused")}</p> : null}
      </td>
    </tr>
  );
}

function SellerOffers({ merchant, lang, t }) {
  const [offers, setOffers] = useState(null);
  const [error, setError] = useState("");
  const load = useCallback(() => {
    panelApi
      .offers(merchant.id)
      .then((d) => setOffers(d.offers || []))
      .catch((e) => setError(e.message));
  }, [merchant.id]);
  useEffect(load, [load]);
  if (error) return <ErrorLine text={error} />;
  if (!offers) return <Loading t={t} />;
  if (!offers.length) return <Empty text={t("panel.noOffers")} />;
  return (
    <div className="mt-6 overflow-x-auto rounded-2xl border border-rule bg-white p-4">
      <table className="w-full min-w-[640px] text-left text-sm">
        <thead>
          <tr className="text-xs uppercase tracking-[0.1em] text-ink-soft">
            <th className="pb-2 font-bold">{t("panel.product")}</th>
            <th className="pb-2 font-bold">{t("panel.price")}</th>
            <th className="pb-2 font-bold">{t("panel.stock")}</th>
            <th className="pb-2" />
          </tr>
        </thead>
        <tbody>
          {offers.map((o) => (
            <OfferRow key={`${o.id}-${o.price_minor}-${o.stock_qty}-${o.status}`} offer={o} merchantId={merchant.id} onSaved={load} lang={lang} t={t} />
          ))}
        </tbody>
      </table>
    </div>
  );
}

function NoteAction({ label, confirmLabel, onSubmit, t, tone = "primary" }) {
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState("");
  const { busy, error, run } = useAction();
  if (!open) {
    return (
      <button type="button" className={tone === "primary" ? btnPrimary : btnGhost} onClick={() => setOpen(true)}>
        {label}
      </button>
    );
  }
  return (
    <div className="w-full space-y-2">
      <textarea value={note} onChange={(e) => setNote(e.target.value)} rows={2} maxLength={500} placeholder={t("panel.note")} aria-label={t("panel.note")} className={`${input} w-full py-2`} />
      <div className="flex gap-2">
        <button type="button" className={btnPrimary} disabled={busy !== "" || note.trim().length < 3} onClick={() => run("go", () => onSubmit(note.trim()))}>
          {busy ? <Loader2 className="h-4 w-4 animate-spin" /> : null}
          {confirmLabel}
        </button>
        <button type="button" className={btnGhost} onClick={() => setOpen(false)}>
          {t("panel.cancel")}
        </button>
      </div>
      <ErrorLine text={error} />
    </div>
  );
}

function AdminView({ lang, t }) {
  const [data, setData] = useState(null);
  const [error, setError] = useState("");
  const load = useCallback(() => {
    panelApi
      .overview()
      .then((d) => {
        setError("");
        setData(d);
      })
      .catch((e) => setError(e.message));
  }, []);
  useEffect(load, [load]);
  if (error) return <ErrorLine text={error} />;
  if (!data) return <Loading t={t} />;
  const after = (p) => async (...args) => {
    await p(...args);
    load();
  };
  return (
    <div>
      <button type="button" className={`${btnGhost} mt-4`} onClick={load}>
        <RefreshCw className="h-4 w-4" />
        {t("panel.refresh")}
      </button>

      <Section title={t("panel.attention")} count={data.attention_orders.length} hint={t("panel.attentionHint")}>
        {data.attention_orders.length ? (
          data.attention_orders.map((o) => (
            <article key={o.id} className="rounded-2xl border border-amber-300 bg-white p-4">
              <div className="flex flex-wrap justify-between gap-2">
                <p className="font-semibold">
                  <AlertTriangle className="mr-1 inline h-4 w-4 text-amber-600" />
                  {o.order_no}
                </p>
                <p className="font-display tabular-nums">{formatMoney(o.grand_total_minor || 0, o.currency, lang)}</p>
              </div>
              <p className="mt-1 text-sm text-ink-soft">
                {fmtDate(o.created_at, lang)} · {t(`panel.pay_${o.payment_status}`, { defaultValue: o.payment_status })}
              </p>
              <ul className="mt-2 list-disc pl-5 text-sm">
                {(o.payment_mismatch || []).map((m) => (
                  <li key={m}>{t(`panel.mismatch_${m}`)}</li>
                ))}
                {o.stock_shortfall ? <li>{t("panel.stockShortfall")}</li> : null}
              </ul>
              <div className="mt-3">
                <NoteAction label={t("panel.markReviewed")} confirmLabel={t("panel.markReviewed")} onSubmit={after((note) => panelApi.reviewOrder(o.id, note))} t={t} />
              </div>
            </article>
          ))
        ) : (
          <Empty text={t("panel.none")} />
        )}
      </Section>

      <Section title={t("panel.disputes")} count={data.open_disputes.length}>
        {data.open_disputes.length ? (
          data.open_disputes.map((d) => (
            <article key={d.id} className="rounded-2xl border border-rule bg-white p-4 text-sm">
              <p className="font-semibold">
                {d.sub_order_no} · {d.merchant_name}
              </p>
              <p className="text-ink-soft">
                {fmtDate(d.created_at, lang)} · {t(`panel.reason_${d.reason}`, { defaultValue: d.reason })} ·{" "}
                {d.hygiene_seal_intact ? t("panel.sealIntact") : t("panel.sealOpen")}
              </p>
              <p className="text-ink-soft">{t(`shop.returnStatus_${d.status}`)}</p>
              {d.description ? <p className="mt-2 rounded-xl bg-paper p-2">{d.description}</p> : null}
              {d.photos?.length ? (
                <div className="mt-2 flex flex-wrap gap-2">
                  {d.photos.map((url, i) => (
                    <a key={url} href={url} target="_blank" rel="noopener noreferrer" className="text-xs font-semibold text-teal-800 underline">
                      {t("panel.photoN", { n: i + 1 })}
                    </a>
                  ))}
                </div>
              ) : null}
              {d.merchant_note ? (
                <p className="mt-2 text-ink-soft">
                  {t("panel.sellerNote")}: “{d.merchant_note}”
                </p>
              ) : null}
              <div className="mt-3 flex flex-wrap gap-2">
                <NoteAction label={t("panel.refund")} confirmLabel={t("panel.refundConfirm")} onSubmit={after((note) => panelApi.resolveDispute(d.id, true, note))} t={t} />
                <NoteAction label={t("panel.rejectDispute")} confirmLabel={t("panel.rejectDispute")} tone="ghost" onSubmit={after((note) => panelApi.resolveDispute(d.id, false, note))} t={t} />
              </div>
            </article>
          ))
        ) : (
          <Empty text={t("panel.none")} />
        )}
      </Section>

      <Section title={t("panel.pendingMerchants")} count={data.pending_merchants.length}>
        {data.pending_merchants.length ? (
          data.pending_merchants.map((m) => (
            <article key={m.id} className="rounded-2xl border border-rule bg-white p-4 text-sm">
              <p className="font-semibold">{m.display_name}</p>
              <p className="text-ink-soft">
                {m.legal_name} · {m.tax_office} / {m.tax_no}
                {m.mersis_no ? ` · MERSİS ${m.mersis_no}` : ""}
              </p>
              <p className="text-ink-soft">
                {[m.legal_address, m.contact_email, m.contact_phone].filter(Boolean).join(" · ")}
              </p>
              <div className="mt-3 flex flex-wrap gap-2">
                <NoteAction label={t("panel.approve")} confirmLabel={t("panel.approve")} onSubmit={after((note) => panelApi.decideKyc(m.id, true, note))} t={t} />
                <NoteAction label={t("panel.reject")} confirmLabel={t("panel.reject")} tone="ghost" onSubmit={after((note) => panelApi.decideKyc(m.id, false, note))} t={t} />
              </div>
            </article>
          ))
        ) : (
          <Empty text={t("panel.none")} />
        )}
      </Section>

      <Section title={t("panel.recent")} count={data.recent_orders.length}>
        {data.recent_orders.length ? (
          <div className="overflow-x-auto rounded-2xl border border-rule bg-white p-4">
            <table className="w-full min-w-[560px] text-left text-sm">
              <tbody>
                {data.recent_orders.map((o) => (
                  <tr key={o.id} className="border-t border-rule first:border-t-0">
                    <td className="py-2 pr-3 font-semibold">{o.order_no}</td>
                    <td className="py-2 pr-3 text-ink-soft">{fmtDate(o.created_at, lang)}</td>
                    <td className="py-2 pr-3">{t(`panel.pay_${o.payment_status}`, { defaultValue: o.payment_status })}</td>
                    <td className="py-2 pr-3 text-ink-soft">{(o.sub_orders || []).map((s) => t(`shop.stage_${s.status}`)).join(", ")}</td>
                    <td className="py-2 text-right tabular-nums">{formatMoney(o.grand_total_minor || 0, o.currency, lang)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <Empty text={t("panel.none")} />
        )}
      </Section>
    </div>
  );
}

function Loading({ t }) {
  return (
    <p className="mt-6 flex items-center gap-2 text-ink-soft" role="status">
      <Loader2 className="h-5 w-5 animate-spin" />
      {t("panel.loading")}
    </p>
  );
}

/** /panel: satıcı (sipariş, ürün) ve pazaryeri yöneticisi görünümü. Sekmeler sunucunun verdiği yetkiye göre. */
export default function Panel() {
  const { t, i18n } = useTranslation();
  const lang = i18n.resolvedLanguage || i18n.language || "tr";
  const { user } = useAuth();
  const [me, setMe] = useState(null);
  const [error, setError] = useState("");
  const [tab, setTab] = useState("");

  useEffect(() => {
    if (!user) return;
    panelApi
      .me(user.id)
      .then((d) => {
        setMe(d);
        setTab(d.merchants?.length ? `orders:${d.merchants[0].id}` : d.is_admin ? "admin" : "");
      })
      .catch((e) => setError(e.message));
  }, [user]);

  const tabs = [];
  for (const m of me?.merchants || []) {
    const suffix = me.merchants.length > 1 ? ` · ${m.display_name}` : "";
    tabs.push({ id: `orders:${m.id}`, label: `${t("panel.tabOrders")}${suffix}`, merchant: m, kind: "orders" });
    tabs.push({ id: `offers:${m.id}`, label: `${t("panel.tabOffers")}${suffix}`, merchant: m, kind: "offers" });
  }
  if (me?.is_admin) tabs.push({ id: "admin", label: t("panel.tabAdmin"), kind: "admin" });
  const active = tabs.find((x) => x.id === tab);

  return (
    <div className="min-h-screen bg-paper text-ink">
      <div className="mx-auto max-w-5xl px-4 py-8 sm:px-6 sm:py-10">
        <Link to="/magaza" className="inline-flex items-center gap-1.5 text-sm font-medium text-teal-700 hover:text-teal-800">
          <ArrowLeft className="h-4 w-4" />
          {t("store.backToStore")}
        </Link>
        <h1 className="mt-4 font-display text-4xl font-medium tracking-tight">{t("panel.title")}</h1>
        {me?.merchants?.length === 1 ? <p className="mt-1 text-ink-soft">{me.merchants[0].display_name}</p> : null}

        {error ? <ErrorLine text={error} /> : null}
        {!me && !error ? <Loading t={t} /> : null}
        {me && !tabs.length ? (
          <div className="mt-8 max-w-xl rounded-2xl border border-rule bg-white p-6">
            <p className="text-ink">{t("panel.noAccess")}</p>
          </div>
        ) : null}

        {tabs.length > 1 ? (
          <div className="mt-6 flex flex-wrap gap-2" role="tablist">
            {tabs.map((x) => (
              <button
                key={x.id}
                type="button"
                role="tab"
                aria-selected={tab === x.id}
                onClick={() => setTab(x.id)}
                className={`rounded-full px-4 py-2 text-sm font-bold transition ${tab === x.id ? "bg-ink text-paper" : "border border-rule bg-white text-ink"}`}
              >
                {x.label}
              </button>
            ))}
          </div>
        ) : null}

        {active?.kind === "orders" ? <SellerOrders key={active.id} merchant={active.merchant} lang={lang} t={t} /> : null}
        {active?.kind === "offers" ? <SellerOffers key={active.id} merchant={active.merchant} lang={lang} t={t} /> : null}
        {active?.kind === "admin" ? <AdminView lang={lang} t={t} /> : null}
      </div>
    </div>
  );
}
