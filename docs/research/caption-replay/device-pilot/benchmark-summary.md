# Reality Subtitles — iPhone 15 baseline benchmark

11 Aralık 2026. Üç koşul, iki motor, her koşul/motor için üç tekrar.
18 ayrı geçerli oturum; her koşul içinde aynı PCM, cihaz, OS ve örnekleme
hızı. Referans uzun kayıt için kullanıcı beyanıyla doğrulandı, kısa
kayıt için yoktur.

## Medyanlar

| Koşul | Motor | WER | CER | İlk sonuç (s) | İlk final (s) | Ses sonu final gecikmesi (ms) |
|---|---|---:|---:|---:|---:|---:|
| Kısa | Apple | — | — | 1.017 | 8.041 | 121.447 |
| Kısa | Whisper Small | — | — | 3.094 | 6.962 | 1440.867 |
| Uzun | Apple | %5.26 | %2.25 | 1.005 | 2.836 | 210.759 |
| Uzun | Whisper Small | %2.63 | %0.37 | 5.426 | 32.937 | 17357.206 |
| 10 dB yapay gürültü | Apple | %13.16 | %5.24 | 1.011 | 2.838 | 258.197 |
| 10 dB yapay gürültü | Whisper Small | %50.00 | %19.85 | 3.576 | 20.117 | 11036.991 |

0 reddedilen blok. Apple ilk sonuç medyanı her koşulda yaklaşık 1 s.
Whisper uzun temiz kayıtta daha düşük WER/CER, fakat yüksek gecikme;
yapay gürültüde hem hata hem gecikme açısından Apple gerisinde.
Apple ham partial, Whisper stabilize partial; ekranda görülen metin
gecikmesi aynı metrik değildir. İlk final farklı ses aralıklarını temsil
eder. Ses sonu gecikmesi nominal PCM üzerinden hesaplanan tahmindir.
Model hazırlık süresi hariçtir. Tek konuşmacı ve kayıt, tekrarlar
bağımsız konuşmacılar değildir. Gürültü yapay broadband; gerçek ortam
genellemesi yapılamaz. Enerji/batarya kıyası yapılmadı.

## Mimari karar önerisi

Apple Speech canlı altyazı için öncelikli aday, Whisper için offline
fallback ve doğruluk/gecikme iyileştirme deneyleri. Üretim kodu bu benchmark
aşamasında değiştirilmedi. Önce Whisper büyüyen pencere / segment
kesinleştirme ve sunum kuyruğunun ayrı ölçümlerini kullanarak sınırları
tasarla; sonra aynı sabit girdilerde regression / A-B ölçümü yap.
Gerçek gürültülü kayıtlar ve farklı konuşmacılarla doğrula.
