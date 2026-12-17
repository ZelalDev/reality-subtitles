# Phase 01.1.5 — Deneysel motor karşılaştırması

Durum: deney hazırlığı doğrulandı; gerçek motor ölçümü bekliyor.

## Deney protokolü

- Tek fiziksel iPhone 15, aynı OS sürümü ve aynı test derlemesi.
- Her kayıt için gerçek konuşma içeren aynı `speech.wav` ve insan tarafından doğrulanmış UTF-8 referans metni.
- Üç kayıt kategorisi: 5–10 saniye temiz konuşma, 30–60 saniye kesintisiz konuşma, 30–60 saniye arka plan gürültülü konuşma. Her kategori için farklı kayıtlar ayrı değerlendirilir.
- Her kaydı her motorla en az üç defa, motor sırasını değiştirerek çalıştır. Aynı başlangıç koşullarını koru; model hazırlığı ölçüm dışında.
- Uygulama test konteynerinde `Documents/rs-replay-v1/speech.wav` ve WhisperKit model varlıklarını hazırla. Apple Türkçe varlıklarını önceden yükle.
- Xcode'da `AppleLiveSpeechTests/testAppleTurkishStreamingReplay` ve `TurkishReplayTests/testTurkishCaptionReplay` testlerini çalıştır. Atlanan test, başarısız test veya reddedilen blok geçerli tekrar değildir.
- Her çalıştırmanın ortak JSON ekini benzersiz bir adla sakla. Her kayıt kategorisi için ayrı klasör kullan.

## Tek kayıt için karşılaştırma

```sh
python3 tools/compare_caption_benchmarks.py reference.txt apple-1.json whisper-1.json apple-2.json whisper-2.json apple-3.json whisper-3.json > comparison.json
```

PCM SHA-256 özeti Float32 little-endian bit dizisinden, baştaki ve sondaki sessizlik dahil hesaplanır. Eski raporlar okunabilir ancak hash olmadan yeni karşılaştırmaya kabul edilmez.
Aynı model cihaz türü tek başına aynı fiziksel cihazı garanti etmez; operatör bunu sağlar.

Rapor: tekrar bazında WER, CER, ilk sonuç/partial/final, geçerli final gecikme medyanı, eksik ve negatif gecikmeler; motor bazında medyan, min, max, ölçülebilen tekrar sayısı.
Gecikme medyanı tekrar bazında hesaplanır ve tekrar medyanları özetlenir; olaylar havuzlanmaz.
Gecikme tanımının sınırlamaları ve farklı kapanış politikaları nedeniyle otomatik motor seçimi yapılmaz.
Apple ham ve Whisper kararlılaştırılmış taslakları eşdeğer değildir. Görüntülenen altyazı kararlılığı bu aşamada karşılaştırılabilir olarak ölçülmedi.

## Doğrulama

- 13/13 macOS XCTest: benchmark ve replay input testleri, PCM içerik kimliği dahil.
- 7/7 Python testleri: skorlayıcı ve karşılaştırma regresyonları.
- Önceki speech.wav simülatör konteynerinde mevcut; insan tarafından doğrulanmış referans bu aşamada belirlenmedi.
- CoreDeviceService zaman aşımı; CoreSimulatorService bağlantı reddi. Gerçek cihaz deneyi ve motor sonuçları henüz yok.

### Fiziksel cihaz pilot güncellemesi

İki motorun aynı fiziksel iPhone 15 ve aynı PCM hash üzerinde birer test çalışması
başarılı oldu. Orijinal raporlar ve sınırlamalar [device-pilot](device-pilot/README.md)
altında. Uzun ve gürültülü konuşma için doğrulanmış kayıtlar ve kalan tekrarlar henüz yok.

11 Aralık: kısa kayıt altı geçerli oturumla (3+3) tamamlandı; zamanlama
karşılaştırması `device-pilot/short-timing-comparison.json` dosyasında.
Referans metni doğrulanmadığından doğruluk ölçülmedi. Uzun ve gürültülü
kayıtlar için ayrı 12 deney bekliyor.

### Uzun ve gürültülü kayıt hazırlığı

Kısa kayıt değiştirilmeden ayrı `speech-long.wav` ve `speech-noisy.wav`
girdileri eklenebilir. Her iki motor için ayrı Long ve Noisy XCTest metotları
aynı ortak fixture yükleyicisini kullanır. Dosyalar app Documents/rs-replay-v1
içinde veya test bundle kökünde bulunabilir. Eksik dosya testi atlar;
atlanan test geçerli benchmark oturumu değildir. Gerçek kesintisiz konuşma
ve doğrulanmış metin olmadan uzun kayıt doğruluk sonucu üretilmez.

11 Aralık uzun konuşma güncellemesi: kullanıcı referans metni aynen okuduğunu
doğruladı. M4A girdi ortak cihaz ses yükleyicisiyle çözüldü; Apple ve Whisper
üçer geçerli deneme tamamladı. Sonuçlar ve motor izleri
[device-pilot](device-pilot/README.md) altında. Toplam 12/18 planlanan
oturum tamamlandı, altı gürültülü kayıt denemesi bekliyor.

### Kontrollü gürültü senaryosu

Noisy XCTest artık ayrı kayda ihtiyaç duymadan aynı long M4A/PCM girdisine
`CaptionReplayNoise` ile 10 dB SNR'lı deterministik, sıfır ortalamalı
broadband yapay gürültü ekler. Gürültü yalnızca orijinal kayıt süresine
uygulanır; standart 1+4 s sessizlik değişmez. Sabit seed ve ortak
yükleyici sayesinde motorlar arası PCM hash kontrolü korunur. Gerekirse
tüm karışım tek katsayıyla attenuate edilir; clipping oluşmaz ve SNR
değişmez. Bu senaryo gerçek kafe/trafik gürültüsü değildir.

18/18 planlanan fiziksel cihaz benchmark oturumu tamamlandı.
[Baseline özeti](device-pilot/benchmark-summary.md) ve koşul bazında
karşılaştırma JSON'ları kaydedildi. Üretim motoru seçimi henüz değiştirilmedi.
