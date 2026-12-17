# Reality Subtitles

Türkçe konuşmaları iPhone ekranında altyazı olarak gösteren SwiftUI uygulaması. Kullanıcı arka kamerayı açabilir veya koyu zemin üzerinde yalnızca metni izleyebilir. Görüntü, tanıma motoruna gönderilmez. Önceki Duy Beni prototipindeki dudak hareketi ve dosya transkripsiyonu ekranları güncel ana akışta yer almaz.

## Çalıştırma

1. Xcode 27 ve iOS 27 veya daha yeni sürüm yüklü bir iPhone kullanın. Xcode ile `ios/RealitySubtitles.xcodeproj` dosyasını açın. Swift Package Manager bağımlılıklarının yüklenmesini bekleyin.
2. RealitySubtitles hedefinde Signing & Capabilities bölümünden kendi takımınızı seçin. Gerekirse benzersiz bir bundle identifier kullanın. Telefonu seçip Run komutunu çalıştırın.
3. İlk açılışta mikrofon izni verin. Kamera isteğe bağlıdır. Dil ve model dosyalarının ilk kurulumu için internet gerekebilir.
4. Başlat’a dokunun. Kamera açıksa Canlı altyazı’yı seçin. Konuşurken ekrana dokunarak gizlenen kontrolleri açın. Görünüm ile Natural Flow veya Rolling Text seçin. Durdur’dan sonra Geçmiş’i inceleyin. Yeni oturum bir öncekinin geçmişini temizler.
5. Kamera açıkken iki parmağınızı açarak yakınlaştırın, birbirine yaklaştırarak uzaklaştırın. Kamera 1× ile açılır. Ultra geniş açılı sistemi destekleyen cihazlarda 1× altına inebilirsiniz. Üst sınır cihazın izin verdiği ölçüde 5× olur.

## Video ve transkript

Canlı altyazı seçeneği video dosyası oluşturmaz. Kamera açıkken Başlat → Video kaydı seçeneğine dokunduğunuzda uygulama kamera görüntüsünü ve mikrofonu geçici bir dosyaya kaydeder. Durdur’a dokunun. Son konuşmalar ekranında Videoyu kaydet veya paylaş ile Fotoğraflar veya Dosyalar’a aktarın. Kamera kapanırsa video oturumu sona erer.

Dışa aktarılan dikey video 720 × 1280 pikseldir. H.264 ve AAC ile MP4 kullanılır. AAC bulunmadığında ses PCM olarak MOV kapsayıcısına yazılır. Görünen metin videonun altına işlenir. Geçici tahminler sonradan değişebilir. Yüz çerçevesi, uygulama düğmeleri ve kilit kaydedilmez.

Geçmiş → Metni veya altyazıyı kaydet menüsünden Transkript (.txt) veya Zaman kodlu altyazı (.srt) seçin. Durdurduktan sonra aynı menüyü sol üstteki indirme düğmesiyle açabilirsiniz. İki biçim de UTF-8 kullanır ve ekranda gösterilen son 300 parçanın ötesindeki kesinleşmiş metni içerir. TXT, kalan taslağı ayrıca işaretler. Yeni oturum veya uygulamanın yeniden başlatılması geçici içeriği temizler. Kalıcı kopyanızı önce dışa aktarın.

SRT, oturumun başından itibaren Apple Speech veya Whisper tarafından verilen ses aralıklarını kullanır. Uzun bölümlerde ara zamanlar metin uzunluğuna göre yaklaşık hesaplanır. SRT, ses kaynağındaki kişileri etiketlemez. Videonun kendi görüntüsüne zaten altyazı işlenir. Aynı videoda SRT dosyasını da açarsanız iki altyazı görünebilir.

## Akıllı konuşmacı takibi

Kamera ve mikrofon açıkken tek yüz algılanırsa altyazı onu izler. Birden fazla yüz varsa uygulama ses etkinliği sırasında son 0,7 saniyedeki dudak hareketlerini karşılaştırır. Ses yönü açıkken geçerli bir stereo ölçümü varsa yalnızca o taraftaki yüzleri değerlendirir. Tek bir aday en az 0,24 saniye öne çıktığında dalga simgesi belirir. Belirsizlik 0,45 saniyeyi aşarsa altyazı alta döner.

Bir yüze dokunarak otomatik seçimi geçersiz kılabilirsiniz. Aynı yüze veya kilide dokunarak otomatik takibe dönün. Görünüm → Akıllı konuşmacı takibi seçeneğini kapatarak altyazıyı sabitleyebilirsiniz. Turkuaz çerçeve dudak hareketini gösterir. Hareket konuşmayı kanıtlamaz. Mikrofon ortamdaki sesleri birlikte işler.

FocusAnalyzer saniyede en fazla sekiz karede Vision yüz işaretlerini inceler. LipMotion ağız açıklığının değişimini ölçer. SpeakerFocus kutuların kesişim oranıyla ardışık kareleri eşler. Kişi kimliği belirlenmez. Örtüşen yüzlerde ve hızlı hareketlerde takip şaşabilir. Yüz kaybolduğunda altyazı alta döner. Yüz yaklaşık 0,45 saniye içinde yeniden eşleşmezse kilit bırakılır.

## Deneysel ses yönü

Görünüm → Ses yönü ayarını açıp yeni bir oturum başlatın. Telefon dikey durumdayken arka dahili stereo mikrofon kullanılabiliyorsa iki kanalın ortalama kare gücü karşılaştırılır. Güç farkı yaklaşık 3 dB ve üzerindeyse, güçlü kanal −48 dBFS düzeyini geçiyorsa ve fark en az 180 ms sürüyorsa baskın tarafta küçük bir ok görünür. Son geçerli ölçümden 350 ms sonra tahmin geçersiz olur. Arayüz 250 ms aralıkla güncellenir. Bu eşikler başlangıç değerleridir.

Sesler birleştirilip 16 kHz mono olarak mevcut altyazı ve video hattına verilir. Stereo giriş başlatılamazsa normal yakalama kullanılır. Oturum sırasında Görünüm ekranından stereo durumunu kontrol edin. Ok, kesin açı veya konuşmacı kimliği vermez. Yansıma, telefonun tutulma şekli ve eşzamanlı sesler sonucu etkileyebilir.

## Ses ve metin akışı

- FirstExperience ve HomeView izinleri, hazırlığı ve oturumu yönetir.
- LiveCaptions, 16 kHz mono örnekleri alır. Ana motor Apple Speech'tir (Türkçe DictationTranscriber ve SpeechAnalyzer). Apple hazırsa WhisperKit yüklenmez. Türkçe desteği yoksa, hazırlık başarısız olursa veya Apple kayıt öncesinde başlatılamazsa WhisperKit devreye girer. Varsayılan yedek Small modelidir. Yedek motor kullanıldıktan sonra yeni oturumda önce Apple yeniden kontrol edilir. Aktif Apple oturumu kesilirse kullanıcı yeniden başlatır.
- Apple Speech yeni ses etkinliğinden sonra yaklaşık üç saniye boyunca sonuç zamanını ilerletmezse uygulama, mikrofonu kapatmadan işlenmiş sesin kesinleştirilmesini ister. Bu süre altyazı için bir teslim garantisi değildir. Yeni ses etkinliği yoksa aynı istek tekrarlanmaz. Zaman bilgisi eksik ilk metin taslak olarak gösterilebilir ve SRT’ye eklenmez.
- AppleLiveSpeech zaman aralıklarını, CaptionStabilizer Whisper hipotezlerini işler. LiveCaptionFlow ekran genişliğine ve yazı boyutuna göre son iki satırı gösterir. Apple geçici sonuçlarında ilk kelime hemen görünür. Sonraki kelimelerde devamı gelmezse bekleme süresi Natural Flow modunda en fazla 340 ms, Rolling Text modunda 70 ms’dir. Kesinleşen sonuçlar beklemeden işlenir. Hızlı konuşmada eski satırlar ekrandan çıkabilir. CaptionPresentation eski kuyruk davranışını karşılaştırma testleri için korur. ConversationHistory aynı oturumun son 300 kesinleşmiş parçasını tutar.
- Kamera, önizleme ve isteğe bağlı görsel takip sağlar. Görüntüden kelime tahmini yapılmaz. Deneysel başlangıç filtreleri varsayılan canlı akışta kapalıdır.

## Deneyleri denetleme

Depo kökünde Python 3 ile `sh tools/verify_submission.sh` çalıştırın. Komut araç testlerini çalıştırır, ses dosyalarını doğrular ve kayıtlı iPhone çıktılarından karşılaştırmayı yeniden hesaplar. Yeni konuşma tanıma çalıştırmaz. Cihaz testleri için Xcode’da Product → Test kullanın. Özel ses kayıtları pakette yoktur. İlgili isteğe bağlı testler veri yokken atlanabilir.

[Veri ve lisanslar](docs/research/caption-replay/corpus-v1/README.md) · [Cihaz ölçümleri](docs/research/caption-replay/corpus-v1/development-device/README.md) · [Başlangıç deneyi](docs/research/caption-replay/corpus-v1/onset-robustness/README.md)

iPhone 15 üzerinde altı geliştirme kaydında Apple ve Whisper Small için WER sırasıyla %21,13 ve %21,83 oldu. Tahmini ses sonu gecikmeleri 201 ve 4768 ms idi. Ekrana yansıma süresi ayrıca ölçülmedi. Yapay sessizlikte Apple hatalı “Evet” üretebildi. Altı ayrılmış kayıt bu karşılaştırmaya katılmadı. Bu pilot, günlük ortamlardaki başarı oranını göstermez.

## Önceki çalışmalar

[Haftalık raporlar](docs/progress/) · [Görsel konuşma araştırması](docs/research/lip-reading-model-comparison.md) · [Web prototipi](demo/index.html)
