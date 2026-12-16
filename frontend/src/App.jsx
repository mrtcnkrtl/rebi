import { lazy, Suspense, useEffect } from "react";
import { BrowserRouter, Routes, Route, Navigate, useLocation, useNavigationType } from "react-router-dom";
import { AuthProvider, useAuth } from "./context/AuthContext";
import { ThemeProvider, ThemePremiumGate } from "./context/ThemeContext";
import ErrorBoundary from "./components/ErrorBoundary";
import Navbar from "./components/Navbar";
import BottomNav from "./components/BottomNav";
import AiDisclaimerModal from "./components/AiDisclaimerModal";
import ConsentRecoveryModal from "./components/ConsentRecoveryModal";
import Landing from "./pages/Landing";
import Auth from "./pages/Auth";
import ConfirmEmail from "./pages/ConfirmEmail";
import ResetPassword from "./pages/ResetPassword";
import Dashboard from "./pages/Dashboard";
import RoutineEdit from "./pages/RoutineEdit";
import Analyze from "./pages/Analyze";
import Chat from "./pages/Chat";
import CheckIn from "./pages/CheckIn";
import Themes from "./pages/Themes";
import Subscribe from "./pages/Subscribe";
import Profile from "./pages/Profile";
import Legal from "./pages/Legal";
import { safeNext } from "./lib/safeNext";
import Support from "./pages/Support";
import GetApp from "./pages/GetApp";
import Store from "./pages/Store";
import Checkout from "./pages/Checkout";
import Panel from "./pages/Panel";
import MyOrders, { OrderResult } from "./pages/Orders";
import CookieNotice from "./components/CookieNotice";

const RoutineChoicePreview = import.meta.env.DEV
  ? lazy(() => import("./pages/RoutineChoicePreview.jsx"))
  : null;

function ProtectedRoute({ children }) {
  const { user, loading } = useAuth();
  const location = useLocation();
  if (loading) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-teal-50">
        <div className="w-10 h-10 border-4 border-teal-200 border-t-teal-600 rounded-full animate-spin" />
      </div>
    );
  }
  if (!user) {
    const next = `${location.pathname}${location.search || ""}`;
    return <Navigate to={`/auth?next=${encodeURIComponent(next)}`} replace />;
  }
  return children;
}

/**
 * Yeni bir sayfaya geçildiğinde en üstten başlar; tarayıcının geri/ileri tuşunda eski konum korunur.
 * Adreste "#bölüm" varsa o bölüme inmek sayfanın kendi işidir.
 */
function ScrollToTop() {
  const { pathname } = useLocation();
  const navigationType = useNavigationType();
  useEffect(() => {
    if (navigationType === "POP" || window.location.hash) return;
    window.scrollTo({ top: 0, left: 0, behavior: "instant" });
  }, [pathname, navigationType]);
  return null;
}

function AppRoutes() {
  const { user } = useAuth();
  const location = useLocation();
  const isDashboard = location.pathname.startsWith("/dashboard");
  const isAiSurface = isDashboard || location.pathname.startsWith("/rebi");
  const isChat = location.pathname.startsWith("/rebi") || location.pathname.startsWith("/dashboard/chat");
  const nextParam = new URLSearchParams(location.search || "").get("next");
  const next = safeNext(nextParam);

  return (
    <>
      <ScrollToTop />
      <Navbar />
      <Routes>
        <Route path="/" element={<Landing />} />
        <Route path="/auth" element={user ? <Navigate to={next} replace /> : <Auth />} />
        {/* E-posta onay düğmesinin açtığı sayfa: giriş yapmış kullanıcıyı da yönlendirmez, token'ı düğmeyle doğrular. */}
        <Route path="/auth/confirm" element={<ConfirmEmail />} />
        <Route path="/auth/reset" element={<ResetPassword />} />
        <Route path="/kvkk" element={<Legal />} />
        {/* Mağaza formlarındaki "gizlilik politikası" adresi (Play Console); aydınlatma metniyle aynı sayfa. */}
        <Route path="/privacy-policy" element={<Legal />} />
        <Route path="/riza" element={<Legal />} />
        <Route path="/on-bilgilendirme" element={<Legal />} />
        <Route path="/mesafeli-satis" element={<Legal />} />
        <Route path="/urun-on-bilgilendirme" element={<Legal />} />
        <Route path="/urun-mesafeli-satis" element={<Legal />} />
        <Route path="/gizlilik" element={<Legal />} />
        <Route path="/cerez" element={<Legal />} />
        <Route path="/kullanim-kosullari" element={<Legal />} />
        <Route path="/terms" element={<Legal />} />
        <Route path="/iade" element={<Legal />} />
        <Route path="/sirket" element={<Legal />} />
        <Route path="/destek" element={<Support />} />
        <Route path="/support" element={<Support />} />
        {/* Tek indirme adresi: telefonda mağazaya, masaüstünde ana sayfanın indirme bölümüne götürür. */}
        <Route path="/indir" element={<GetApp />} />
        <Route path="/magaza" element={<Store />} />
        <Route path="/magaza/odeme" element={<ProtectedRoute><Checkout /></ProtectedRoute>} />
        <Route path="/magaza/siparis" element={<ProtectedRoute><OrderResult /></ProtectedRoute>} />
        <Route path="/magaza/siparislerim" element={<ProtectedRoute><MyOrders /></ProtectedRoute>} />
        <Route path="/magaza/:slug" element={<Store />} />
        <Route path="/panel" element={<ProtectedRoute><Panel /></ProtectedRoute>} />
        <Route path="/rebi" element={<Chat />} />
        {RoutineChoicePreview && (
          <Route
            path="/dev/rutin-secim"
            element={
              <Suspense fallback={null}>
                <RoutineChoicePreview />
              </Suspense>
            }
          />
        )}
        <Route path="/dashboard" element={<ProtectedRoute><Dashboard /></ProtectedRoute>} />
        <Route path="/dashboard/analyze" element={<ProtectedRoute><Analyze /></ProtectedRoute>} />
        <Route path="/dashboard/routine/edit" element={<ProtectedRoute><RoutineEdit /></ProtectedRoute>} />
        <Route path="/dashboard/checkin" element={<ProtectedRoute><CheckIn /></ProtectedRoute>} />
        <Route path="/dashboard/chat" element={<ProtectedRoute><Chat /></ProtectedRoute>} />
        <Route path="/dashboard/themes" element={<ProtectedRoute><Themes /></ProtectedRoute>} />
        <Route path="/dashboard/subscribe" element={<ProtectedRoute><Subscribe /></ProtectedRoute>} />
        <Route path="/dashboard/profile" element={<ProtectedRoute><Profile /></ProtectedRoute>} />
        <Route path="*" element={<Navigate to="/" replace />} />
      </Routes>
      {user && isDashboard && <BottomNav />}
      {isAiSurface && <AiDisclaimerModal />}
      {user && <ConsentRecoveryModal />}
      {/* Sohbet ekranı tam yüksekliktir; bildirim orada yazı kutusunu örter, öteki sayfalarda gösterilir. */}
      {!isChat && <CookieNotice raised={Boolean(user) && isDashboard} />}
    </>
  );
}

export default function App() {
  return (
    <ErrorBoundary>
      <BrowserRouter>
        <AuthProvider>
          <ThemeProvider>
            <ThemePremiumGate />
            <AppRoutes />
          </ThemeProvider>
        </AuthProvider>
      </BrowserRouter>
    </ErrorBoundary>
  );
}
