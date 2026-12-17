# iPhone 15 pilot — 10 Aralık 2026

Apple Speech replay testi Xcode üzerinden fiziksel cihazda başarıyla çalıştırıldı.
Ortak JSON: apple-1.json (XCTest eki, orijinal).
Cihaz: iPhone15,4; 16 kHz, 156866 örnek, 9.804125 s (sessizlik dahil).
İlk kısmi: 1.039637458 s, ilk final: 8.041447458 s.
Final ses sonu tahmini gecikmesi: 121.447458 ms.
14 boş olmayan partial, 1 final, 0 reddedilen blok; negatif gecikme yok.
XCTest toplam süresi: 10.263 s (altyazı gecikmesi değildir).

WhisperKit ilk testinde replay klasöründe Small modeli olmadığı için test atlandı.
Test, normal uygulama önbelleğini kullanacak ve gerekirse modeli ölçümden önce
hazırlayacak şekilde değiştirildi. Tekrar çalıştırıldı.
Referans metin henüz doğrulanmadı; WER/CER hesaplanmadı.

WhisperKit ikinci deneme model hazırlığında ağda takıldı ve iptal edildi.
Mac simülatör konteynerinden daha önce indirilmiş Small model ve tokenizer
geçici ReplaySeed.bundle ile iPhone test paketine taşındı. Model varlıkları replay
dizinine kopyalandı; ardından geçici 467 MB kaynak paketi proje dışına taşındı.
Test geçti (46.406 s; model yüklemesi 34.53 s, bu süre replay ölçümü dışında).
Orijinal ortak JSON: whisper-1.json; motor teşhis raporu: whisper-1-engine.json.
İki raporun PCM SHA-256 değeri birebir aynı; fiziksel cihaz, OS, 16 kHz ve 156866
örnek de aynı. Apple ilk sonuç 1.039637458 s, Whisper Small 3.12295 s.
İlk final Apple 8.041447458 s ve Whisper 6.940867167 s; tahmini final ses sonu
gecikmesi sırasıyla 121.447458 ms ve 1440.867167 ms. Whisper 25600 örneği
noRecognition olarak işaretledi; reddedilen blok sayısı her iki motorda sıfırdır.
Bu sonuç tek pilot çiftidir; genel motor üstünlüğü veya WER/CER sonucu değildir.

## 11 Aralık — kısa kayıt tekrarları

Apple ve Whisper Small üçer geçerli fiziksel cihaz denemesi tamamladı; her
oturumun PCM hash'i, cihaz modeli ve OS bilgileri eşleşti. Altı bağımsız oturum
JSON'u saklandı. `short-timing-comparison.json` ortak karşılaştırma aracının
referans olmadan ürettiği rapordur (WER/CER null).

| Metrik (3 tekrar medyanı) | Apple Speech | Whisper Small |
|---|---:|---:|
| İlk sonuç (s) | 1.017 | 3.094 |
| İlk final (s) | 8.041 | 6.962 |
| Final tahmini ses sonu gecikmesi (ms) | 121.447 | 1440.867 |

Altı oturumda reddedilen blok veya negatif final gecikmesi yok.
Apple üç finalde aynı metni verdi; Whisper ilk ve üçüncü denemede aynı,
ikinci denemede ayrıca "(Korna sesi)" üretti. Referans doğrulanmadığı için
bu ifadenin yanlış olduğu söylenemez. Apple geçici olayları ham,
Whisper geçici olayları kararlılaştırılmıştır. İlk finalin daha erken olması,
ses aralığı farklı olduğundan daha düşük ses sonu gecikmesi anlamına gelmez.
Tek kısa kaydın üç tekrarı genel motor üstünlüğü iddiası değildir.

## 11 Aralık — uzun konuşma (kullanıcı kaydı)

Kullanıcı sağlanan 38 kelimelik metni aynen okuduğunu doğruladı; referans
`long-reference.txt` olarak saklandı. Orijinal M4A (48 kHz mono AAC,
25.0867 s) özel test varlığı olarak yerelde tutuldu, Git'e dahil edilmedi.
Her iki motor cihazdaki aynı AudioProcessor yükleyicisini kullandı:
16 kHz, 481386 örnek, 30.086625 s (1+4 s sessizlik dahil), PCM SHA-256
`2f3a1ba22a2f443186972cd57302fb190acff48f683225a90562a13481be98bc`.
Altı geçerli fiziksel iPhone 15 oturumu aynı OS ve PCM üzerinde tamamlandı.
`long-comparison.json` ortak karşılaştırıcı çıktısıdır.

| Metrik (3 tekrar medyanı) | Apple Speech | Whisper Small |
|---|---:|---:|
| WER | %5.26 | %2.63 |
| CER | %2.25 | %0.37 |
| İlk sonuç (s) | 1.005 | 5.426 |
| İlk final (s) | 2.836 | 32.937 |
| Final tahmini ses sonu gecikmesi (ms) | 210.759 | 17357.206 |

Apple her tekrarda referansa göre "Evet" ekledi ve "sonra" yerine "sonraki"
üretti; Whisper her tekrarda "taşıma" yerine "taşımı" üretti. Referans
kullanıcının beyanına dayanır, bağımsız dinleme yapılmadı. Apple ilk finali
"Evet" iken Whisper beş cümleyi ilk final zamanında topluca üretti;
ilk final süreleri aynı içerik sınırını ölçmez. Altı oturumda sıfır reddedilen
blok vardır. Whisper için toplam çözümlenen ses 103.9–117.9 s; gerçek
replay 30.09 s. Tüm Whisper denemelerinde finalin kapanışa kadar
beklemesi, büyüyen pencerenin tekrar çözülmesi ve toplu final üretimi gözlendi.
Sunum simülasyonunda her iki modda beş atlanan ifade raporlandı.
Bu bulgular tek konuşmacı ve tek uzun kayıt ile sınırlıdır; gürültü testi
henüz yapılmadı. Üretim kodu değiştirilmedi.

## 11 Aralık — kontrollü gürültü

Aynı long kaydına sabit seed ile 10 dB SNR'lı sıfır ortalamalı broadband
gürültü eklendi; padding sessiz kaldı. Bu fiziksel cihazda işlenen yapay
gürültü testidir, gerçek çevresel gürültü kaydı değildir. PCM hash:
`12422c6a7b5763ed38857ed9739914d28fed38a7f4f258c20121ce6850f41d51`.
16 kHz, 481386 örnek, 30.086625 s. Üçer geçerli oturum aynı cihaz/OS/PCM
ile tamamlandı. Referans long-reference.txt; sonuç noisy-comparison.json.

| Metrik (3 tekrar medyanı) | Apple Speech | Whisper Small |
|---|---:|---:|
| WER | %13.16 | %50.00 |
| CER | %5.24 | %19.85 |
| İlk sonuç (s) | 1.011 | 3.576 |
| İlk final (s) | 2.838 | 20.117 |
| Final tahmini ses sonu gecikmesi (ms) | 258.197 | 11036.991 |

WER aralığı Apple %13.16–21.05, Whisper %42.11–50.00.
Tüm denemelerde 0 reddedilen blok. Whisper 96.9–112.3 s ses çözümledi.
Gürültü üreteci deterministik / SNR / clipping kontrolleri Mac'te
bağımsız Swift çalıştırmasıyla doğrulandı; iOS hedefi derlendi.
18/18 planlanan geçerli replay tamamlandı.
