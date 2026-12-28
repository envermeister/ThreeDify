# ThreeDify

[English](README.md) · Türkçe

Sıradan 2D videoları oynatırken gerçek zamanlı olarak 3D'ye çeviren, zaten 3D
olan filmleri de olduğu gibi oynatan oynatıcı.
Pasif (polarize) ve aktif 3D ekranlarla, kırmızı-camgöbeği gözlükle ise her
ekranda çalışır. Paketler [sürümler sayfasında](https://github.com/envermeister/ThreeDify/releases/latest).

![Tanıtım](docs/images/walkthrough.gif)

## Ekranı bağlama

Uygulamadaki **Set up and test 3D screen** sayfası, düzenin doğru olduğunu
gözlükle doğrulatır: sol göz yalnızca LEFT, sağ göz yalnızca RIGHT yazısını görmeli.

| Bağlantı | Düzen | TV ayarı |
| --- | --- | --- |
| Bilgisayar → pasif TV/monitör (HDMI) | Row interleaved | 3D kapalı, gerçek çözünürlük, Just Scan / 1:1, giriş türü PC |
| Bilgisayar → pasif TV (HDMI) | Top and bottom | 3D menüsünden Top & Bottom |
| iPhone → TV (AirPlay veya adaptör) | Side by side | 3D menüsünden Side by Side |
| iPad → TV (AirPlay veya adaptör) | Top and bottom | 3D menüsünden Top & Bottom |
| Bilgisayar → aktif 3D TV ya da 3D projektör (HDMI) | Top and bottom veya Side by side | 3D menüsünden aynı mod; ekranın kendi aktif gözlüğü |
| Bilgisayar → hızlı 120 Hz ekran + Open3DOLED | Active shutter | Aşağıdaki bölüme bak |
| 3D olmayan herhangi bir ekran | Anaglyph | Kırmızı-camgöbeği gözlük |

Polarize gözlük, pasif 3D paneli olmayan ekranlarda çalışmaz.

## Aktif gözlük (Active shutter)

Ekran her yenilemede sırayla sol ve sağ gözü gösterir, gözlük diğer gözü karartır.
Üç şey gerekir:

1. **Hızlı bir ekran.** En az 100 Hz çalışmalı ve pikselleri bir yenileme içinde
   (120 Hz'de 8,3 ms) tamamen değişmeli. Yavaşsa ayarlar sayfasındaki **Screen
   speed test** bunu ağır çekim telefon kamerasıyla gösterir.
2. **[Open3DOLED](https://github.com/open3doled/open-3d-oled) vericisi**, yazılımı 21
   ya da daha yeni.
3. **Vericinin desteklediği bir gözlük:** Panasonic, Sony, Sharp, Samsung (2007),
   NVIDIA 3D Vision, XpanD ya da DLP-Link.

Verici USB ile takılınca uygulama onu kendiliğinden bulur; ayrı bir program gerekmez.
Ayarlar sayfasında gözlük seçilir ve test kartına bakılarak iki süre ayarlanır:

| Ayar | Ne yapar |
| --- | --- |
| Sync: Screen sensor | Vericinin sensörü sol üst köşedeki işaretleri okur. Zamanlama ekranla hep uyuşur. İşaretlerin sensöre uyması için ekranın boyutu seçilir. |
| Sync: USB, no sensor | Göz sırası USB'den gider; sensör ve işaretler gerekmez. Görüntünün ekrana ulaşma süresi bilinmediği için gecikme gözle ayarlanır. |
| Shutter delay | Camın ne kadar geç açılacağı |
| Open time | Camın ne kadar açık kalacağı; kısaldıkça hayalet azalır, görüntü kararır |

Sayfa sensörün işaretleri görüp görmediğini, gözlüğün eşitlenip eşitlenmediğini ve
ekranın yavaş kaldığını canlı gösterir. Ayarlar sayfadan çıkarken vericiye yazılır.
Sensörle çalışan bir verici sonra TV'nin USB girişinden beslenebilir. Linux'ta
kullanıcının `dialout` grubunda olması gerekir.

MacBook Pro'nun MiniLED ekranı bu iş için çok yavaştır: M3 14 inç için ölçülen gri
geçişi 69 ms'dir. Düşük Güç Modu ekranı 60 Hz'e indirir; o zaman yalnızca sol göz
gösterilir.

## 3D dosyalar

Düzen kendiliğinden bulunur; yanlışsa oynatıcıdaki 3D panelinde **Source
video** bölümünden seçilir ve o video için hatırlanır.

| İçerik | Nasıl tanınır |
| --- | --- |
| Yan yana (SBS), alt alta (TAB/OU), yarım ya da tam | Dosya adı, dosyadaki 3D etiketi ya da görüntünün iki yarısının karşılaştırılması |
| Blu-ray 3D (MVC): `.mkv`, `.mk3d`, `.ssif`, `.m2ts` | Dosyanın başındaki ikinci göz akışı |
| HDMI "frame packing" (1920x2205, 1280x1470) | Kare boyutu |
| Satır aralıklı | Yalnızca dosyadaki 3D etiketi; yoksa elle seçilir |

3D bir video seçili ekran düzenine çevrilir: yan yana bir dosya satır aralıklı ya
da alt alta izlenebilir. **2D** seçilirse yalnızca sol göz gösterilir. Derinlik
ters görünüyorsa **Right eye comes first in the video** açılır.

Blu-ray 3D klasöründe `BDMV/STREAM/SSIF/00001.ssif` ya da aynı numaralı
`BDMV/STREAM/00001.m2ts` açılır. ISO dosyası önce sisteme bağlanmalıdır
(macOS'ta çift tıkla).

Desteklenmeyenler:

- Şifreli (AACS) diskler
- MVC'nin internet adresinden oynatılması ve Windows'ta MVC; ikisinde de sol göz
  2D video gibi oynar ve 3D'ye çevrilir
- Apple uzamsal videoları (MV-HEVC); bunlar da 2D video gibi oynar
- Filmi birden çok parçaya bölen diskler; parçalar tek tek açılabilir

## Klavye

| Tuş | İşlev |
| --- | --- |
| Boşluk | Oynat / duraklat |
| ← → | 10 saniye geri / ileri |
| ↑ ↓ | Ses |
| F | Tam ekran |
| M | Ekran düzenini değiştir |
| - + | 3D gücü |
| S | Sağ ve sol gözü değiştir |
| D | Derinlik haritasını göster |
| Esc | Paneli kapat, tam ekrandan çık, geri dön |

## Nasıl çalışır

1. `media_kit` (libmpv) videoyu çözer; `StereoPipeline` her kareyi GPU'da yakalar.
2. Kare 160 piksele küçültülür ve ayrı bir isolate'te `HeuristicDepthEstimator`
   zemin düzlemi, hareket, netlik, ten rengi ve gökyüzü ipuçlarından derinlik çıkarır.
3. `depth_refine.frag` derinliği videodaki nesne kenarlarına oturtarak büyütür.
4. `stereo.frag` her göz için görüntüyü kaydırır ve seçili düzende ekrana yazar.

Derinlik ile kare tam eşleşsin diye görüntü 50 ms geciktirilir, ses de aynı
süre ertelenir. Yeni bir derinlik yöntemi (örneğin AI modeli) `DepthSource`
arayüzünü uygulayarak eklenir.

Aktif gözlükte hangi gözün gösterileceğini `EyeClock` seçer. Çizilen kareleri değil
ekran yenilemelerini saydığı için atlanan bir kare gözleri yer değiştirmez.

`Emitter` vericiyle USB seri port üzerinden metin komutlarıyla konuşur. Portu
`native/src/serial_port.c` açar. Open3DOLED CC BY-NC-SA lisanslıdır; bu projede onun
kodu ya da yazılımı yoktur, yalnızca iletişim biçimi yeniden yazılmıştır. Vericinin
yazılımı uygulamadan güncellenemez.

### Hazır 3D videolar

`SourceDetector` sırayla dosya adına (`file_name_layout.dart`), mpv'nin okuduğu
3D etiketine ve `LayoutClassifier` ile görüntüye bakar. Derinlik hesaplanmaz;
`stereo.frag` iki gözü dosyadan okur.

FFmpeg MVC'nin ikinci gözünü çözemez. Bunun için `native/` klasöründeki C katmanı
kullanılır:

1. `demux_matroska.c` ve `demux_transport_stream.c` iki gözün paketlerini okur.
2. [edge264-mvc](https://github.com/jens-duttke/edge264-mvc) ikisini birlikte çözer.
3. `mvc_stream.c` kareleri üst üste koyup sıkıştırılmamış H.264 (I_PCM) taşıyan
   sanal bir Matroska dosyası olarak `mvc3d://` adresinden mpv'ye verir. Her kare
   aynı boyuttadır; sarınca yalnızca istenen kareler çözülür.

mpv asıl dosyadan ses ve altyazıyı, sanal dosyadan görüntüyü alır. C kodu
`hook/build.dart` ile uygulamayla birlikte derlenir. Çözücü MSVC ile derlenemediği
için Windows'ta atlanır.

## Geliştirme

```sh
flutter run -d macos
flutter test
flutter test integration_test -d macos --dart-define=VIDEO=/yol/video.mp4
native/test/check.sh
python3 tool/make_icons.py
flutter build macos --release
```

Entegrasyon testi gerçek GPU'da satır düzenini, akıcılığı ve bellek kullanımını
denetler. `--dart-define=OUTPUT=/klasör` eklenirse ekran görüntülerini kaydeder.
`--dart-define=MVC=/yol/film.mkv` ve `--dart-define=SBS=/yol/film.mkv` hazır 3D
dosyaların tanınmasını, akıcılığını ve sarmayı da sınar.
`--dart-define=EMITTER=/dev/cu.usbmodem...` takılı bir vericiyi sınar.

`native/test/check.sh` uygulamadan bağımsızdır: ffmpeg ile bir MVC filmi üretir ve
iki gözü kaynak karelerle bayt bayt karşılaştırır.

`smoke_test.dart` hız ölçmez, uygulamanın çalıştığını denetler. GitHub'daki **Smoke
test** akışı onu Windows, Linux, macOS, iOS simülatörü ve Android öykünücüsünde koşar.

README görselleri `tool/make_walkthrough.sh /yol/video.mp4` ile uygulamanın kendisinden
üretilir.

### Sürüm çıkarma

1. `pubspec.yaml` içindeki sürümü yükselt, notları `docs/releases/vX.Y.Z.md` dosyasına yaz.
2. `git tag vX.Y.Z && git push origin main vX.Y.Z`

**Release** akışı bütün paketleri derleyip yayınlar. Android imzası
`ANDROID_KEYSTORE_BASE64` ve `ANDROID_KEYSTORE_PASSWORD` sırlarından gelir. Yerelde
aynı anahtar `android/key.properties` ile kullanılır; dosya yoksa paket hata ayıklama
anahtarıyla imzalanır.

Uygulama simgeleri `threedify-logo.png` dosyasından `tool/make_icons.py` ile
üretilir. Uygulamanın dili İngilizcedir.

macOS sürümünde App Sandbox kapalıdır: son izlenenleri yeniden açabilmek ve
videonun yanındaki altyazıyı bulabilmek için gerekir. Mac App Store'da yayınlamak
istenirse sandbox açılmalı ve dosya erişimi security-scoped bookmark'lara taşınmalıdır.

## Lisans

[MIT](LICENSE). Kullanılan diğer bileşenler [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)
dosyasındadır. Görsellerdeki film: *Big Buck Bunny*, © 2008 Blender Foundation, CC BY 3.0.
