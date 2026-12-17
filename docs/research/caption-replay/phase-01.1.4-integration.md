# Phase 01.1.4 — Ortak Benchmark Entegrasyonu

Her iki replay testi aynı 16 kHz PCM fixture'ını ve monoton replay saatini kullanır.
Motorlara özgü eski JSON ekleri korunur; ayrıca `Caption-benchmark-appleSpeech.json` ve
`Caption-benchmark-whisperKit.json` XCTest ekleri oluşturulur.

- Apple: DictationTranscriber sonuçları, final işareti ve geçerli sonuç aralığı 16 kHz örnek indekslerine dönüştürülür.
  Dönüştürücü zaman çizgisi hizalaması fiziksel cihazda henüz doğrulanmadı; gecikme tahminidir.
- WhisperKit: stabilizer tarafından yeni kesinleşen parçalar ayrı final olaylarıdır.
  Provisional, ekranda kullanılan kararlılaştırılmış taslaktır; stable öneki yeniden eklenmez.
  Taslağın kesin ses aralığı bilinmediğinden gecikmesi boş bırakılır. Decode penceresi bir sonuç aralığı değildir.
- Apple ham geçici ve final olayları; Whisper kararlılaştırılmış geçici ve final olayları ölçülür.
  Bunlar aynı sunum katmanı değildir; gecikme ve olay sayıları yorumlanırken fark korunmalıdır.
- Ortak sayıcı blok redlerini ve Whisper taşma son ekini çifte saymadan hesaplar.
- Motorların farklı kapanış davranışları raporda açıkça belirtilir.

## Doğruluk

Aynı sesin elle doğrulanmış Türkçe referansını iki rapora da verin:

```sh
python3 tools/score_caption_replay.py apple.json 'REFERANS METİN' --annotated-output apple-scored.json
python3 tools/score_caption_replay.py whisper.json 'REFERANS METİN' --annotated-output whisper-scored.json
```

Skorlayıcı ortak raporun finalizedTranscript alanından Türkçe normalizasyonlu WER/CER hesaplar;
orijinal raporu değiştirmeden yeni JSON'a accuracy alanını ekler. Eski Whisper raporları desteklenir.
Referans olmadan doğruluk skoru üretilmez. Sentetik örnek gerçek cihaz ölçümü değildir.

## Doğrulama (10 Aralık 2026)

- macOS bağımsız XCTest: 9 benchmark + 3 replay input testi başarılı.
- Python: 3 skorlayıcı regresyon testi başarılı.
- iOS 27 hedefi: önceden derlenmiş modüllerle kaynak tip denetimi başarılı.
- Tam Xcode derleme: paket çözümleme, GitHub DNS erişimi olmadığı için başarısız.
- Simülatör: CoreSimulatorService erişimi kapalı.
- Fiziksel cihaz: CoreDeviceService başlatma zaman aşımı. Motor replay'leri bu aşamada çalıştırılamadı.

## Fiziksel cihazda kalan deney

iPhone 15 üzerinde aynı speech.wav ve aynı referansı kullanın. Her iki replay XCTest'ini
mümkünse üçer kez sırayla çalıştırın; XCTest eklerini ve cihaz/OS/model bilgilerini saklayın.
İlk geçici, ilk final, ilk sonuç, final ses sonu gecikmesi ve WER/CER'yi karşılaştırın.
Reddedilen bloklar, negatif gecikmeler ve eksik ses aralıklarını ayrıca belirtin.
Gerçek ölçüm olmadan motor üstünlüğü veya canlı performans sonucu çıkarılmaz.
