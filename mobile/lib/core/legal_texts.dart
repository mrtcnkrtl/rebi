/// KVKK aydınlatma ve açık rıza gövdeleri. Dil: tr | en
/// Kaynak: `frontend/src/lib/legalTexts.js` — metin değişirse ikisini birlikte güncelleyin;
/// `test/legal_texts_sync_test.dart` farkı yakalar.
library;

const legalUpdated = '16.12.2026';

class LegalSection {
  const LegalSection(this.title, this.body);

  final String title;
  final String body;
}

const _trKvkk = [
  LegalSection(
    '1. Veri sorumlusu',
    'Bu aydınlatma metni, 6698 sayılı Kişisel Verilerin Korunması Kanunu (“KVKK”) kapsamında Rebi cilt bakımı platformunun (“Rebi”) kullanıcılarına yöneliktir. Veri sorumlusu, Rebi’yi işleten A3 Biyoteknoloji A.Ş.’dir; şirket künyesi rebiovil.com/sirket sayfasındadır. Başvurularınızı sosyal@rebiovil.com adresine hesap e-postanızdan ya da uygulama içi Profil ekranı üzerinden iletebilirsiniz.',
  ),
  LegalSection(
    '2. İşlenen kişisel veriler',
    'Hesap: ad-soyad, e-posta, şifre (hash). Profil ve rutin: yaş, cinsiyet, cilt tipi, şikâyet, şiddet, yaşam tarzı (uyku, stres, su, sigara, alkol), makyaj alışkanlığı, hamilelik/döngü bilgisi, aktif madde deneyimi ve tolerans. İsteğe bağlı cilt fotoğrafları. Konum (hava/UV için enlem-boylam). Sohbet mesajları, check-in kayıtları, rutin ve analiz çıktıları. Teknik: oturum, dil tercihi, cihaz/ tarayıcı kayıtları.',
  ),
  LegalSection(
    '3. İşleme amaçları ve hukuki sebepler',
    'Hesap açmak, kimlik doğrulamak ve sözleşmeyi ifa etmek (KVKK m.5/2-c). Kişiselleştirilmiş rutin, check-in ve sohbet sunmak. Güvenlik, kötüye kullanımın önlenmesi ve yasal yükümlülükler (m.5/2-ç, f). İyileştirme ve hata ayıklama. Cilt görüntüsü, sağlık belirtisi, hamilelik gibi özel nitelikli veriler ancak açık rızanızla işlenir (KVKK m.6).',
  ),
  LegalSection(
    '4. Aktarım',
    'Rutin ve sohbet için yapay zekâ işlemesi A3 Biyoteknoloji tarafından, Google Gemini AI altyapısı kullanılarak gerçekleştirilir. Barındırma ve veritabanı için veriler Supabase’e aktarılabilir. Konum izni verirseniz kesin koordinatlar Open-Meteo’ya (yedek olarak OpenWeather’a) iletilir. Fotoğraf izni verirseniz görüntüler private Supabase Storage alanında saklanır. Mobil uygulamada bildirim izni verirseniz cihazınızın bildirim anahtarı ve bildirim metni Google Firebase Cloud Messaging üzerinden iletilir. Zorunlu hallerde yetkili kamu kurumlarına aktarım yapılabilir; yurt dışı aktarımlarda KVKK usulleri uygulanır.',
  ),
  LegalSection(
    '5. Üçüncü taraf yapay zekâ hizmeti (Google Gemini)',
    'Rutin oluşturma, check-in yorumu, rutin çevirisi ve sohbet yanıtları için aşağıdaki veriler, uygulama içinde ayrıca izin vermenizden sonra Google LLC’nin Gemini API hizmetine şifreli bağlantıyla gönderilir: ad, yaş ve cinsiyet; cilt tipi, şikâyet ve analiz cevapları; hamilelik/döngü, sigara, alkol, uyku, stres ve su tüketimi gibi sağlık ve yaşam tarzı bilgileri; günlük check-in kayıtları ve rutindeki ürünler; sohbet mesajları; konum izni verdiyseniz bölgenizin hava ve UV bilgisi. Cilt fotoğrafları, e-posta adresi ve şifre Gemini’ye gönderilmez. Veriler yalnızca size yanıt üretmek amacıyla kullanılır; Google, ücretli Gemini API koşulları gereği bu verileri kendi modellerini eğitmek için kullanmaz ve veri işleme şartları kapsamında en az bu metinde açıklanan düzeyde koruma sağlar. Bu izni uygulamada Hesap > Gizlilik izinleri bölümünden istediğiniz zaman geri alabilirsiniz; bu durumda yapay zekâ özellikleri çalışmaz, diğer özellikler kullanılmaya devam edilebilir.',
  ),
  LegalSection(
    '6. Saklama süresi',
    'Aktif profil ve rutin hesabınız açık olduğu sürece saklanır. Giriş sunumu IP hash’i 180 gün, günlük mikro olaylar 400 gün; günlük check-in ile kullanılmayan geçmiş rutin/değerlendirme kayıtları en fazla 730 gün tutulur. Cilt fotoğrafları siz silene veya hesabınızı kapatana kadar saklanır. Hesabı sildiğinizde profil, rutin, check-in, rıza kaydı ve fotoğraflar kaldırılır; kanunen zorunlu kayıtlar ilgili süre boyunca ayrıca tutulabilir.',
  ),
  LegalSection(
    '7. Haklarınız (KVKK m.11)',
    'Verilerinizin işlenip işlenmediğini öğrenme, bilgi talep etme, amaca uygunluğu öğrenme, yurt içinde/dışında aktarılan üçüncü kişileri bilme, düzeltilmesini isteme, silinmesini/yok edilmesini isteme, itiraz ve zararın giderilmesini talep etme haklarınız vardır. Başvurularınız makul sürede yanıtlanır.',
  ),
  LegalSection(
    '8. Çerez ve yerel depolama',
    'Oturum, dil, rutin takibi ve bu metinlere verdiğiniz onay tarayıcınızda (ör. localStorage) tutulabilir. Zorunlu olanlar hizmetin çalışması içindir. Site analitik ya da reklam çerezi kullanmaz; ayrıntı Çerez Politikası’ndadır (rebiovil.com/cerez).',
  ),
];

const _enKvkk = [
  LegalSection(
    '1. Data controller',
    'This notice is provided under Türkiye’s Personal Data Protection Law No. 6698 (KVKK) for the Rebi skincare platform. The controller is A3 Biyoteknoloji A.Ş., which operates Rebi; company details are at rebiovil.com/sirket. You can send requests to sosyal@rebiovil.com from your account email, or through the in-app Profile screen.',
  ),
  LegalSection(
    '2. Data we process',
    'Account: name, email, password (hashed). Profile and routine: age, gender, skin type, concerns, severity, lifestyle (sleep, stress, water, smoking, alcohol), makeup habits, pregnancy/cycle information, active-ingredient experience and tolerance. Optional skin photos. Location (lat/lon for weather/UV). Chat messages, check-ins, routine and analysis outputs. Technical: session, language, device/browser logs.',
  ),
  LegalSection(
    '3. Purposes and legal bases',
    'Creating an account, authentication and performing the service (KVKK art. 5/2-c). Personalized routines, check-in and chat. Security, abuse prevention and legal duties (art. 5/2-ç, f). Product improvement. Skin images, health-related symptoms and pregnancy data are special-category data and are processed only with your explicit consent (KVKK art. 6).',
  ),
  LegalSection(
    '4. Recipients',
    'AI processing for routines and chat is performed by A3 Biyoteknoloji using Google Gemini AI infrastructure. Data may also be shared with Supabase for hosting and database services. If location permission is granted, precise coordinates are sent to Open-Meteo (or OpenWeather as fallback). If photo permission is granted, images are stored in private Supabase Storage. If you allow notifications in the mobile app, your device’s notification token and the notification text are delivered through Google Firebase Cloud Messaging. Transfers abroad follow applicable KVKK procedures.',
  ),
  LegalSection(
    '5. Third-party AI service (Google Gemini)',
    'For routine creation, check-in insights, routine translation and chat replies, the following data is sent over an encrypted connection to Google LLC’s Gemini API, only after you give separate permission in the app: name, age and gender; skin type, concerns and analysis answers; health and lifestyle information such as pregnancy/cycle, smoking, alcohol, sleep, stress and water intake; daily check-ins and the products in your routine; chat messages; and, if you granted location permission, weather and UV information for your area. Skin photos, email address and password are never sent to Gemini. The data is used only to generate responses for you; under the paid Gemini API terms Google does not use it to train its models, and under its data processing terms provides protection at least equal to that described in this notice. You can withdraw this permission at any time in Account > Privacy permissions in the app; AI features will then stop working while other features remain available.',
  ),
  LegalSection(
    '6. Retention',
    'Active profiles and routines are kept while the account remains open. Intro IP hashes are retained for 180 days, daily events for 400 days, and check-ins plus unused historical routines/assessments for up to 730 days. Skin photos remain until you delete them or close the account. Account deletion removes profile, routines, check-ins, consent evidence and photos; legally required records may be retained for the applicable period.',
  ),
  LegalSection(
    '7. Your rights (KVKK art. 11)',
    'You may learn whether your data is processed, request information, learn the purpose, know third-party recipients, request correction, erasure/destruction, object, and claim damages. We respond within a reasonable time.',
  ),
  LegalSection(
    '8. Cookies and local storage',
    'Session, language, routine tracking and this consent may be stored in your browser (e.g. localStorage). Strictly necessary items are required for the service to work. The site uses no analytics or advertising cookies; see the Cookie Policy (rebiovil.com/cerez).',
  ),
];

const _trRiza = [
  LegalSection(
    '1. Konu',
    '6698 sayılı KVKK’nın 6. maddesi uyarınca, özel nitelikli kişisel verilerimin (cilt görüntüsü; cilt tipi ve şikâyetler; hamilelik/döngü; yaşam tarzı ve aktif madde toleransı gibi sağlıkla ilgili bilgiler) A3 Biyoteknoloji tarafından Rebi platformu kapsamında işlenmesine açık rıza veriyorum.',
  ),
  LegalSection(
    '2. Amaç',
    'Cilt ve sağlık verilerimin A3 Biyoteknoloji tarafından işlenmesine ve rutin/sohbet hizmeti için Google Gemini AI altyapısının kullanılmasına açık rıza veriyorum. Bu, hizmetin sunulması için gereklidir. Rebi bir yapay zekâ asistanıdır; öneriler hata payı içerir ve tıbbi teşhis veya tedavi yerine geçmez. Kesin konumun hava servisine aktarılması ve cilt fotoğrafının private alanda saklanması ayrı ve isteğe bağlı izinlerdir.',
  ),
  LegalSection(
    '3. Aktarım',
    'Yukarıdaki amaçlarla sınırlı olmak üzere verilerimin A3 Biyoteknoloji tarafından işlenmesine ve barındırma, veritabanı ile yapay zekâ altyapı sağlayıcılarına aktarılmasına rıza gösteriyorum.',
  ),
  LegalSection(
    '4. Gönüllülük ve geri alma',
    'Rıza vermek zorunda değilim; vermezsem hesap açılamaz veya cilt analizi/fotoğraf özellikleri kullanılamaz. Rızamı dilediğim zaman Profil üzerinden hesabımı silerek veya veri sorumlusuyla iletişime geçerek geri alabilirim. Geri alma, geri alma anına kadar yapılan işlemi hukuka aykırı kılmaz.',
  ),
];

const _enRiza = [
  LegalSection(
    '1. Subject',
    'Under KVKK article 6, I give explicit consent to A3 Biyoteknoloji processing my special-category data on the Rebi platform (skin photos; skin type and concerns; pregnancy/cycle; lifestyle and active-ingredient tolerance and similar health-related information).',
  ),
  LegalSection(
    '2. Purpose',
    'I give explicit consent to A3 Biyoteknoloji processing my skin and health data and using Google Gemini AI infrastructure for routine and chat services. This is required to provide the service. Rebi is an AI assistant; its suggestions have a margin of error and are not medical diagnosis or treatment. Sharing precise location with a weather provider and storing skin photos privately are separate optional permissions.',
  ),
  LegalSection(
    '3. Sharing',
    'I consent to processing by A3 Biyoteknoloji and to transfers to hosting, database and AI infrastructure providers, limited to the purposes above.',
  ),
  LegalSection(
    '4. Voluntary and withdrawal',
    'I do not have to consent; without it I cannot open an account or use skin analysis/photo features. I may withdraw anytime by deleting my account in Profile or contacting the controller. Withdrawal does not make prior processing unlawful.',
  ),
];

const _trPre = [
  LegalSection(
    '1. Satıcı ve hizmet',
    'Rebi Plus, Rebi’yi işleten A3 Biyoteknoloji’nin sunduğu dijital aboneliktir. Kapsam: sınırsız sohbet, premium temalar ve Plus hesabına bağlı özellikler. Satıcıyla iletişim uygulama içi Profil ekranı ve hesap e-postası üzerinden kurulur.',
  ),
  LegalSection(
    '2. Bedel ve süre',
    'Fiyat, para birimi, vergi ve yenileme dönemi ödeme sayfasında, tahsilattan önce gösterilir. Bu form tutarı sabitlemez. Ödeme sayfası, aşağıdaki onaylar kayda geçmeden açılmaz.',
  ),
  LegalSection(
    '3. İfa',
    'Hizmet elektronik ortamda sunulur ve ödemenin onayından sonra hesaba tanımlanır.',
  ),
  LegalSection(
    '4. Cayma',
    'Tüketici, mesafeli dijital hizmetlerde mevzuattaki süre içinde cayma hakkını kullanabilir. Hizmetin derhal başlamasını ayrıca ister ve ifa başlarsa cayma hakkı ilgili istisna kapsamında sınırlanabilir.',
  ),
  LegalSection(
    '5. Başvuru',
    'Şikâyet ve talepler Profil üzerinden veya hesap e-postasıyla iletilir. Uyuşmazlıklarda tüketici hakem heyetleri ve tüketici mahkemeleri yetkilidir.',
  ),
];

const _enPre = [
  LegalSection(
    '1. Seller and service',
    'Rebi Plus is a digital subscription from A3 Biyoteknoloji, which operates Rebi. It covers unlimited chat, premium themes and features tied to a Plus account. Contact is through the in-app Profile screen and the account email.',
  ),
  LegalSection(
    '2. Price and term',
    'Price, currency, tax and renewal period are shown on the payment page before any charge. This form does not fix the amount. The payment page does not open until the approvals below are recorded.',
  ),
  LegalSection(
    '3. Performance',
    'The service is provided electronically and is applied to the account after payment is confirmed.',
  ),
  LegalSection(
    '4. Withdrawal',
    'A consumer may withdraw from a distance contract for a digital service within the statutory period. If you separately ask the service to start immediately and performance begins, withdrawal may be limited under the applicable exception.',
  ),
  LegalSection(
    '5. Complaints',
    'Requests go through Profile or the account email. Consumer arbitration committees and consumer courts have jurisdiction over disputes.',
  ),
];

const _trDistance = [
  LegalSection(
    '1. Taraflar',
    'Alıcı, Rebi hesabının sahibidir. Satıcı, Rebi’yi işleten A3 Biyoteknoloji’dir. İletişim: uygulama içi Profil ve hesap e-postası.',
  ),
  LegalSection(
    '2. Konu',
    'Konu, Rebi Plus dijital aboneliğinin satışı ve elektronik ortamda ifasıdır. Özellikler ön bilgilendirme formunda sayılır.',
  ),
  LegalSection(
    '3. Bedel',
    'Bedel, ödeme sayfasında tahsilattan önce açıklanan tutardır. Onaylar kayda geçmeden o sayfa açılmaz.',
  ),
  LegalSection(
    '4. Derhal başlama',
    'Alıcı, bu sözleşmeyi ön bilgilendirmeden ayrı onaylar ve dijital hizmetin ödeme onayından hemen sonra başlamasını talep eder. İfa başladığında cayma hakkı mevzuattaki istisnayla sınırlanabilir; aksi halde yasal cayma süresi geçerlidir.',
  ),
  LegalSection(
    '5. Kayıt',
    'Onay, ödeme sayfasına geçmeden önce satıcının kaydına yazılır. Hesap silindiğinde bu kayıt, diğer kişisel verilerle birlikte silinir.',
  ),
];

const _enDistance = [
  LegalSection(
    '1. Parties',
    'The buyer is the holder of the Rebi account. The seller is A3 Biyoteknoloji, which operates Rebi. Contact is the in-app Profile screen and the account email.',
  ),
  LegalSection(
    '2. Subject',
    'The subject is the sale and electronic performance of the Rebi Plus digital subscription. Features are listed in the pre-contract information form.',
  ),
  LegalSection(
    '3. Price',
    'The price is the amount shown on the payment page before the charge. That page does not open until the approvals are recorded.',
  ),
  LegalSection(
    '4. Immediate start',
    'The buyer accepts this contract separately from the pre-contract information and asks the digital service to start as soon as payment is confirmed. Once performance begins, withdrawal may be limited by the statutory exception; otherwise the statutory withdrawal period applies.',
  ),
  LegalSection(
    '5. Record',
    'The approval is written to the seller’s record before the payment page opens. When the account is deleted, this record is deleted with the other personal data.',
  ),
];

// Rebi Mağaza fiziksel ürün satışı; web `legalTexts.js` ile birebir (web_sync_test).
const _trGoodsPre = [
  LegalSection(
    '1. Satıcı ve aracı hizmet sağlayıcı',
    'Rebi Mağaza bir pazaryeridir; sepetteki her paketin satıcısı ayrı olabilir. Her paketin satıcısının unvanı, açık adresi, MERSİS numarası ve iletişim bilgisi ödeme ekranındaki “Sipariş ön bilgileri” bölümünde, onaydan önce gösterilir ve sipariş ayrıntısında saklanır. “Rebi Resmi Mağazası” ürünlerinde satıcı A3 Biyoteknoloji A.Ş.’dir. Diğer satıcıların ürünlerinde A3 Biyoteknoloji A.Ş. aracı hizmet sağlayıcıdır; satış sözleşmesi alıcı ile o paketin satıcısı arasında kurulur.',
  ),
  LegalSection(
    '2. Ürünün temel nitelikleri',
    'Ürün adı, boyutu, içeriği ve kullanım bilgisi ürün sayfasında yer alır. Parti numarası ve son kullanma tarihi teslim edilen ambalajın üzerindedir. Kozmetik ürünler bir hastalığı tedavi etmez; Rebi’nin rutin önerileri tıbbi tavsiye değildir.',
  ),
  LegalSection(
    '3. Fiyat ve ödeme',
    'Ürünlerin tüm vergiler dahil satış fiyatı, kargo ücreti ve ödenecek toplam tutar ödeme ekranında, onaydan önce gösterilir; bunun dışında ücret alınmaz. Ödeme banka veya kredi kartıyla, iyzico ödeme kuruluşunun güvenli sayfasında tek seferde alınır. Kart bilgileri Rebi’ye ya da satıcıya ulaşmaz.',
  ),
  LegalSection(
    '4. Teslimat',
    'Ürünler ödeme ekranında yazdığınız adrese kargoyla gönderilir. Satıcı siparişi onaylayıp kargoya verir; kargo firması ve takip numarası Siparişlerim sayfasında görünür. Teslim, sipariş tarihinden itibaren en geç 30 gün içinde yapılır. Satıcı paketi süresi içinde onaylamaz ya da reddederse o paket iptal edilir ve bedeli ödeme aracınıza iade edilir.',
  ),
  LegalSection(
    '5. Cayma hakkı',
    'Ürünü teslim aldığınız günden itibaren 14 gün içinde, gerekçe göstermeden ve cezai şart ödemeden sözleşmeden cayabilirsiniz. Tek siparişteki ürünler ayrı ayrı teslim edilirse süre son ürünün tesliminden itibaren başlar. Cayma hakkını kullanmadan önce de, ürün teslim edilmeden önce de cayabilirsiniz.',
  ),
  LegalSection(
    '6. Cayma hakkının kullanılamadığı durum',
    'Teslimden sonra ambalajı, bandı, mührü veya koruyucu jelatini açılmış olup iadesi sağlık ve hijyen açısından uygun olmayan kozmetik ve kişisel bakım ürünlerinde cayma hakkı kullanılamaz (Mesafeli Sözleşmeler Yönetmeliği m.15/1-ç). Ambalajı açılmamış ürünlerde cayma hakkı geçerlidir. Bu istisna ayıplı ürünleri kapsamaz.',
  ),
  LegalSection(
    '7. Cayma nasıl kullanılır',
    'Süre içinde sosyal@rebiovil.com adresine sipariş numaranızla “Cayma talebi” yazmanız yeterlidir; talebin ulaştığı size e-postayla bildirilir. Ürünü, bildirimden itibaren 10 gün içinde, size iletilen anlaşmalı kargoyla geri gönderirsiniz; bu durumda iade kargo ücreti satıcıya aittir. Ödediğiniz tutar, kargo ücreti dahil, cayma bildiriminin ulaşmasından itibaren en geç 14 gün içinde ödeme aracınıza masrafsız iade edilir; satıcı iadeyi ürün kendisine ulaşana kadar bekletebilir.',
  ),
  LegalSection(
    '8. Ayıplı, hasarlı veya yanlış ürün',
    'Ürün hasarlı, eksik, yanlış ya da son kullanma tarihi geçmiş gelirse 6502 sayılı Kanun’un 11. maddesindeki haklarınızı kullanabilirsiniz: sözleşmeden dönme, bedelden indirim, ücretsiz onarım veya ayıpsız misliyle değişim. Kargo paketi teslimde hasarlıysa kargo görevlisine tutanak tutturmanızı öneririz. Başvurunuzu fotoğrafla birlikte sosyal@rebiovil.com adresine iletebilirsiniz.',
  ),
  LegalSection(
    '9. Şikâyet ve uyuşmazlık',
    'Şikâyetlerinizi sosyal@rebiovil.com adresine ya da ilgili satıcının iletişim adresine iletebilirsiniz. Uyuşmazlıklarda, Ticaret Bakanlığı’nın her yıl belirlediği parasal sınırlar içinde yerleşim yerinizdeki veya işlemin yapıldığı yerdeki tüketici hakem heyetine, sınırın üzerinde tüketici mahkemesine başvurabilirsiniz.',
  ),
  LegalSection(
    '10. Kayıt',
    'Bu formu ve Mesafeli Satış Sözleşmesi’ni ödeme ekranında ayrı ayrı onaylarsınız. Onay zamanı ve o anki sipariş bilgileri (satıcılar, ürünler, tutarlar, teslimat adresi) siparişle birlikte saklanır ve Siparişlerim sayfasındaki sipariş ayrıntısında görüntülenebilir.',
  ),
];

const _enGoodsPre = [
  LegalSection(
    '1. Seller and intermediary',
    'Rebi Shop is a marketplace; each parcel in your cart may have a different seller. Each seller’s trade name, address, MERSIS number and contact details are shown under “Order pre-contract information” on the payment screen before you confirm, and are kept in the order details. For “Rebi Official Store” products the seller is A3 Biyoteknoloji A.Ş. For other sellers’ products A3 Biyoteknoloji A.Ş. is the intermediary service provider; the sales contract is made between the buyer and that parcel’s seller.',
  ),
  LegalSection(
    '2. Main characteristics',
    'Product name, size, ingredients and directions are on the product page. The batch number and expiry date are on the delivered packaging. Cosmetic products do not treat any disease; Rebi’s routine suggestions are not medical advice.',
  ),
  LegalSection(
    '3. Price and payment',
    'The tax-inclusive price of the products, the shipping fee and the total to pay are shown on the payment screen before you confirm; nothing else is charged. Payment is taken once by debit or credit card on the secure page of the payment institution iyzico. Card details never reach Rebi or the seller.',
  ),
  LegalSection(
    '4. Delivery',
    'Products are shipped by cargo to the address you enter on the payment screen. The seller confirms the order and hands it to the carrier; the carrier and tracking number appear under My orders. Delivery is made within 30 days of the order at the latest. If the seller does not confirm a parcel in time or rejects it, that parcel is cancelled and its price is refunded to your payment method.',
  ),
  LegalSection(
    '5. Right of withdrawal',
    'You may withdraw from the contract within 14 days of receiving the product, without giving a reason and without penalty. If items of one order are delivered separately, the period starts when the last item is delivered. You may also withdraw before the product is delivered.',
  ),
  LegalSection(
    '6. When withdrawal does not apply',
    'Withdrawal does not apply to cosmetic and personal care products whose packaging, tape, seal or protective film has been opened after delivery and which cannot be returned for health and hygiene reasons (Distance Contracts Regulation art. 15/1-ç). Withdrawal applies to unopened products. This exception does not cover defective products.',
  ),
  LegalSection(
    '7. How to withdraw',
    'Within the period, write “Withdrawal request” with your order number to sosyal@rebiovil.com; you will be told by email that it has arrived. You send the product back within 10 days of your notice with the contracted carrier you are given; in that case the return shipping is paid by the seller. The amount you paid, shipping included, is refunded to your payment method free of charge within 14 days of your notice; the seller may hold the refund until the product reaches it.',
  ),
  LegalSection(
    '8. Defective, damaged or wrong products',
    'If a product arrives damaged, incomplete, wrong or past its expiry date, you may use your rights under article 11 of Law No. 6502: withdraw from the contract, a price reduction, free repair, or replacement with a non-defective one. If the parcel is damaged on delivery, we recommend having the courier record it. Send your request with photos to sosyal@rebiovil.com.',
  ),
  LegalSection(
    '9. Complaints and disputes',
    'Send complaints to sosyal@rebiovil.com or to the seller’s contact address. For disputes you may apply, within the monetary limits set yearly by the Ministry of Trade, to the consumer arbitration committee where you live or where the purchase was made, and above those limits to the consumer court.',
  ),
  LegalSection(
    '10. Record',
    'You approve this form and the Distance Sales Contract separately on the payment screen. The time of approval and the order details at that moment (sellers, products, amounts, delivery address) are kept with the order and can be viewed in the order details under My orders.',
  ),
];

const _trGoodsDistance = [
  LegalSection(
    '1. Taraflar',
    'Alıcı, siparişi veren Rebi hesabının sahibidir; teslimat bilgileri sipariş özetindedir. Satıcı, sipariş özetinde her paket için unvanı, açık adresi ve iletişim bilgisiyle gösterilen satıcıdır. Rebi Resmi Mağazası ürünlerinde satıcı A3 Biyoteknoloji A.Ş.’dir; diğer satıcıların ürünlerinde A3 Biyoteknoloji A.Ş. aracı hizmet sağlayıcıdır ve satış sözleşmesinin tarafı değildir.',
  ),
  LegalSection(
    '2. Konu',
    'Sözleşmenin konusu, sipariş özetinde nitelikleri, adetleri ve vergiler dahil fiyatları gösterilen ürünlerin satışı ve alıcının adresine teslimidir. Sözleşme, 6502 sayılı Tüketicinin Korunması Hakkında Kanun ve Mesafeli Sözleşmeler Yönetmeliği’ne tabidir.',
  ),
  LegalSection(
    '3. Bedel ve ödeme',
    'Toplam bedel, ürün fiyatları ile kargo ücretinden oluşur ve ödeme ekranında onaydan önce gösterilir. Ödeme, iyzico ödeme kuruluşu aracılığıyla tahsil edilir ve satıcıya mevzuata uygun olarak aktarılır.',
  ),
  LegalSection(
    '4. Satıcının yükümlülükleri',
    'Satıcı ürünü sipariş edilen nitelikte, orijinal ve açılmamış ambalajında, son kullanma tarihi yeterli olarak, ısıya veya kırılmaya duyarlı ürünleri uygun ambalajla gönderir. Teslim, sipariş tarihinden itibaren en geç 30 gün içinde yapılır. Ürünün tedariki imkânsızlaşırsa satıcı bunu 3 gün içinde alıcıya bildirir ve ödenen tutarı en geç 14 gün içinde iade eder.',
  ),
  LegalSection(
    '5. Alıcının yükümlülükleri',
    'Alıcı teslimat bilgilerini doğru verir ve teslimde paketi kontrol eder. Cayma süresi içinde ürünü olağan kontrolün ötesinde kullanırsa ortaya çıkan değer kaybından sorumludur.',
  ),
  LegalSection(
    '6. Cayma hakkı',
    'Alıcı, ürünü teslim aldığı günden itibaren 14 gün içinde gerekçesiz cayabilir. Teslimden sonra ambalajı, bandı veya mührü açılmış olup iadesi sağlık ve hijyen açısından uygun olmayan kozmetik ve kişisel bakım ürünlerinde cayma hakkı kullanılamaz. Cayma ve geri ödeme adımları Ön Bilgilendirme Formu’ndadır (rebiovil.com/urun-on-bilgilendirme).',
  ),
  LegalSection(
    '7. Ayıplı ürün',
    'Ürün ayıplı çıkarsa alıcı 6502 sayılı Kanun’un 11. maddesindeki seçimlik haklarını kullanabilir; satıcı bu haklardan doğan yükümlülüklerden sorumludur.',
  ),
  LegalSection(
    '8. Yürürlük ve kayıt',
    'Sözleşme, alıcının ödeme ekranında Ön Bilgilendirme Formu’ndan ayrı olarak onay vermesi ve ödemenin tamamlanmasıyla kurulur. Onay zamanı ve sipariş bilgileri siparişle birlikte saklanır; alıcı bunlara Siparişlerim sayfasından ulaşabilir.',
  ),
  LegalSection(
    '9. Uyuşmazlık',
    'Uyuşmazlıklarda, Ticaret Bakanlığı’nın her yıl belirlediği parasal sınırlar içinde tüketici hakem heyetleri, sınırın üzerinde tüketici mahkemeleri yetkilidir.',
  ),
];

const _enGoodsDistance = [
  LegalSection(
    '1. Parties',
    'The buyer is the holder of the Rebi account placing the order; delivery details are in the order summary. The seller is the seller shown in the order summary for each parcel with its trade name, address and contact details. For Rebi Official Store products the seller is A3 Biyoteknoloji A.Ş.; for other sellers’ products A3 Biyoteknoloji A.Ş. is the intermediary service provider and not a party to the sales contract.',
  ),
  LegalSection(
    '2. Subject',
    'The subject of the contract is the sale and delivery to the buyer’s address of the products whose characteristics, quantities and tax-inclusive prices are shown in the order summary. The contract is governed by Consumer Protection Law No. 6502 and the Distance Contracts Regulation.',
  ),
  LegalSection(
    '3. Price and payment',
    'The total price consists of the product prices and the shipping fee and is shown on the payment screen before you confirm. Payment is collected through the payment institution iyzico and passed on to the seller in line with the regulations.',
  ),
  LegalSection(
    '4. Seller’s obligations',
    'The seller ships the product as ordered, genuine, in its original unopened packaging, with an adequate expiry date, and packs heat-sensitive or fragile products appropriately. Delivery is made within 30 days of the order at the latest. If the product becomes impossible to supply, the seller tells the buyer within 3 days and refunds the amount paid within 14 days at the latest.',
  ),
  LegalSection(
    '5. Buyer’s obligations',
    'The buyer gives correct delivery details and checks the parcel on delivery. During the withdrawal period the buyer is liable for any loss in value caused by using the product beyond ordinary inspection.',
  ),
  LegalSection(
    '6. Right of withdrawal',
    'The buyer may withdraw without giving a reason within 14 days of receiving the product. Withdrawal does not apply to cosmetic and personal care products whose packaging, tape or seal has been opened after delivery and which cannot be returned for health and hygiene reasons. Withdrawal and refund steps are in the Pre-contract Information form (rebiovil.com/urun-on-bilgilendirme).',
  ),
  LegalSection(
    '7. Defective products',
    'If a product is defective the buyer may use the remedies in article 11 of Law No. 6502; the seller is responsible for the obligations arising from them.',
  ),
  LegalSection(
    '8. Formation and record',
    'The contract is formed when the buyer approves it on the payment screen separately from the Pre-contract Information and the payment is completed. The time of approval and the order details are kept with the order; the buyer can view them under My orders.',
  ),
  LegalSection(
    '9. Disputes',
    'Consumer arbitration committees have jurisdiction within the monetary limits set yearly by the Ministry of Trade, and consumer courts above those limits.',
  ),
];

List<LegalSection> legalSections(String kind, String lang) {
  final en = lang.toLowerCase().startsWith('en');
  if (kind == 'riza') return en ? _enRiza : _trRiza;
  if (kind == 'onbilgi') return en ? _enPre : _trPre;
  if (kind == 'mesafeli') return en ? _enDistance : _trDistance;
  if (kind == 'urun-onbilgi') return en ? _enGoodsPre : _trGoodsPre;
  if (kind == 'urun-mesafeli') return en ? _enGoodsDistance : _trGoodsDistance;
  return en ? _enKvkk : _trKvkk;
}
