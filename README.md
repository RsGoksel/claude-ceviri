# Claude Çeviri

Mac'te herhangi bir uygulamada metni seç, kısayola bas: Claude metni işler, sonucu üzerine yazar ya da popup'ta gösterir.

| İşlev | Varsayılan kısayol | Ne yapar |
|---|---|---|
| Çeviri | ⌃⌘O | Metnin dilini anlar: Türkçeyi İngilizceye, İngilizceyi Türkçeye çevirir. Yazım hatalarını ve ş/ğ/ı olmadan yazılmış Türkçeyi anlar. |
| Proof | ⌃⌘P | Metni kendi dilinde düzeltir: yazım, dilbilgisi, noktalama, bozuk cümleler. Doğru cümlelere, atıflara, denklemlere ve LaTeX komutlarına dokunmaz. |

Her işlevin kısayolunu, prompt'unu, modelini ve sonucun nasıl verileceğini değiştirebilir, kendi işlevlerini ekleyebilirsin.

İşi, bilgisayarında giriş yapılmış Claude Code üzerinden **senin Claude aboneliğin** yapar. API anahtarı gerekmez. Kısa bir metin yaklaşık 1 saniye sürer.

## Gerekenler

- macOS 15 veya üstü
- Swift derleyicisi: `xcode-select --install`
- [Claude Code](https://claude.com/claude-code) ve bir Claude aboneliği. Giriş için: `claude auth login`

## Kurulum

```bash
git clone https://github.com/RsGoksel/claude-ceviri.git ~/claude-ceviri
cd ~/claude-ceviri
./build.sh
```

Zip olarak aldıysan aç, Terminal'e `bash` ve bir boşluk yaz, `build.sh` dosyasını Terminal'e sürükleyip Enter'a bas.

Betik uygulamayı derler, `~/Applications/Claude Çeviri.app` olarak kurar, başlatır ve Mac her açıldığında çalışacak şekilde ayarlar.

**Son adım, izin:** Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik → **Claude Çeviri**'yi aç. Uygulama seçili metni kopyalamak ve çeviriyi yapıştırmak için bu izne ihtiyaç duyar. Listede yoksa **+** düğmesine bas, ⌘⇧G ile `~/Applications/Claude Çeviri.app` yolunu seç.

⌃⌘O veya ⌃⌘P'yi Raycast gibi başka bir uygulama kullanıyorsa oradan kaldır ya da Ayarlar'dan başka bir kısayol seç, yoksa ikisi birden çalışabilir.

## Kullanım

1. Metni seç, kısayola bas ve tuşları bırak. Menü çubuğundaki çeviri simgesinden de çalıştırabilirsin.
2. Sonuç, işlevin ayarına göre metnin üzerine yazılır ya da imlecin yanında popup'ta açılır. Popup Esc ile veya dışarı tıklayınca kapanır.

Sonuç her durumda panoda da kalır ve panodaki eski içeriğin yerini alır. Web sayfası veya PDF gibi yazılamayan bir yerdeysen ⌘V ile istediğin yere yapıştır.

Sonuç gelmeden başka uygulamaya geçersen üzerine yazılmaz, popup'ta gösterilir.

## Ayarlar

Menü çubuğundaki çeviri simgesi → **Ayarlar…**

| Ayar | Açıklama |
|---|---|
| Kısayol | Düğmeye tıkla, yeni tuşlara bas. Vazgeçmek için Esc. |
| Sonuç | *Metnin üzerine yaz* veya *Popup'ta göster* |
| Bitince bildirim göster | Üzerine yazdıktan sonra ekranın altında sonucu gösteren balon. Başlangıçta kapalıdır. |
| Model | Sonnet hızlı ve çoğu iş için yeterli. Opus ve Fable abonelik limitini daha çok kullanır. |
| Reasoning | Claude'un yanıttan önce ne kadar düşüneceği: Düşük, Orta, Yüksek, Çok yüksek, En yüksek. Çeviri ve proof için Düşük genellikle yeterlidir. Yüksek düzeyler daha yavaştır ve limiti daha çok kullanır. |
| Prompt | Seçili metne ne yapılacağı. Türkçe de yazılabilir, hemen geçerli olur. *Varsayılana dön* hazır prompt'u geri getirir. |

Yeni işlev eklemek için sol alttaki **+** düğmesine bas. Örnek prompt: "Bunu tek cümlede özetle".

Ayarlar `~/.config/claude-ceviri/config.json` dosyasında tutulur ve güncellemede korunur. 1.0 sürümünün ayarları ve değiştirilmiş prompt'u Çeviri işlevine aktarılır.

## Güncelleme

```bash
cd ~/claude-ceviri && git pull && ./build.sh
```

Zip kullanıyorsan yeni zip'i kurulumdaki gibi çalıştır. Ayarların korunur.

Her derlemeden sonra Erişilebilirlik iznini yeniden açman gerekir. Uygulama geliştirici sertifikasıyla imzalı olmadığı için macOS her derlemeyi yeni bir uygulama sayar.

## Sorun giderme

| Belirti | Çözüm |
|---|---|
| Kısayol hiçbir şey yapmıyor | Menü çubuğunda simge var mı bak. Yoksa: `launchctl kickstart -k gui/$(id -u)/com.rsgoksel.claude-ceviri` |
| "Erişilebilirlik'te Claude Çeviri'yi aç" | İzni ver. Açık görünüyorsa kapatıp yeniden aç. |
| "Önce bir metin seç" | Seçim yok veya uygulama ⌘C ile kopyalamaya izin vermiyor. |
| "… olmadı: …" | Çoğunlukla Claude girişinin süresi dolmuştur: `claude auth login` |

Uygulamayı ve kısayolu karıştırmadan bir işlevi denemek için adını ver:

```bash
echo "yarn toplntı var" | ./build/ClaudeCeviri --run Çeviri
```

## Kaldırma

```bash
launchctl bootout gui/$(id -u)/com.rsgoksel.claude-ceviri
rm ~/Library/LaunchAgents/com.rsgoksel.claude-ceviri.plist
rm -r ~/Applications/"Claude Çeviri.app" ~/.config/claude-ceviri
```

## Nasıl çalışır

Küçük bir Swift uygulaması (`Sources/`). Xcode gerekmez, komut satırı araçları yeter.

Arkada her zaman hazır bekleyen bir `claude -p` süreci tutar; bu, kısa bir metinde süreyi yaklaşık 1,3 saniyeden 0,75 saniyeye indirir. Her işlem bu süreci kullanıp kapatır, yerine hemen yenisi açılır. Böylece metinler birbirine karışmaz. Aynı modeli ve reasoning düzeyini kullanan işlevler tek süreci paylaşır, her farklı seçim için bir süreç daha bekler (yaklaşık 100 MB bellek). Süreç araçlar, MCP sunucuları ve kullanıcı ayarları kapalı olarak çalışır; oturum diske kaydedilmez.

Seçilen metin işlenmek üzere Anthropic'e gönderilir.
