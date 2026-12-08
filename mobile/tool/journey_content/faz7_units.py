"""Faz 7 içeriği: aktifler + cilt derdine özel yollar (akne, leke, hassasiyet).

TR ve EN aynı yapıdan üretilir (her metin bir (tr, en) çifti), böylece iki dilin bölüm, beat, seçenek ve doğru cevapları
birebir aynı kalır. Çalıştırınca `assets/stories/{tr,en}/journey.json` dosyalarındaki aynı kimlikli üniteleri yeniler
(yoksa ekler) ve `revision`ı artırır:

    python tool/journey_content/faz7_units.py

Tıbbi dil: genel bilgi, teşhis yok; "dermatoloğa görün" eşikleri açık. Dermatolog okuması önerilir (bkz. plan Faz 7).
"""

import io
import json
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))


def T(tr, en):
    return {'tr': tr, 'en': en}


def say(text, mood=None, when=None):
    b = {'type': 'say', 'text': text}
    if mood:
        b['mood'] = mood
    if when:
        b['when'] = when
    return b


def tip(icon, title, text, when=None):
    b = {'type': 'tip', 'icon': icon, 'title': title, 'text': text}
    if when:
        b['when'] = when
    return b


def opt(id, text, reply, correct=False):
    o = {'id': id, 'text': text, 'reply': reply}
    if correct:
        o['correct'] = True
    return o


def choice(text, *options):
    return {'type': 'choice', 'text': text, 'options': list(options)}


def ask(key, text, *options):
    return {'type': 'ask', 'key': key, 'text': text, 'options': list(options)}


def order(text, steps, explain):
    return {'type': 'order', 'text': text, 'steps': steps, 'explain': explain}


def quest(qid, title, text, trigger=None, after=None):
    b = {'type': 'quest', 'quest': qid, 'title': title, 'text': text}
    if trigger:
        b['trigger'] = trigger
    if after:
        b['after'] = after
    return b


def chapter(id, title, summary, icon, minutes, beats):
    return {'id': id, 'title': title, 'summary': summary, 'icon': icon, 'minutes': minutes, 'beats': beats}


def unit(id, kind, title, subtitle, chapters, focus=None, requires=None, icon=None):
    u = {'id': id, 'kind': kind, 'title': title, 'subtitle': subtitle, 'chapters': chapters}
    if focus:
        u['focus'] = focus
    if requires:
        u['requires'] = requires
    if icon:
        u['icon'] = icon
    return u


OILY = {'key': 'skin_feel', 'in': ['oily', 'mixed']}
DRY = {'key': 'skin_feel', 'in': ['tight']}

UNITS = [
    # ── Aktifler ───────────────────────────────────────────────────────────
    unit('actives', 'actives', T('Aktifleri tanı', 'Know your actives'),
         T('C vitamini, niasinamid, retinoid ve asitler: ne işe yarar, nasıl başlanır', 'Vitamin C, niacinamide, retinoids and acids: what they do, how to start'),
         requires='build-routine', icon='flask', chapters=[
        chapter('vitamin-c', T('C vitamini', 'Vitamin C'), T('Sabahın antioksidanı: güneş kreminin yanında.', 'The morning antioxidant: alongside your sunscreen.'), 'citrus', 2, [
            say(T('C vitamini bir antioksidan: güneşin ve kirliliğin oluşturduğu serbest radikallere karşı cildi destekler.', 'Vitamin C is an antioxidant: it helps skin against free radicals from sun and pollution.'), 'talk'),
            choice(T('C vitamini serumu için en uygun zaman hangisi?', 'When does a vitamin C serum fit best?'),
                   opt('morning', T('Sabah, güneş kreminden önce', 'Morning, before sunscreen'), T('Evet. Gün içindeki güneşe karşı güneş kreminin yanında ek destek olur.', 'Yes. It adds support alongside sunscreen against the day’s sun.'), True),
                   opt('night', T('Yalnızca gece', 'Only at night'), T('Gece de kullanılabilir ama asıl avantajı gündüz, güneş kreminin yanında.', 'It can be used at night, but its main advantage is in the day, alongside sunscreen.')),
                   opt('instead', T('Güneş kremi yerine', 'Instead of sunscreen'), T('Hayır, C vitamini güneş kreminin yerini tutmaz; ikisi birlikte çalışır.', 'No, vitamin C doesn’t replace sunscreen; they work together.'))),
            tip('sun', T('Işıktan ve havadan koru', 'Keep it from light and air'), T('C vitamini havayla ve ışıkla bozulabilir. Kapağını sıkı kapat, serin yerde sakla; rengi koyu turuncuya döndüyse etkisi azalmış olabilir.', 'Vitamin C can break down with air and light. Close the cap tightly and store it somewhere cool; if it turns dark orange it may have lost potency.')),
            choice(T('Sürünce hafif bir karıncalanma oldu. Ne yapmalısın?', 'You feel a light tingle after applying it. What should you do?'),
                   opt('watch', T('Birkaç dakikada geçiyorsa izle; yanma, kızarıklık sürerse bırak', 'If it fades within minutes, watch; if burning or redness lasts, stop'), T('Doğru. Kısa süren hafif his olabilir; süren yanma ya da kızarıklık cildin “dur” demesidir.', 'Right. A brief light feeling can happen; lasting burning or redness is your skin saying “stop”.'), True),
                   opt('more', T('Daha çok sürerim, etkisi artsın', 'Apply more so it works better'), T('Fazlası etkiyi artırmaz, tahrişi artırabilir.', 'More doesn’t mean better results; it can mean more irritation.'))),
            say(T('Rutininde güneş kremi yoksa önce onu yerleştirelim: C vitamini onunla anlamlı.', 'If your routine has no sunscreen yet, let’s add that first: vitamin C makes sense with it.'), 'think'),
            quest('vitc_morning', T('Yarının görevi', 'Tomorrow’s task'), T('Yarın sabah, kullanıyorsan C vitamini serumunu güneş kreminden önce sür ve sabah rutinini işaretle.', 'Tomorrow morning, if you use one, apply your vitamin C serum before sunscreen and mark your morning routine.'), trigger='morning_done', after=1),
        ]),
        chapter('niacinamide', T('Niasinamid', 'Niacinamide'), T('Bariyer, yağ dengesi ve kızarıklık için uyumlu bir yardımcı.', 'An easy-going helper for barrier, oil balance and redness.'), 'droplet', 2, [
            say(T('Niasinamid, B3 vitamininin bir formu. Çoğu cilt tarafından iyi tolere edilir.', 'Niacinamide is a form of vitamin B3. Most skin tolerates it well.')),
            choice(T('Niasinamid en çok neyle bilinir?', 'What is niacinamide best known for?'),
                   opt('barrier', T('Bariyeri desteklemek, yağ ve kızarıklığı dengelemek', 'Supporting the barrier, balancing oil and redness'), T('Evet. Bariyeri güçlendirmeye yardım eder; yağlanma ve kızarıklıkta da destek olabilir.', 'Yes. It helps strengthen the barrier and can also help with oiliness and redness.'), True),
                   opt('peel', T('Cildi soymak', 'Peeling the skin'), T('Hayır, niasinamid bir asit gibi soymaz; daha nazik çalışır.', 'No, niacinamide doesn’t peel like an acid; it works more gently.'))),
            say(T('Yağlanmaya eğilimli olduğunu söylemiştin; niasinamid bu yüzden iyi bir aday olabilir.', 'You mentioned your skin gets oily; that makes niacinamide a good candidate.'), 'happy', when=OILY),
            say(T('Gerginlik yaşadığını söylemiştin; niasinamid bariyeri destekleyen nemlendiricilerde sık bulunur.', 'You mentioned tightness; niacinamide often appears in barrier-supporting moisturizers.'), 'happy', when=DRY),
            tip('info', T('Yüksek oran şart değil', 'High strength isn’t required'), T('Çoğu üründe %2–5 arası oranlar yeterlidir. Çok yüksek oranlar bazı ciltlerde kızarıklık yapabilir.', 'Around 2–5% is enough in most products. Very high strengths can cause redness in some skin.')),
            quest('niacinamide_check', T('Bu haftanın görevi', 'This week’s task'), T('Rafındaki ürünlerin içerik listesine bak: “niacinamide” yazanı var mı? Bulunca “Yaptım” de.', 'Check the ingredient lists on your shelf: does any say “niacinamide”? Tap “Done” when you’ve looked.')),
        ]),
        chapter('retinoid', T('Retinoid', 'Retinoids'), T('Gecenin güçlü aktifi: yavaş başla, sabırlı ol.', 'The night’s strong active: start slow, be patient.'), 'moon', 3, [
            say(T('Retinoidler (retinol ve benzerleri) cildin yenilenmesini destekler; ince çizgi, leke ve sivilce bakımında kullanılır.', 'Retinoids (retinol and relatives) support skin renewal; they’re used for fine lines, spots and breakouts.')),
            choice(T('Retinoide yeni başlayan biri nasıl kullanmalı?', 'How should someone new to retinoids use them?'),
                   opt('slow', T('Haftada 2–3 gece, nohut kadar', '2–3 nights a week, a pea-sized amount'), T('Evet. Cilt alıştıkça sıklık yavaş yavaş artırılır.', 'Yes. Frequency goes up slowly as the skin adjusts.'), True),
                   opt('daily', T('Her gece bol miktarda', 'Every night, generously'), T('Bu genellikle kuruluk ve soyulmayla sonuçlanır. Az ve seyrek başlamak daha güvenli.', 'That usually ends in dryness and peeling. Starting small and less often is safer.')),
                   opt('morning', T('Sabah, güneşten önce', 'In the morning, before going out'), T('Retinoidler gece kullanılır; bazıları ışıkta bozulur ve cildi güneşe duyarlı yapabilir.', 'Retinoids are for night; some break down in light and can make skin more sun-sensitive.'))),
            tip('info', T('Hamilelik ve emzirme', 'Pregnancy and breastfeeding'), T('Hamileysen, hamilelik planlıyorsan ya da emziriyorsan retinoid kullanmadan önce doktoruna danış.', 'If you’re pregnant, planning a pregnancy or breastfeeding, talk to your doctor before using retinoids.')),
            say(T('İlk haftalarda hafif kuruluk ve pullanma olabilir; nemlendirici bu dönemi kolaylaştırır. Ertesi sabah güneş kremi şart.', 'In the first weeks some dryness and flaking can happen; moisturizer makes it easier. Sunscreen the next morning is a must.'), 'think'),
            choice(T('Retinoid gecesinde aynı akşam güçlü bir asit peeling de yapmak iyi fikir mi?', 'Is a strong acid peel on the same night as your retinoid a good idea?'),
                   opt('no', T('Hayır, başlangıçta farklı gecelere ayırırım', 'No, at first I keep them on different nights'), T('Doğru. İkisi birden tahrişi artırabilir; farklı geceler daha güvenli.', 'Right. Together they can increase irritation; different nights are safer.'), True),
                   opt('yes', T('Evet, etkisi katlanır', 'Yes, double the effect'), T('Etki katlanmaz ama tahriş katlanabilir. Başlangıçta ayrı gecelere koy.', 'The effect doesn’t double but irritation can. Keep them on separate nights at first.'))),
            quest('retinoid_slow', T('Bu haftanın görevi', 'This week’s task'), T('Retinoid kullanıyorsan bu hafta en fazla 2–3 gece, nohut kadar sür; diğer geceler yalnızca nemlendir.', 'If you use a retinoid, apply a pea-sized amount on at most 2–3 nights this week; just moisturize on the others.')),
        ]),
        chapter('acids', T('Asitler: AHA ve BHA', 'Acids: AHA and BHA'), T('Nazik eksfoliasyon: ne zaman, ne sıklıkla.', 'Gentle exfoliation: when and how often.'), 'sparkles', 3, [
            say(T('Kimyasal eksfoliyanlar ölü hücreleri nazikçe gevşetir; fiziksel peelinglere göre çoğu zaman daha kontrollüdür.', 'Chemical exfoliants gently loosen dead cells; they’re often more controlled than scrubs.')),
            choice(T('Gözenek içindeki yağa da ulaşabilen hangisi?', 'Which one can also reach into oil inside pores?'),
                   opt('bha', T('BHA (salisilik asit)', 'BHA (salicylic acid)'), T('Evet. BHA yağda çözünür, bu yüzden gözenek ve siyah noktalar için sık seçilir.', 'Yes. BHA is oil-soluble, which is why it’s often chosen for pores and blackheads.'), True),
                   opt('aha', T('AHA (glikolik, laktik asit)', 'AHA (glycolic, lactic acid)'), T('AHA’lar suda çözünür ve daha çok yüzeyde çalışır: pürüzlülük ve donukluk için.', 'AHAs are water-soluble and work mostly on the surface: for roughness and dullness.'))),
            choice(T('Asitle yeni tanışan biri için başlangıç sıklığı?', 'A starting frequency for someone new to acids?'),
                   opt('weekly', T('Haftada 1–2 kez', '1–2 times a week'), T('Doğru. Cilt rahatsa yavaş yavaş artırılır.', 'Right. Increase slowly if your skin is comfortable.'), True),
                   opt('twice-daily', T('Günde iki kez', 'Twice a day'), T('Bu çoğu cilt için fazla; bariyer yıpranabilir.', 'That’s too much for most skin; it can wear down the barrier.'))),
            order(T('Yeni bir aktifi rutine eklemenin sırasını diz.', 'Put the steps for adding a new active in order.'),
                  [T('Yama testi yap', 'Do a patch test'), T('Haftada 1–2 kez başla', 'Start 1–2 times a week'), T('İki hafta cildini gözle', 'Watch your skin for two weeks'), T('Rahatsa sıklığı artır', 'If it’s comfortable, increase frequency')],
                  T('Yavaş başlamak, sorunu erken ve küçükken yakalamanı sağlar.', 'Starting slow helps you catch problems early, while they’re small.')),
            tip('sun', T('Asit = güneş kremi', 'Acids = sunscreen'), T('AHA’lar cildi güneşe daha duyarlı yapabilir. Kullandığın dönemde her sabah güneş kremi sür.', 'AHAs can make skin more sun-sensitive. Wear sunscreen every morning while you use them.')),
            quest('acid_schedule', T('Bu haftanın görevi', 'This week’s task'), T('Asit ya da retinoid kullanıyorsan haftalık takvimini yaz: hangi gece hangisi, hangi gece yalnızca nemlendirici.', 'If you use acids or retinoids, write your weekly plan: which night is which, and which nights are moisturizer-only.')),
        ]),
    ]),

    # ── Akne yolu ──────────────────────────────────────────────────────────
    unit('acne-path', 'track', T('Sivilceyle barış', 'Making peace with breakouts'),
         T('Nasıl oluşur, nazik rutin, alışkanlıklar ve ne zaman doktora', 'How they form, a gentle routine, habits and when to see a doctor'),
         focus=['acne'], requires='know-your-skin', icon='target', chapters=[
        chapter('acne-basics', T('Sivilce nasıl oluşur', 'How breakouts form'), T('Dört etken ve bir altın kural: sıkma.', 'Four factors and one golden rule: don’t squeeze.'), 'microscope', 2, [
            say(T('Sivilce dört şeyin buluşmasıdır: fazla yağ, tıkanan gözenek, bakteri ve iltihap.', 'A breakout is four things meeting: excess oil, a clogged pore, bacteria and inflammation.'), 'talk'),
            say(T('Yağlanmaya eğilimli olduğunu söylemiştin; bu yüzden gözeneklerin tıkanmasını önlemek senin için ayrıca önemli.', 'You said your skin gets oily, so keeping pores clear matters even more for you.'), 'think', when=OILY),
            choice(T('Sivilceyi sıkmak neden önerilmez?', 'Why is squeezing a pimple not recommended?'),
                   opt('scar', T('İltihabı derine itip iz ve leke bırakabilir', 'It can push inflammation deeper and leave marks or scars'), T('Evet. Sıkmak çoğu zaman süreyi uzatır ve geride leke bırakır.', 'Yes. Squeezing often makes it last longer and leaves a mark behind.'), True),
                   opt('fine', T('Hızlı iyileştirir', 'It heals faster'), T('Genellikle tersi olur: iltihap derine iner, iz kalma ihtimali artar.', 'Usually the opposite: inflammation goes deeper and the risk of a scar rises.'))),
            choice(T('Sivilcen varsa nemlendiriciyi bırakmalı mısın?', 'If you have breakouts, should you stop moisturizing?'),
                   opt('keep', T('Hayır, gözenek tıkamayan bir nemlendiriciyle devam', 'No, keep going with a non-clogging moisturizer'), T('Doğru. Kuruyan cilt daha çok tahriş olur; hafif, “non-comedogenic” bir nemlendirici iyi gelir.', 'Right. Dried-out skin gets more irritated; a light, “non-comedogenic” moisturizer helps.'), True),
                   opt('stop', T('Evet, yağı artırır', 'Yes, it adds oil'), T('Nemsizlik cildi yağlanmaya daha çok iter. Hafif bir nemlendirici seç.', 'Lack of moisture can push skin to make more oil. Choose a light moisturizer.'))),
            tip('info', T('Bilmen gereken', 'Good to know'), T('Bu bilgiler geneldir, teşhis yerine geçmez. Ağrılı, derin şişlikler ya da iz bırakan sivilceler için dermatoloğa görün.', 'This is general information, not a diagnosis. For painful, deep bumps or breakouts that leave scars, see a dermatologist.')),
            quest('hands_off', T('Bugünün görevi', 'Today’s task'), T('Bugün yüzüne ellerinle dokunmamaya ve hiçbir sivilceyi sıkmamaya çalış.', 'Today, try not to touch your face and don’t squeeze any breakouts.')),
        ]),
        chapter('acne-routine', T('Sivilceye nazik rutin', 'A gentle routine for breakouts'), T('Az ama düzenli: sert ürünler yerine sabır.', 'Less but regular: patience instead of harsh products.'), 'layers', 3, [
            say(T('Sivilcede en sık hata: cildi kurutup “temizledim” sanmak. Sert ürünler bariyeri bozar, iyileşmeyi yavaşlatır.', 'The most common mistake with breakouts: drying skin out and calling it clean. Harsh products damage the barrier and slow healing.')),
            choice(T('Sivilceye yönelik içerikler hangisi olabilir?', 'Which ingredients are commonly used for breakouts?'),
                   opt('known', T('Salisilik asit, benzoil peroksit, azelaik asit', 'Salicylic acid, benzoyl peroxide, azelaic acid'), T('Evet, bunlar sık kullanılır. Daha güçlü tedaviler için dermatolog değerlendirmesi gerekir.', 'Yes, these are common. Stronger treatments need a dermatologist’s assessment.'), True),
                   opt('diy', T('Diş macunu ve limon', 'Toothpaste and lemon'), T('Bunlar cildi tahriş eder ve leke bırakabilir. Evde karışımlardan uzak dur.', 'These irritate skin and can leave marks. Stay away from home remedies.'))),
            choice(T('Yeni bir sivilce ürününün etkisini görmek ne kadar sürer?', 'How long until a new breakout product shows results?'),
                   opt('weeks', T('Yaklaşık 6–8 hafta, bazen daha uzun', 'About 6–8 weeks, sometimes longer'), T('Doğru. Birkaç günde vazgeçmek, işe yarayacak ürünü erken bırakmak demek.', 'Right. Giving up after a few days can mean dropping something that would have worked.'), True),
                   opt('days', T('2–3 gün', '2–3 days'), T('Cildin yenilenmesi haftalar sürer; sabır en önemli içerik.', 'Skin renewal takes weeks; patience is the key ingredient.'))),
            order(T('Akşam rutini: sırayı diz.', 'Evening routine: put it in order.'),
                  [T('Nazik temizleyici', 'Gentle cleanser'), T('Sivilce için aktif (ör. salisilik asit)', 'Breakout active (e.g. salicylic acid)'), T('Hafif nemlendirici', 'Light moisturizer')],
                  T('Temiz cilde aktif, en son nem: aktifin tahrişini nemlendirici yumuşatır.', 'Active on clean skin, moisture last: the moisturizer softens the active’s irritation.')),
            quest('acne_evening', T('Bu akşamın görevi', 'This evening’s task'), T('Bu akşam rutinini nazik bir temizleyici ve hafif bir nemlendiriciyle tamamla, sonra işaretle.', 'Tonight, finish your routine with a gentle cleanser and a light moisturizer, then mark it done.'), trigger='evening_done'),
        ]),
        chapter('acne-habits', T('Alışkanlıklar ve doktor eşiği', 'Habits and when to see a doctor'), T('Telefon, yastık, eller ve “artık doktor” işaretleri.', 'Phone, pillow, hands and the “time for a doctor” signs.'), 'smartphone', 2, [
            say(T('Küçük alışkanlıklar fark yaratır: yüze değen her yüzey kir ve yağ taşıyabilir.', 'Small habits matter: anything that touches your face can carry dirt and oil.')),
            choice(T('Bunlardan hangisi yanaktaki sivilceleri artırabilir?', 'Which of these can add to breakouts on your cheeks?'),
                   opt('phone', T('Kirli telefon ekranı', 'A dirty phone screen'), T('Evet. Ekranı düzenli silmek basit ama etkili bir adım.', 'Yes. Wiping your screen regularly is a simple but effective step.'), True),
                   opt('water', T('Su içmek', 'Drinking water'), T('Su içmek sorun değil; ekran, yastık kılıfı ve eller daha olası suçlular.', 'Drinking water isn’t the issue; screens, pillowcases and hands are likelier culprits.'))),
            tip('info', T('Ne zaman dermatolog?', 'When to see a dermatologist?'), T('Ağrılı ve derin şişlikler, iz bırakan sivilceler ya da 2–3 ay düzenli bakıma rağmen düzelmeyen durumlarda bir dermatoloğa görün.', 'See a dermatologist for painful deep bumps, breakouts that scar, or no improvement after 2–3 months of consistent care.')),
            ask('acne_when', T('Sivilcelerin en çok ne zaman artıyor?', 'When do your breakouts tend to flare?'),
                opt('cycle', T('Adet döneminde', 'Around my period'), T('Hormonlar etkili olabilir. Takvimini bilmek, o günlerde rutinini sade tutmana yardım eder.', 'Hormones can play a role. Knowing your calendar helps you keep your routine simple on those days.')),
                opt('stress', T('Stresli günlerde', 'On stressful days'), T('Stres de tetikleyebilir. Uyku ve düzenli rutin bu dönemlerde iki iyi dost.', 'Stress can trigger them too. Sleep and a steady routine are two good friends then.')),
                opt('random', T('Belli bir zamanı yok', 'No clear pattern'), T('Cilt günlüğüne fotoğraf eklemek, zamanla bir düzen görmeni sağlayabilir.', 'Adding photos to your skin journal can help a pattern show up over time.'))),
            say(T('Cilt günlüğü bu dönemleri yakalamak için iyi bir araç.', 'Your skin journal is a good tool for catching those days.'), 'happy', when={'key': 'acne_when', 'in': ['cycle', 'random']}),
            quest('phone_clean', T('Bugünün görevi', 'Today’s task'), T('Telefon ekranını sil ve bu hafta yastık kılıfını değiştirmeyi takvimine ekle.', 'Wipe your phone screen and add a pillowcase change to your calendar this week.')),
        ]),
    ]),

    # ── Leke yolu ──────────────────────────────────────────────────────────
    unit('spots-path', 'track', T('Lekelere ışık tut', 'Shedding light on dark spots'),
         T('Lekenin nedeni, güneşle ilişkisi ve sabırlı bakım', 'Why spots form, the sun connection and patient care'),
         focus=['spots'], requires='know-your-skin', icon='sun', chapters=[
        chapter('spots-why', T('Leke neden olur', 'Why dark spots happen'), T('Melanin, güneş, sivilce izi ve hormonlar.', 'Melanin, sun, breakout marks and hormones.'), 'search', 2, [
            say(T('Leke, cildin renk pigmenti melaninin bir bölgede fazla üretilmesidir. Cilt bunu çoğu zaman korunmak için yapar.', 'A dark spot is melanin, the skin’s pigment, being overproduced in one area. Skin often does this to protect itself.')),
            ask('spot_kind', T('Seninkiler daha çok hangisine benziyor?', 'Which do yours look most like?'),
                opt('after_acne', T('Sivilce sonrası kalan izler', 'Marks left after breakouts'), T('Buna iltihap sonrası leke denir; zamanla açılır, güneşten korumak süreci hızlandırır.', 'These are called post-inflammatory marks; they fade over time, and sun protection speeds that up.')),
                opt('sun', T('Güneş gören yerlerde küçük lekeler', 'Small spots where the sun hits'), T('Güneş lekeleri yılların birikimidir; en güçlü önlem günlük güneş koruması.', 'Sun spots build up over years; daily sun protection is the strongest defense.')),
                opt('patches', T('Yanak ve alında geniş, simetrik alanlar', 'Broad, symmetric patches on cheeks and forehead')
                    , T('Bu tür lekelerde hormonlar ve ışık rol oynayabilir; dermatoloğa göstermek iyi olur.', 'Hormones and light can play a role in this type; it’s good to have a dermatologist look.')),
                opt('unsure', T('Emin değilim', 'Not sure'), T('Sorun değil. Cilt günlüğüne fotoğraf eklemek değişimi izlemeni kolaylaştırır.', 'That’s fine. Adding photos to your skin journal makes changes easier to follow.'))),
            say(T('Sivilce izleri için en iyi önlem yenilerini önlemek: sivilce yolu da işine yarayabilir.', 'The best defense against breakout marks is preventing new ones: the breakout path may help too.'), 'think', when={'key': 'spot_kind', 'in': ['after_acne']}),
            choice(T('Lekeyi en çok hangisi koyulaştırır?', 'What darkens spots the most?'),
                   opt('sun', T('Korumasız güneş', 'Unprotected sun'), T('Evet. Güneş, bakımla açtığın lekeyi birkaç günde geri koyulaştırabilir.', 'Yes. Sun can darken in days a spot you’ve spent weeks fading.'), True),
                   opt('water', T('Su içmemek', 'Not drinking water'), T('Su önemli ama lekenin bir numaralı etkeni güneş.', 'Water matters, but the number one factor for spots is the sun.'))),
            tip('info', T('Değişen ben ya da leke', 'A changing mole or spot'), T('Şekli, rengi ya da boyutu değişen, kanayan veya yeni çıkan bir ben ya da lekeyi bir dermatoloğa göster.', 'Show a dermatologist any mole or spot that changes shape, color or size, bleeds, or is new.')),
            quest('spots_photo', T('Bu haftanın görevi', 'This week’s task'), T('Lekelerini izlemek için cilt günlüğüne gün ışığında bir fotoğraf ekle.', 'Add a daylight photo to your skin journal to track your spots.'), trigger='journal_photo'),
        ]),
        chapter('spots-sun', T('Leke ve güneş', 'Spots and the sun'), T('Lekenin en büyük dostu da düşmanı da güneş.', 'The sun is a spot’s best friend and worst enemy.'), 'sun', 2, [
            say(T('Lekeye karşı en güçlü ürün, aslında her sabah sürdüğün güneş kremi.', 'The strongest product against spots is the sunscreen you put on every morning.')),
            choice(T('Lekeye eğilimli cilt için güneş kremi nasıl olmalı?', 'What should sunscreen be like for spot-prone skin?'),
                   opt('broad', T('Geniş spektrumlu, SPF 30 ve üstü', 'Broad-spectrum, SPF 30 or higher'), T('Doğru. UVA ve UVB’ye karşı koruma, lekenin koyulaşmasını önlemeye yardım eder.', 'Right. Protection against UVA and UVB helps keep spots from darkening.'), True),
                   opt('low', T('SPF 15 yeter', 'SPF 15 is enough'), T('Lekeye eğilimli ciltte SPF 30 ve üstü önerilir.', 'For spot-prone skin, SPF 30 or higher is recommended.'))),
            tip('palette', T('Renkli güneş kremleri', 'Tinted sunscreens'), T('Bazı lekeler görünür ışıktan da etkilenir. Demir oksit içeren renkli güneş kremleri bu ışığa karşı ek koruma sağlayabilir.', 'Some spots are affected by visible light too. Tinted sunscreens with iron oxides can add protection against it.')),
            choice(T('Bulutlu bir günde güneş kremi gerekir mi?', 'Do you need sunscreen on a cloudy day?'),
                   opt('yes', T('Evet, UV bulutları geçer', 'Yes, UV gets through clouds'), T('Evet. UV ışınlarının önemli bir kısmı bulutu geçer.', 'Yes. A large share of UV gets through clouds.'), True),
                   opt('no', T('Hayır', 'No'), T('Bulut UV’yi tamamen engellemez; leke için her gün koruma önemli.', 'Clouds don’t fully block UV; daily protection matters for spots.'))),
            quest('spf_reapply', T('Bugünün görevi', 'Today’s task'), T('Bugün dışarıdaysan güneş kremini öğleden sonra bir kez daha tazele.', 'If you’re out today, reapply your sunscreen once more in the afternoon.')),
        ]),
        chapter('spots-care', T('Lekeye sabırlı bakım', 'Patient care for spots'), T('Hangi içerikler, ne kadar sürede?', 'Which ingredients, and how long?'), 'hourglass', 3, [
            say(T('Lekeler yavaş oluşur, yavaş açılır. Doğru içerik ve güneş korumasıyla çoğu zaman haftalar içinde fark görülür.', 'Spots form slowly and fade slowly. With the right ingredients and sun protection, change often shows within weeks.')),
            choice(T('Lekeye yönelik bakımda sık kullanılan içerikler hangileri?', 'Which ingredients are common in care for spots?'),
                   opt('known', T('C vitamini, niasinamid, azelaik asit, retinoid', 'Vitamin C, niacinamide, azelaic acid, retinoids'), T('Evet. Hangisinin sana uygun olduğu cildine ve rutinine bağlı.', 'Yes. Which suits you depends on your skin and routine.'), True),
                   opt('lemon', T('Limon suyu ve karbonat', 'Lemon juice and baking soda'), T('Bunlar cildi tahriş eder; tahriş de yeni leke demek olabilir.', 'These irritate skin, and irritation can mean new spots.'))),
            choice(T('Leke bakımında sonuç görmek ne kadar sürer?', 'How long until spot care shows results?'),
                   opt('months', T('Yaklaşık 8–12 hafta', 'About 8–12 weeks'), T('Doğru. Düzenli kullanım ve her gün güneş koruması şart.', 'Right. Consistent use and daily sun protection are a must.'), True),
                   opt('week', T('Bir hafta', 'One week'), T('Bir haftada fark beklemek hayal kırıklığı yaratır; süreci aylarla düşün.', 'Expecting change in a week leads to disappointment; think in months.'))),
            tip('info', T('Tek seferde bir yenilik', 'One new thing at a time'), T('Birden çok yeni ürünü aynı anda başlatırsan, tahriş olursa hangisinden olduğunu bilemezsin.', 'If you start several new products at once and get irritated, you won’t know which one caused it.')),
            quest('spots_routine', T('Yarının görevi', 'Tomorrow’s task'), T('Yarın sabah rutinini güneş kremiyle bitir ve işaretle.', 'Tomorrow morning, finish your routine with sunscreen and mark it done.'), trigger='morning_done', after=1),
        ]),
    ]),

    # ── Hassasiyet yolu ────────────────────────────────────────────────────
    unit('calm-path', 'track', T('Hassas cildi sakinleştir', 'Calming sensitive skin'),
         T('Tetikleyiciler, sade rutin ve bariyer onarımı', 'Triggers, a simple routine and barrier repair'),
         focus=['calm'], requires='know-your-skin', icon='feather', chapters=[
        chapter('calm-signs', T('Hassas cildin dili', 'What sensitive skin is saying'), T('Batma, kızarıklık ve en sık tetikleyiciler.', 'Stinging, redness and the most common triggers.'), 'feather', 2, [
            say(T('Hassas cilt ürünlere, sıcağa ya da rüzgâra çabuk tepki verir: batma, yanma, kızarıklık.', 'Sensitive skin reacts quickly to products, heat or wind: stinging, burning, redness.')),
            choice(T('Bunlardan hangisi hassas ciltte sık tetikleyicidir?', 'Which is a common trigger for sensitive skin?'),
                   opt('fragrance', T('Parfüm ve yoğun esans', 'Fragrance and strong essential oils'), T('Evet. Parfümsüz ürünler hassas ciltte genellikle daha rahattır.', 'Yes. Fragrance-free products are usually more comfortable for sensitive skin.'), True),
                   opt('water', T('Ilık su', 'Lukewarm water'), T('Ilık su dosttur; sıcak su ve sert ovalama sorun çıkarır.', 'Lukewarm water is a friend; hot water and harsh rubbing are the problem.'))),
            say(T('Gerginlik hissettiğini söylemiştin; bu, bariyerin desteğe ihtiyacı olduğunun işareti olabilir.', 'You mentioned tightness; that can be a sign your barrier needs support.'), 'concerned', when=DRY),
            choice(T('Cildin hassasken peeling yapmak iyi fikir mi?', 'Is exfoliating a good idea while your skin is reactive?'),
                   opt('pause', T('Hayır, önce sakinleşmesini beklerim', 'No, I wait for it to calm down first'), T('Doğru. Bariyer toparlanmadan eksfoliyasyon tahrişi artırır.', 'Right. Exfoliating before the barrier recovers increases irritation.'), True),
                   opt('scrub', T('Evet, ölü deriyi atmak iyi gelir', 'Yes, removing dead skin helps'), T('Hassas dönemde peeling bariyeri daha da yorar; önce onarım.', 'During a reactive phase, exfoliating wears the barrier further; repair comes first.'))),
            tip('info', T('Bilmen gereken', 'Good to know'), T('Yüzde kalıcı kızarıklık, belirgin damarlar ya da sivilceye benzeyen kabarıklıklar başka bir durumun işareti olabilir; bir dermatoloğa görün.', 'Persistent facial redness, visible vessels or pimple-like bumps can signal another condition; see a dermatologist.')),
            quest('fragrance_check', T('Bu haftanın görevi', 'This week’s task'), T('Yüzüne sürdüğün ürünlerin içeriğinde “parfum” ya da “fragrance” var mı bak.', 'Check whether the products you put on your face list “parfum” or “fragrance”.')),
        ]),
        chapter('calm-simplify', T('Sadeleştir', 'Simplify'), T('Az ürün, az risk: üç adımlık rutin.', 'Fewer products, less risk: a three-step routine.'), 'leaf', 2, [
            say(T('Hassas ciltte en etkili hamle çoğu zaman bir şey eklemek değil, çıkarmaktır.', 'With sensitive skin, the most effective move is often removing something, not adding.')),
            order(T('Hassas cilt için temel sabah rutinini diz.', 'Put a basic morning routine for sensitive skin in order.'),
                  [T('Nazik temizleme (ya da yalnızca su)', 'Gentle cleanse (or just water)'), T('Parfümsüz nemlendirici', 'Fragrance-free moisturizer'), T('Güneş kremi', 'Sunscreen')],
                  T('Üç adım yeter. Cilt sakinleşince yenileri tek tek eklenir.', 'Three steps are enough. New ones get added one by one once skin calms down.')),
            choice(T('Hassas ciltte bazen daha iyi tolere edilen güneş kremi türü?', 'Which sunscreen type is sometimes better tolerated by sensitive skin?'),
                   opt('mineral', T('Mineral filtreli (çinko oksit, titanyum dioksit)', 'Mineral filters (zinc oxide, titanium dioxide)'), T('Evet. Mineral filtreler bazı hassas ciltlerde daha rahat olabilir.', 'Yes. Mineral filters can be more comfortable for some sensitive skin.'), True),
                   opt('none', T('Hiç sürmemek', 'Not wearing any'), T('Güneş hassasiyeti ve kızarıklığı artırabilir; koruma şart.', 'Sun can worsen sensitivity and redness; protection is a must.'))),
            quest('one_product', T('Bu haftanın görevi', 'This week’s task'), T('Bu hafta rutinine yeni ürün ekleme; cildin sade rutinle nasıl hissettiğini gözle.', 'Don’t add any new product this week; notice how your skin feels with a simple routine.')),
        ]),
        chapter('calm-barrier', T('Bariyeri onar', 'Repair the barrier'), T('Seramid, gliserin, pantenol: cildin onarım ekibi.', 'Ceramides, glycerin, panthenol: the skin’s repair crew.'), 'shield', 3, [
            say(T('Bariyer, tuğla (hücreler) ve harçtan (yağlar) oluşan bir duvar gibidir. Harç eksilince cilt su kaybeder ve tepki verir.', 'The barrier is like a wall of bricks (cells) and mortar (lipids). When mortar runs low, skin loses water and reacts.')),
            choice(T('Bariyeri destekleyen içerikler hangileri?', 'Which ingredients support the barrier?'),
                   opt('repair', T('Seramid, gliserin, pantenol', 'Ceramides, glycerin, panthenol'), T('Evet. Bu içerikler harcı tamamlar ve nemi tutar.', 'Yes. These ingredients refill the mortar and hold moisture.'), True),
                   opt('alcohol', T('Yoğun alkol ve mentol', 'Lots of alcohol and menthol'), T('Bunlar ferahlık verir ama hassas cildi daha da yorar.', 'These feel fresh but tire sensitive skin further.'))),
            choice(T('Yeni bir ürünü hassas ciltte denemeden önce ne yaparsın?', 'What do you do before trying a new product on sensitive skin?'),
                   opt('patch', T('Birkaç gün kulak arkası ya da çene altında denerim', 'Test it behind the ear or under the jaw for a few days'), T('Doğru. Yama testi sorunu küçük bir alanda yakalar.', 'Right. A patch test catches problems on a small area.'), True),
                   opt('full', T('Doğrudan tüm yüze sürerim', 'Apply it straight to my whole face'), T('Tepki olursa tüm yüz etkilenir. Önce küçük bir alan.', 'If it reacts, your whole face suffers. A small area first.'))),
            tip('droplets', T('Nemi hapset', 'Lock in moisture'), T('Yüzünü yıkadıktan sonra, cilt hâlâ hafif nemliyken nemlendiriciyi sür.', 'Apply moisturizer right after washing, while skin is still slightly damp.')),
            quest('calm_evening', T('Bu akşamın görevi', 'This evening’s task'), T('Bu akşam yüzünü ılık suyla yıka, nemli cilde nemlendiricini sür ve rutinini işaretle.', 'Tonight, wash with lukewarm water, apply moisturizer to damp skin and mark your routine done.'), trigger='evening_done'),
        ]),
    ]),
]


def localize(node, lang):
    if isinstance(node, dict):
        if set(node.keys()) == {'tr', 'en'}:
            return node[lang]
        return {k: localize(v, lang) for k, v in node.items()}
    if isinstance(node, list):
        return [localize(v, lang) for v in node]
    return node


def main():
    for lang in ('tr', 'en'):
        path = os.path.join(ROOT, 'assets', 'stories', lang, 'journey.json')
        data = json.loads(io.open(path, encoding='utf-8').read())
        units = [localize(u, lang) for u in UNITS]
        ids = {u['id'] for u in units}
        data['units'] = [u for u in data['units'] if u['id'] not in ids] + units
        data['revision'] = int(data.get('revision', 0)) + 1
        out = json.dumps(data, ensure_ascii=False, indent=2) + '\n'
        io.open(path, 'w', encoding='utf-8', newline='\n').write(out)
        print(lang, len(data['units']), 'units, revision', data['revision'])


if __name__ == '__main__':
    main()
