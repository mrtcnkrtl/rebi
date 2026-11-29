import { HeartHandshake, RotateCcw, Home } from "lucide-react";
import { useTranslation } from "react-i18next";

/**
 * Sorun anında teknik kutu yerine sakin, özür dileyen yüzey.
 * @param {"page"|"inline"} variant — tam sayfa (ErrorBoundary) veya sohbet içi kart
 */
export default function SorryState({
  variant = "page",
  title,
  body,
  onRetry,
  retryLabel,
  secondary,
  secondaryLabel,
  accent,
}) {
  const { t } = useTranslation();
  const resolvedTitle = title || t("sorry.title");
  const resolvedBody =
    body || (variant === "page" ? t("sorry.pageBody") : t("sorry.body"));
  const resolvedRetry = retryLabel || t("sorry.retry");
  const resolvedSecondary = secondaryLabel || t("sorry.home");
  const color = accent || "#0d9488";
  const inline = variant === "inline";

  return (
    <div
      className={
        inline
          ? "w-full max-w-[88%] rounded-2xl rounded-bl-md border px-4 py-3.5 text-left"
          : "bg-white rounded-3xl p-8 max-w-md w-full shadow-lg text-center"
      }
      style={
        inline
          ? { borderColor: `${color}33`, backgroundColor: `${color}0d` }
          : undefined
      }
      role="alert"
    >
      <div className={inline ? "flex items-start gap-3" : ""}>
        <div
          className={
            inline
              ? "w-10 h-10 rounded-2xl flex items-center justify-center shrink-0 sorry-breathe"
              : "w-16 h-16 rounded-2xl flex items-center justify-center mx-auto mb-4 sorry-breathe"
          }
          style={{ backgroundColor: `${color}22` }}
        >
          <HeartHandshake
            className={inline ? "w-5 h-5" : "w-8 h-8"}
            style={{ color }}
            aria-hidden
          />
        </div>
        <div className={inline ? "min-w-0 flex-1" : ""}>
          <h2
            className={
              inline
                ? "text-sm font-semibold text-gray-900 leading-snug"
                : "text-xl font-bold text-gray-900 mb-2"
            }
          >
            {resolvedTitle}
          </h2>
          <p
            className={
              inline
                ? "text-[13px] text-gray-600 mt-1 leading-relaxed"
                : "text-gray-500 text-sm mb-4 leading-relaxed"
            }
          >
            {resolvedBody}
          </p>
          <div
            className={
              inline
                ? "mt-3 flex flex-wrap items-center gap-2"
                : "flex gap-3 justify-center flex-wrap"
            }
          >
            {onRetry && (
              <button
                type="button"
                onClick={onRetry}
                className={
                  inline
                    ? "inline-flex items-center gap-1.5 text-xs font-semibold px-3 py-1.5 rounded-xl border bg-white"
                    : "inline-flex items-center gap-1.5 text-white px-5 py-2.5 rounded-2xl font-medium text-sm transition-colors"
                }
                style={
                  inline
                    ? { borderColor: `${color}55`, color }
                    : { backgroundColor: color }
                }
              >
                <RotateCcw className={inline ? "w-3.5 h-3.5" : "w-4 h-4"} />
                {resolvedRetry}
              </button>
            )}
            {secondary && (
              <button
                type="button"
                onClick={secondary}
                className={
                  inline
                    ? "inline-flex items-center gap-1.5 text-xs font-medium px-3 py-1.5 rounded-xl text-gray-600"
                    : "inline-flex items-center gap-1.5 bg-gray-200 text-gray-700 px-5 py-2.5 rounded-2xl font-medium text-sm hover:bg-gray-300 transition-colors"
                }
              >
                <Home className={inline ? "w-3.5 h-3.5" : "w-4 h-4"} />
                {resolvedSecondary}
              </button>
            )}
          </div>
        </div>
      </div>
      <style>{`
        @keyframes sorry-breathe {
          0%, 100% { transform: scale(1); opacity: 1; }
          50% { transform: scale(1.06); opacity: 0.88; }
        }
        .sorry-breathe {
          animation: sorry-breathe 2.4s ease-in-out infinite;
        }
        @media (prefers-reduced-motion: reduce) {
          .sorry-breathe { animation: none; }
        }
      `}</style>
    </div>
  );
}
