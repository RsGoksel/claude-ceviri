# Claude Çeviri

Mac'te herhangi bir uygulamada metni seç, **⌃⌘O**'ya bas: İngilizcesi seçimin yerine yazılır.

Çeviriyi, bilgisayarında giriş yapılmış Claude Code üzerinden **Claude aboneliğin** yapar. API anahtarı gerekmez. Bir çeviri yaklaşık 1 saniye sürer.

- Yazım hatalarını, eksik harfleri ve ş/ğ/ı olmadan yazılmış Türkçeyi anlar, hatayı İngilizceye taşımaz.
- Samimi dili samimi, resmi dili resmi bırakır. Koda, linklere, dosya yollarına ve biçime dokunmaz.
- Seçilen metin zaten İngilizceyse yazım ve dilbilgisi hatalarını düzeltir.
- Çeviriyi panoya da kopyalar ve ekranın altında kısa bir balonda gösterir.

## Gerekenler

- macOS 15 veya üstü
- Swift derleyicisi: `xcode-select --install`
- [Claude Code](https://claude.com/claude-code) ve bir Claude aboneliği. Giriş için: `claude auth login`

## Kurulum

```bash
gh repo clone RsGoksel/claude-ceviri ~/claude-ceviri
cd ~/claude-ceviri
./build.sh
```

Repo private olduğu için önce `gh auth login` ile GitHub'a giriş yapmış olman gerekir.

Betik uygulamayı derler, `~/Applications/Claude Çeviri.app` olarak kurar, başlatır ve Mac her açıldığında çalışacak şekilde ayarlar.

**Son adım, izin:** Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik → **Claude Çeviri**'yi aç. Uygulama seçili metni kopyalamak ve çeviriyi yapıştırmak için bu izne ihtiyaç duyar. Listede yoksa **+** düğmesine bas, ⌘⇧G ile `~/Applications/Claude Çeviri.app` yolunu seç.

⌃⌘O'yu Raycast gibi başka bir uygulama kullanıyorsa oradan kaldır, yoksa ikisi birden çalışabilir.

## Kullanım

1. Metni seç, ⌃⌘O'ya bas ve tuşları bırak.
2. "Çevriliyor…" balonu çıkar, ardından çeviri seçimin yerine yazılır.

Çeviri panoda da kalır. Web sayfası veya PDF gibi yazılamayan bir yerdeysen ⌘V ile istediğin yere yapıştır. Panodaki eski içerik silinir.

Çeviri bitmeden başka uygulamaya geçersen yapıştırma yapılmaz, sonuç yalnızca balonda ve panoda olur.

## Ayarlar

Menü çubuğundaki çeviri simgesinden prompt'u düzenleyebilir ve yapıştırmayı kapatabilirsin. Dosyalar `~/.config/claude-ceviri/` klasöründedir:

| Dosya | İçerik |
|---|---|
| `prompt.md` | Çeviri talimatı. Kaydedince geçerli olur, yeniden derleme gerekmez. |
| `config.json` | `model` (`sonnet`, `haiku`, `opus`), `effort` (`low`, `medium`, `high`), `mode` (`replace`: seçimin yerine yaz, `panel`: yalnızca göster ve kopyala) |

`build.sh` var olan prompt ve ayarların üstüne yazmaz. Repodaki prompt'a dönmek için:

```bash
cp prompt.default.md ~/.config/claude-ceviri/prompt.md
```

Kısayolu değiştirmek için `main.swift` içindeki `RegisterEventHotKey` satırını düzenleyip `./build.sh` çalıştır.

## Güncelleme

```bash
cd ~/claude-ceviri && git pull && ./build.sh
```

Her derlemeden sonra Erişilebilirlik iznini yeniden açman gerekir. Uygulama geliştirici sertifikasıyla imzalı olmadığı için macOS her derlemeyi yeni bir uygulama sayar.

## Sorun giderme

| Belirti | Çözüm |
|---|---|
| ⌃⌘O hiçbir şey yapmıyor | Menü çubuğunda simge var mı bak. Yoksa: `launchctl kickstart -k gui/$(id -u)/com.rsgoksel.claude-ceviri` |
| "Erişilebilirlik'te Claude Çeviri'yi aç" | İzni ver. Açık görünüyorsa kapatıp yeniden aç. |
| "Önce çevrilecek metni seç" | Seçim yok veya uygulama ⌘C ile kopyalamaya izin vermiyor. |
| "Çevrilemedi: …" | Çoğunlukla Claude girişinin süresi dolmuştur: `claude auth login` |

Uygulamayı ve kısayolu karıştırmadan yalnızca çeviriyi denemek için:

```bash
echo "yarn toplntı var" | ./build/ClaudeCeviri --translate
```

## Kaldırma

```bash
launchctl bootout gui/$(id -u)/com.rsgoksel.claude-ceviri
rm ~/Library/LaunchAgents/com.rsgoksel.claude-ceviri.plist
rm -r ~/Applications/"Claude Çeviri.app" ~/.config/claude-ceviri
```

## Nasıl çalışır

Tek dosyalık bir Swift uygulaması (`main.swift`). Arkada her zaman hazır bekleyen bir `claude -p` süreci tutar; bu, kısa bir metinde süreyi yaklaşık 1,3 saniyeden 0,75 saniyeye indirir. Her çeviri bu süreci kullanıp kapatır, yerine hemen yenisi açılır. Böylece metinler birbirine karışmaz. Süreç araçlar, MCP sunucuları ve kullanıcı ayarları kapalı olarak çalışır; oturum diske kaydedilmez.

Seçilen metin çeviri için Anthropic'e gönderilir. Uygulama ve bekleyen süreç birlikte yaklaşık 145 MB bellek kullanır.
