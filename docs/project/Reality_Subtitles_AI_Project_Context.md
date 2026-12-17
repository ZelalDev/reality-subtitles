# Reality Subtitles — AI Project Context & Development Roadmap

**Sürüm:** 1.0 | **Tarih:** 25 Kasım 2026  
**Amaç:** Yapay zekâ destekli geliştirme oturumları için kalıcı proje bağlamı. Bu belgeyi mevcut kod ve test sonuçlarıyla birlikte değerlendir. Durum maddelerini kodu incelemeden tamamlanmış kabul etme.

## 1. Ürün vizyonu (değiştirilmemesi gereken hedef)

Reality Subtitles, özellikle işitme güçlüğü yaşayan kişilerin gerçek dünyadaki konuşmaları telefon kamerası üzerinde canlı Türkçe altyazılarla takip etmesini sağlayan bir iOS erişilebilirlik uygulamasıdır.

**Ana kullanım senaryosu:** Kullanıcı amfinin en arka sırasında oturur, iPhone kamerasını hocaya doğrultur, hedef konuşmacıyı seçer ve dersi Instagram Reels izler gibi kamera görüntüsünün üzerindeki canlı altyazılardan takip eder. Diğer öğrencilerin konuşmaları ve ortam gürültüsü mümkün olduğunca bastırılır. Kullanıcı transkripti daha sonra okuyabilir.

Başarı yalnızca kamera üzerine metin yerleştirmek değildir. Uzak, gürültülü ortamda hedef konuşmacının sözlerini anlaşılır, doğru ve düşük gecikmeli biçimde göstermek temel teknik hedeftir. Türkçe önceliklidir; cihaz üzerinde/offline çalışma, düşük kaynak tüketimi, ücretsiz ve açık kaynaklı bileşenler tercih edilir. Akademik prototipte masaüstü/Colab deneyleri kabul edilir.

Saf dudak okuma ayrı bir araştırma hattıdır. Sabit kelime sözlüğü veya önceden öğretilmiş cümle eşleştirmesi nihai çözüm değildir. Sesin hiç yakalanamadığı mesafelerde güvenilir altyazı garanti edilemez; bu sınır ölçülmelidir.

## 2. Mevcut proje bağlamı

- Platform: iOS, Swift/SwiftUI; geliştirici cihazları MacBook Air M3 16 GB ve iPhone 15.
- Repo: https://github.com/ZelalDev/reality-subtitles (erişimi ve güncel dalı doğrula).
- Mevcut çalışmalardan bildirilen bileşenler: SwiftUI, AVAudioRecorder, WhisperKit, Apple Vision yüz/dudak ROI tespiti, arka kamera, başlat/durdur, yeşil çerçeve. Bunların aynı oturumda entegre çalıştığı veya canlı akışa hazır olduğu henüz bu belgede doğrulanmış değildir.
- Masaüstü prototipinde FastAPI ve faster-whisper kullanıldı; İngilizce base.en modeli Türkçe üretim hattına uygun değildir. Türkçe için multilingual model kullanılmalıdır.
- WhisperKit multilingual Base ve Tiny seçenekleri araştırıldı. Kalite ve hız karşılaştırması gerekli.
- MultiVSR (Oxford) ile Türkçe görsel konuşma tanıma denendi. Colab T4 üzerinde bellek ve bağımlılık sorunları yaşandı.
- Bildirilen son 3 Türkçe kısa klip deneyinde tam video WER %135,3; konuşma aralığı seçilince %88,2. Üç kliplik smoke-train loss 4,0107 → 4,0102; WER değişmedi. Bunlar küçük örneklemli ön sonuçlardır, genel model başarısı değildir. Tekrarlayan yanlış kelimeler gözlendi. WER ekleme hataları nedeniyle %100'ü aşabilir.
- Sonraki video hazırlama deneyinde 25 FPS dönüşümü ve 20/20 başarılı crop kontrolü bildirildi; doğru kırpma tek başına doğru dudak okuma kanıtı değildir.
- Colab oturumu kesilebildiği için model ağırlıkları, deney kodu, veri manifestleri ve sonuçlar kalıcı depolamada tutulmalıdır.

## 3. Hedef arayüz

Referans görsel: `Reality_Subtitles_UI_Reference.png` (ayrıca yüklenebilir). Bu, çalışan uygulama ekran görüntüsü değil, hedef tasarım mockup'ıdır.

- Tam ekran arka kamera görüntüsü, hocayı çevreleyen yeşil takip çerçevesi.
- Üstte Reality Subtitles başlığı, CANLI durumu, Hoca odakta etiketi, TR dil seçimi, Gürültü Azaltma kontrolü, Transkript erişimi.
- Alt bölgede yüksek kontrastlı yarı saydam koyu altyazı kutusu; büyük beyaz metin, mor vurgu; aktif metin ve bir önceki tamamlanmış cümle.
- Altta Kamera + Ses modu, başlat/duraklat, Transkripti Kaydet, Ayarlar.
- Erişilebilirlik: Dynamic Type, VoiceOver etiketleri, okunabilir kontrast, renk dışında durum belirtimi, büyük dokunma hedefleri.
- Durum etiketleri gerçek sistem durumundan türetilmelidir. Hedefi yalnızca görsel olarak takip etmek, sesinin ayrıştırıldığı anlamına gelmez. Özellik hazır değilse kullanıcıya bunu açıkça göster.

## 4. Önerilen teknik mimari

```text
Arka kamera -> hedef kişi seçimi -> yüz/dudak takibi -> zaman damgalı görsel özellikler
                                                         |
Mikrofon -> PCM ses tamponu -> ses kalitesi ölçümü ------> AV-TSE / ses iyileştirme
                                                         |
                                      ham ses fallback <-+-> iyileştirilmiş ses
                                                         |
                                      WhisperKit (Türkçe multilingual ASR)
                                                         |
                                      kısmi/nihai transkript -> SwiftUI overlay
                                                         |
                                      yerel transkript geçmişi ve ölçüm kayıtları
```

AV-TSE = Audio-Visual Target Speaker Extraction. Görsel konuşma ipuçları ve mikrofon sinyali birlikte kullanılarak hedef konuşmacının sesi ayrıştırılmaya çalışılır. Bu yöntem saf dudak okumadan farklıdır; kayıp ses bilgisini kesin olarak geri getirmez.

Araştırma adayları (güncel kaynak, lisans, ağırlık erişimi ve cihaz desteği kullanılmadan önce doğrulanacak):
- RAVEN: https://bose.github.io/RAVEN/ ; https://github.com/Bose/RAVEN
- Falcon: https://github.com/JusperLee/Falcon
- Virtual Mic: https://github.com/Akshatb2006/Virtual_Mic
- Apple Audio Zoom: https://developer.apple.com/documentation/avfoundation/avcapturedeviceinput/isaudiozoomenabled
- WhisperKit: https://github.com/argmaxinc/WhisperKit
- MultiVSR: mevcut deney ortamı ve gerçek kaynak repo üzerinden doğrula.

Açık kaynak araştırma ve API belgelerinden öğren; lisanslara uy. Modelin gerçek zamanlı masaüstü çalışması, iPhone 15 üzerinde çalışacağını garanti etmez. Core ML dönüşümünü ancak operatör, bellek, hız ve doğruluk açısından uygulanabilirlik gösterildiğinde planla. Apple Audio Zoom desteğini cihazda sorgula ve gerçek etkisini ölç; desteklenmiyorsa alternatif kullan.

## 5. Geliştirme checklist'i

Durum kodları: `[x]` kanıtla doğrulanmış/tamamlanmış, `[ ]` yapılacak veya henüz doğrulanmamış. Başlangıçta maddeler doğrulanmamıştı; her madde ancak ilgili kod, test veya cihaz kanıtı görüldüğünde işaretlenir. Mevcut bileşenleri yeniden yazmadan önce incele.

### P0 — Önce mevcut sistemi doğrula ve çalışan birleşik demo oluştur
- [x] Repo dosya yapısını, son commit'i, mevcut ekranları ve bağımlılıkları incele; durum tablosu çıkar. (27 Kasım 2026 kaynak denetimi; tablo aşağıda.)
- [ ] iPhone üzerinde mevcut kamera önizlemesini, Vision takibini ve WhisperKit hattını ayrı ayrı doğrula.
- [ ] Kamera ve mikrofon izinlerini, eşzamanlı capture ve audio session yönetimini doğrula.
- [ ] Arka kamera canlı önizleme ve uygun zoom kontrolü.
- [ ] Zaman damgalı PCM ses akışı, tampon yönetimi ve kesinti sonrası toparlanma.
- [ ] Türkçe multilingual WhisperKit ile parça parça transkripsiyon; Tiny/Base karşılaştırması.
- [ ] Kısmi ve kesinleşmiş altyazıyı ayrı yönet; tekrar eden metinleri birleştir, cümleleri kesme.
- [ ] Kamera üzerine büyük, akıcı, yüksek kontrastlı canlı altyazı overlay'i.
- [ ] Başlat/duraklat/durdur, yükleniyor ve hata durumları.
- [ ] Basit yerel transkript kaydetme.
- [ ] İlk ham ses baseline ölçümleri: WER, CER, gecikme, bellek.

### İlk P0 doğrulaması — mevcut durum tablosu (27 Kasım 2026)

Bu tablo kod ve doküman incelemesine dayanır. Fiziksel iPhone'da çalışma veya performans doğrulaması anlamına gelmez.

| Alan | Kodda bulunan durum | Kanıt / sınır |
|---|---|---|
| Repo ve son commit | iOS SwiftUI uygulaması, web demo, araştırma ve ilerleme belgeleri mevcut. Yerel HEAD `aed8d08` ve GitHub varsayılan dalındaki en son commit eşleşiyor. | `README.md`, `ios/`, `demo/`, `docs/`; GitHub commit araması, `aed8d08` (22 Kasım 2026). Yerel dal `docs/progress-2026-11-20`; çalışma ağacında önceden var olan bir belge değişikliği ve `tools/` dosyaları bulunuyor. |
| Ekranlar | `HomeView`, ayrı `ContentView` (Speech-to-Text) ve `LipReadingView` ekranlarına yönlendiriyor. | `ios/RealitySubtitles/HomeView.swift`; referans görselindeki birleşik canlı kamera/altyazı ekranı mevcut ekran akışında yok. |
| Ses ve ASR | `AudioRecorder`, durdurulunca çözümlenmek üzere geçici AAC/M4A dosyası kaydediyor. `AudioTranscriber`, WhisperKit Tiny/Base ve Türkçe (`tr`) çözümleme kullanıyor. | `AudioRecorder.swift`, `AudioTranscriber.swift`, `ContentView.swift`. Parça parça PCM akışı veya kayıt sırasında canlı transkripsiyon yok. Geçici ses işlemden sonra siliniyor. |
| Kamera ve Vision | Ayrı dudak tespiti ekranı arka kamerayı ve Vision yüz işaretlerini kullanıyor; en büyük görünen yüzü izliyor, dudak çerçevesi/kırpması ve hareket ölçümü sağlıyor. | `LipCamera.swift`, `LipReadingView.swift`, `LipFrameBuffer.swift`, `LipMotion.swift`. Bu hat kelime tanımıyor ve sesle eşleşmiyor; cihaz davranışı bu denetimde denenmedi. |
| Bağımlılıklar ve hedef | Xcode projesi WhisperKit paket deposunu bağlıyor; kilit dosyasında `argmax-oss-swift` 1.1.0 ve `swift-argument-parser` 1.8.2 var. iOS hedefi 27.0. | `project.pbxproj`, `Package.resolved`; README Xcode 27.1 ile imzasız genel iOS derlemesinin başarılı olduğunu bildiriyor. Bu oturumda derleme çalıştırılmadı. |
| Kontroller ve doğrulama sınırı | Dudak hareketi ve kare tamponu için bağımsız Swift kontrol dosyaları var. | `tests/LipMotionChecks.swift`, `tests/LipFrameBufferChecks.swift`; bu oturumda testler veya fiziksel cihaz kontrolleri çalıştırılmadı. README'deki geçmiş doğrulama ayrı tutuldu. |

Önceden var olan çalışma ağacı değişiklikleri korunmuştur: `docs/research/lip-reading-model-comparison.md` ve `tools/`.

### P1 — Mockup görünümü ve konuşmacı takibi
- [ ] Referans arayüzü SwiftUI ile uygula; güvenli alan ve farklı ekran boyutlarını test et.
- [ ] Üst başlık, canlı durum, TR, hedef durumu, transkript ve gürültü azaltma kontrolleri.
- [ ] Alt toolbar, kamera+ses/sadece ses modu, kaydet ve ayarlar.
- [ ] Aktif altyazı ve önceki tamamlanan metin; uzun cümle ve satır kırma.
- [ ] Ekrana dokunarak hedef kişi seçimi; uygun başlangıçta tek kişi otomatik seçilebilir.
- [ ] Vision yüz/ağız ROI takibi ve koordinat dönüşümleri (zoom, yön, crop).
- [ ] Hedef kaybı, yeniden bulma ve yanlış kişiye geçişi engelleme.
- [ ] Gerçek durum göstergeleri; düşük ses veya düşük görüntü kalitesinde uyarı.
- [ ] Yazı boyutu, dil, ses modu, model seçimi, otomatik kayıt ve gizlilik ayarları.
- [ ] Transkript geçmişi, tarih/oturum adı, kopyalama ve dışa aktarma.
- [ ] VoiceOver, Dynamic Type ve erişilebilir kontrast testleri.

### P2 — Ana araştırma: arka sıradan hocanın sesini ayırma (ürün için kritik)
Bu fazı P0/P1 tamamlanana kadar bütünüyle erteleme; teknik uygulanabilirlik deneylerine erken başla.
- [ ] RAVEN/Falcon/alternatiflerin kod, lisans, model ve girdi gereksinimlerini doğrula.
- [ ] Bir adayı Colab veya Mac üzerinde örnek veriyle çalıştır; kurulumu yeniden üretilebilir kaydet.
- [ ] Aynı Türkçe kliplerde ham ses + ASR baseline oluştur.
- [ ] Aynı kliplerde ses tabanlı gürültü azaltma + ASR kontrolü oluştur.
- [ ] Aynı kliplerde AV-TSE + ASR testi yap; görsel ve ses zamanlarını hizala.
- [ ] Hedef konuşmacı ile diğer konuşmacının sözlerini ayrı referanslarla değerlendir.
- [ ] 2 m, 5 m, 10 m ve gerçek arka sıra mesafesinde test; ışık, zoom ve ağız ROI piksel boyutu kaydı.
- [ ] Yankı, sınıf uğultusu, üst üste konuşma, hocanın hareketi ve tahtaya dönmesi senaryoları.
- [ ] Apple Audio Zoom veya cihazın desteklediği yönlü ses seçeneklerini kontrol et; ham sesle kıyasla.
- [ ] Düşük görsel kalite/örtülme durumunda ham ses veya ses tabanlı iyileştirmeye güvenli geçiş.
- [ ] Başarılı aday için iOS/Core ML port fizibilitesi; offline çalışma, gecikme ve bellek testleri.
- [ ] Model iPhone'da uygun değilse küçük model/quantization veya alternatif mimari araştır; gerekirse araştırma prototipi olarak masaüstünde bırak ve sınırlamayı açıkla.
- [ ] Saf Türkçe dudak okuma araştırmasını bağımsız tut: eşleştirilmiş EN/TR klipleri, aynı crop/fps/beam ayarı ve WER/CER karşılaştırması; sözlük eşleştirmesiyle nihai hedefi değiştirme.

### P3 — Gerçek ürün doğrulaması
- [ ] İzin alınmış gerçek sınıf/amfi oturumunda hedef mesafe testi.
- [ ] Farklı konuşmacılar, konuşma hızları ve ders terimleriyle test.
- [ ] En az 30 dakikalık sürekli kullanımda ısınma, pil, bellek, crash ve akış kopması ölçümü.
- [ ] Model yükleme süresi, p50/p95 altyazı gecikmesi, gerçek zaman faktörü kaydı.
- [ ] Offline modun gerçekten ağsız çalıştığını doğrula; model indirme gereksinimi varsa açıkla.
- [ ] Kamera/mikrofon kullanımını ve kayıt davranışını açıkça göster; izin almadan ders kaydı yapma.
- [ ] Yerel kayıtların kullanıcı tarafından silinebilmesi; veri minimizasyonu.
- [ ] Kullanılabilirlik testi ve geri bildirim; doğrulanmamış altyazıyı kesin bilgi olarak sunma.
- [ ] README, mimari diyagram, deney raporları, lisanslar ve demo dokümantasyonu.

## 6. Deney protokolü ve önerilen başarı kriterleri

Aşağıdaki sayılar ilk mühendislik hedefleridir; ölçülmüş sonuç, garanti veya akademik zorunluluk değildir. İlk baseline sonuçlarına göre kullanıcıyla birlikte revize et.

| Ölçüt | İlk hedef |
|---|---|
| Türkçe WER (sessiz/yakın) | ≤ %20 |
| Türkçe WER (arka sıra/gürültü) | ≤ %30, ayrıca ham sese karşı anlamlı iyileşme |
| AV-TSE katkısı | Aynı veri üzerinde ham sese göre en az %20 göreli WER azalması hedefi |
| Kısmi altyazı gecikmesi | p50 ≤ 2 sn |
| Kesinleşmiş altyazı gecikmesi | p95 ≤ 5 sn |
| Sürekli kullanım | 30 dk crash olmadan, termal ve pil ölçümü ile |
| Hedef takibi | Görülebilir hedefin takip oranı ve hedef değiştirme hataları raporlanmalı |

WER = (substitution + deletion + insertion) / referans kelime sayısı. CER için aynı prensibi karakterler üzerinde uygula. Türkçe normalizasyonu (büyük/küçük harf, noktalama, sayı ve ekler) önceden belirle. Kısa kliplerle genelleme yapma; farklı konuşmacıları ve ayrı test setini kullan.

Her deney için: deney ID, tarih, commit, model/sürüm, cihaz, veri kaynağı ve izin, referans metin, mesafe, ortam, fps/crop, ses seviyesi/SNR tahmini (varsa), model ayarları, ham ve işlenmiş sonuçlar, WER/CER, gecikme, hata örnekleri ve sonraki karar. Veri ayrımında aynı konuşmacı veya klibin train/test sızıntısını engelle. Gecikmeyi konuşma anından ekranda gösterime kadar ölç; yalnız model inference süresi olarak raporlama.

Karar kuralı: AV-TSE iyileştirme göstermiyorsa yanlış başarı iddiasında bulunma. Önce görüntü ve ses kalitesini, senkronizasyonu ve model uyumluluğunu kontrol et. Baseline'a göre anlamlı iyileşme yoksa alternatif dene; görsel takip ile ses iyileştirmeyi bağımsız değerlendir.

## 7. Yapay zekâ çalışma talimatları

Bu dosyayı alan yapay zekâ aşağıdaki kurallarla çalışmalıdır:

1. Ürün vizyonunu koru; yalnızca yapılması kolay diye temel amfi senaryosunu çıkarma. Teknik sınırları açık ve kanıta dayalı anlat.
2. Mevcut repo/kodu ve son deney kayıtlarını incelemeden yeni mimari dayatma, dosya yolları uydurma veya mevcut bileşenlerin durumunu kesinleştirme. Erişimin yoksa bunu söyle.
3. Önce açık kaynak çözümleri, birincil makaleleri, resmi dokümantasyonu ve lisansları araştır. Kaynak veya deney sonucu uydurma.
4. Ücretsiz ve düşük kaynak tüketimli alternatifleri öncele. MacBook Air M3 16 GB ve iPhone 15 kısıtlarını dikkate al; Colab T4 araştırma için kullanılabilir, fakat oturum kesintisine karşı kalıcı checkpoint tut.
5. Büyük ve karmaşık görevleri küçük, ölçülebilir adımlara böl. Bir seferde mümkünse tek test veya tek anlamlı değişiklik ver; gereksiz uzun teori anlatma.
6. Kod önerilerinde hangi dosyanın değişeceğini, nedenini, ekleme konumunu, çalıştırma ve doğrulama adımlarını belirt. Kullanıcının mevcut kodunu koru; geniş refactor veya veri silme gibi riskli işlemleri gerekçelendir.
7. Her özelliğin kabul kriterini ve testini belirt. Kodu yazmak veya arayüzün görünmesi tek başına tamamlanma sayılmaz.
8. Yeni araç/model önerirken Türkçe desteği, lisansı, ağırlık erişimi, gecikme, RAM, mobil uyumluluk, offline imkânı ve maliyeti kontrol et.
9. Görsel takip, saf dudak okuma, ses ayrıştırma ve ASR'yi ayrı kavramlar olarak ele al. Görsel tespitin doğruluğunu transkripsiyon başarısıyla karıştırma.
10. Kullanıcı istemeden ilgisiz özelliklerle kapsamı büyütme. Özet, slayt OCR, AirPods/Watch vb. çekirdek hedef doğrulandıktan sonraki isteğe bağlı fikirlerdir.
11. Gizlilik ve kayıt izinlerini koru; gereksiz kişisel veriyi depolama. Başarı iddiaları gerçek testlere dayanmalı.
12. Oturum sonunda kısa ilerleme özeti üret: değişen dosyalar, test/sonuç, güncellenen checklist ID veya madde, kalan engel, bir sonraki adım. Yapılmayan testleri açıkça belirt.

## 8. Bir sonraki oturum için varsayılan başlangıç

Önce repo ve mevcut uygulamanın gerçek durumunu tespit et. Aynı zamanda AV-TSE adaylarının gerçekten çalıştırılabilir olup olmadığını araştır. İlk amaç: aynı Türkçe amfi benzeri ses/video verisinde ham ses + Whisper ve iyileştirilmiş ses + Whisper karşılaştırması. Bu deney, büyük iOS entegrasyonuna başlamadan ana ürün riskini ölçer. Arayüz tarafında mevcut çalışan bileşenleri koruyarak birleşik kamera+altyazı ekranını geliştir.

### Oturum günlüğü şablonu

```text
Tarih / commit:
Görev:
Başlangıç durumu:
Değişen dosyalar:
Çalıştırılan testler:
Ölçülen sonuçlar:
Tamamlanan checklist maddeleri:
Engeller / belirsizlikler:
Sonraki tek adım:
```

### Oturum günlüğü

**Tarih / commit:** 27 Kasım 2026 / `aed8d08` (GitHub varsayılan dalındaki HEAD ile eşleşiyor)  
**Görev:** P0 checklist'inin ilk doğrulanmamış maddesi: repo, son commit, ekranlar ve bağımlılıkları inceleyip durum tablosu çıkarmak.  
**Başlangıç durumu:** Bu dokümandaki checklist maddeleri henüz doğrulanmamıştı. Yerel çalışma ağacında önceden yapılmış değişiklikler vardı.  
**Değişen dosyalar:** `docs/project/Reality_Subtitles_AI_Project_Context.md` (bu proje kopyası oluşturuldu; ilk P0 maddesi ve durum tablosu eklendi).  
**Çalıştırılan testler:** Test veya derleme çalıştırılmadı; bu adım kaynak denetimiydi.  
**Ölçülen sonuçlar:** Kod incelemesi birleşik canlı kamera+ses+altyazı hattının bulunmadığını; mevcut ses çözümlemesinin kayıt sonrasında, dudak tespitinin ayrı ekranda olduğunu doğruladı. Nicel performans ölçümü yapılmadı.  
**Tamamlanan checklist maddeleri:** P0: repo yapısı/son commit/ekranlar/bağımlılıklar incelemesi ve durum tablosu.  
**Engeller / belirsizlikler:** Kamera, Vision ve WhisperKit'in birlikte veya ayrı ayrı fiziksel iPhone 15 üzerinde çalışması bu oturumda doğrulanmadı. UI referansı hedef mockup'tır, çalışan ekran değildir.  
**Sonraki tek adım:** iPhone 15'te arka kamera önizlemesini başlatıp yeşil dudak çerçevesinin yüz hareketini izlediğini kaydetmek.

### Yapay zekâya verilecek kısa başlangıç mesajı

"Ekli Reality Subtitles proje dokümanını ve varsa UI referansını ana bağlam olarak kullan. Önce mevcut kodu ve son testleri incele. Projenin amfi arka sıra hedefini koruyarak en yüksek öncelikli doğrulanmamış görevi seç, nedenini açıkla ve adım adım benimle uygula. Mevcut çalışmaları gereksiz yere sıfırlama. Ölçmediğin sonuçları başarılı kabul etme."

### 27 Kasım 2026 · Kamera ve ses ana ekranı

HomeView artık arka kamera önizlemesini, durum göstergelerini, iki metin alanını ve kayıt kontrollerini aynı ekranda sunuyor. Kayıt durunca WhisperKit çıktısı gösteriliyor ve paylaşılabiliyor. Önceki iki özellik ekranına mod menüsünden erişiliyor.

Swift sözdizimi kontrolü ve Xcode 27.2 ile genel iOS hedefinde imzasız derleme geçti. Cihazda eşzamanlı kamera ve mikrofon, konuşma sırasında güncellenen altyazı ve referansla görsel eşleşme açık doğrulama maddeleridir. İlgili P0/P1 kutuları açık bırakıldı.

### 27 Kasım 2026 · Canlı Türkçe altyazı

Ana kamera ekranı WhisperKit AudioStreamTranscriber ile mikrofonu dinliyor ve konuşma sürerken Türkçe metni güncelliyor. Seçili Tiny veya Base modelini kullanıyor. Genel iOS hedefi için derleme yapıldı. Cihazda mikrofonla uçtan uca deneme, ilk altyazı gecikmesi ve iki modelin karşılaştırması bekleniyor. İlgili P0 maddesi açık.
