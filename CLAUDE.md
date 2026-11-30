# MaxTools — proje rehberi (Claude için)

> **Ayrıntılı teknik mimari: `docs/ARCHITECTURE.md`** — yeni oturumda işe başlamadan önce oku (sayfalar, buton id →
> fonksiyon tablosu, köprü API'si, Live update, Cables / Tiles algoritmaları, sahne veri sözleşmeleri, test ve yayın).

3ds Max 2024+ için modelleme / UV / isimlendirme / LOD-collision / kablo / kaplama araç paketi.
Kullanıcı: 3D artist, **Türkçe konuşur** (yanıtlar Türkçe). **Uygulama içi metinler İngilizce**, kod yorumları Türkçe kalır.
Bu klasör (`D:\3Ds Max Element Detach\Max Tools`) hem çalışma klasörü hem git deposu hem de kullanıcının Max'inin
yüklediği kurulumdur. Üst klasördeki (`D:\3Ds Max Element Detach\*.ms|*.cs`) dosyalar ESKİ, kullanılmıyor.

## Dosyalar
| Dosya | Görev |
|---|---|
| `MaxTools.ms` | Tüm araçlar (MAXScript) + C# arayüz köprüsü. Sürüm: `MT_Version` (metin) ve `MT_BuildNum` (sayı). |
| `MaxToolsUI.cs` | Panel arayüzü (C#, sınıf `MTForm`). Max içinde CodeDom ile derlenir. Online güncelleyici de burada. |
| `MaxToolsPacker.cs` | Şekil tabanlı (raster) UV paketleyici (sınıf `MTPacker`). Max içinde derlenir. |
| `MaxTools_Rizom.py` | RizomUV köprüsü (Max'in Python'u, RizomUVLink). UV sayfası RizomUV Bridge kartı, ARCHITECTURE §8.2. |
| `MaxTools_SideBar.ms` | Viewport soluna yapışan çubuk (cui dialog bar). İkonu `icons\MaxTools_bar_24i/m.bmp` (maske: siyah=görünür). |
| `MaxTools_Install.ms` | Kurulum: ikonları usericons'a kopyalar, `<userStartupScripts>\MaxTools_Startup.ms` yazar (macroScript `MaxTools_Open`, menü, sol çubuk). Bu klasörü fileIn eder. |
| `version.json` | Online güncelleme manifesti: version, build, notes, files (indirilecek dosyalar). |
| `README.txt` | Kullanıcı için İngilizce kurulum/güncelleme/kaldırma. |
| `dev\check.ps1` | Statik kontroller (aşağıda). Güncellemeyle dağıtılmaz. |

## Mimari
- **Arayüz tamamen C#'ta.** MAXScript'te HİÇ `dotNet.addEventHandler` olmamalı (yüzlerce MAXScript↔.NET olay bağı,
  sahne içe aktarırken bile "MAXScript Garbage Collection Error" verip işlemi geri aldırdı — bu yüzden taşındı).
- C# → MAXScript: `ManagedServices.MaxscriptSDK.ExecuteMaxscriptCommand` (reflection; MAXScript önce
  `dotNet.loadAssembly <maxroot>\ManagedServices.dll` yapar). Bulunamazsa yedek: tek `UIEvent` olayı + `MT_OnUIEvent`.
  Gönderilen komutlar: `MT_UIAction "<id>"`, `MT_UIClosed()`, `MT_ReloadAfterUpdate()`, `enableAccelerators = true/false`.
- MAXScript → C#: `Build`, `SetStartSize`, `ShowWith`, `GetInt` (sayı/segment 1..n/toggle 1-0), `GetText`,
  `SetStatus msg tip(0 bilgi,1 ok,2 uyarı,3 hata,4 çalışıyor)`, `SetProgress`, `ConfigureUpdates`, `CheckForUpdates`.
- `MAXFORM` tanımıyla `MaxCustomControls.MaxForm`'dan türer (yoksa `Form`). Kenarlıksız, kenardan boyutlandırılır
  (WM_NCHITTEST), duyarlı yerleşim: kartlar 305px, sığdığı kadar sütun; dar pencerede menü ikonlara küçülür.
- **Bölümler:** sayfa içinde `Section(pg, "Başlık")` tam genişlikte başlık açar, sonraki kartlar o başlığa girer.
  Modeling: Split & Merge / Group / Instances / Transform / UV / Material & Color / Scene. Yeni aracı ilgili sayfadaki
  uygun bölüme koy; uygun yoksa yeni bölüm aç. Araçları başka sayfaya taşıma (kullanıcı istemedi).
- **Live update:** üretici kartlarda `LiveToggle`; değer değişince `LiveTrigger` → 350 ms sonra `MT_UIAction "<id>Live"`
  (`MT_LiveRun` = true: soru yok, yalnızca zaten üretilmiş sonuç güncellenir). Yeni üretici eklersen buna bağla.
- **Sayı kutuları spinner'lı** (`Num` / `FloatFields`): sürükle-çek; +/- etiketleri yok.
- Üretilen sonuçlar kaynağa user prop ile bağlı (`MT_TileSrc`, `MT_LODSrc`, `MT_ColSrc`, `MT_CableRoute`): tekrar
  üretimde eskisi silinir, sonuç seçiliyken kaynağına dönülür.
- **Yeni araç eklemek:** C# `Build*Page` içine `Card(...)` + kontroller (`Btn` id'si benzersiz), `MaxTools.ms`'de
  `MT_Action` içine `"<id>": ...` ve araç fonksiyonu (`MaxTools_Status ... type:#ok` ile durum yazar, `undo "..." on (...)`).
- Ayarlar: `<plugcfg>\MaxTools.ini` ([Window] X,Y,W,H,Page; [Update] AutoCheck; [SideBar] Show; [UnrealExport] Folder).
- **Unreal FBX Export** (LOD & Collision sayfası, `MT_UnrealExport`): pivotu 0,0,0'a öteleyip FBX alır, geri koyar
  (collision objeleri aynı dosyaya). Ayrıntı ARCHITECTURE §8.4.
- Teşhis: `MT_DiagWrite` → bu klasördeki `MaxTools_diag.txt` (gitignore'da). Kullanıcı Listener'ı nadiren gönderir;
  teşhisi dosyaya yazdırıp oradan okumak en verimli yol.

## Önemli teknik notlar
- **Unwrap UVW kenar numaraları Editable Poly'den tamamen farklı.** Poly kenarı → Unwrap: `MT_UV_PolyToUnwrapEdges`
  (UV kenarlarını `selectEdges #{k}`+`edgeToVertSelect`+`getSelectedVertices` ile tarar, `getVertexGeomIndexFromFace`
  ile geometri vertex'ine çevirir, sonra `peltEdgeSelToSeam` Unwrap'ın kendi dönüşümünü yapar). Doğrulandı.
- Yeni Unwrap'ta seam dizisi boş olabilir → önce `MT_UV_PrimeSeams`. Max 2024'te `quickPeel` YOK → `Unfold3DSolve`/`LSCMSolve`.
- Auto Unwrap = `FlattenBySmoothingGroup`; çok ada olursa (sculpt) çok yavaş → `MT_CountUVIslands` ile >500 ise sorulur.
- Gruplar (Drop to Ground): en dıştaki KAPALI grup başı taşınır; açık (Open) grupta üye tek başına (`isOpenGroupHead`).
- **Cables sayfası (5. sayfa, `MT_Cable*`):** rota noktaları yalnızca `CablePoint_R<rota>_<no>` adlı Dummy'ler; ad değişmez,
  sıra `MT_CableOrder` user prop'unda. Noktaya özel ayar `MT_C_<anahtar>` user prop; rota ayarları File Properties > Custom
  `MTCable_R<rota>`. Bir noktadaki ayar sonraki aralığı belirler. Çıktı `Cable_R<rota>_<no>` (+`MT_CableRoute` prop),
  Generate eskisini silip yeniden üretir. Yuvarlak = renderable spline, Flat = elle kurulan mesh (bant yönü kontrol için).
  C#↔MAXScript: `CableSetRoutes/CableSetList/CableShow`, değer değişince `cblSet` (`CableArg 0/1`). Panel öne gelince liste yenilenir.
- C#'ta `HashSet` YOK (Max'in CodeDom'u System.Core eklemiyor) → `List`/`Dictionary` kullan.
- **3ds Max 2026+ .NET 8 kullanır: CodeDom yok** ("Operation is not supported on this platform"). Derleme `MT_CompileCS`
  üzerinden: 2026+ `CSharpUtilities.CSharpCompilationHelper.Compile code #()` (yüklü tüm assembly'leri referanslar;
  MAXFORM kaynağın başına `#define` ile eklenir), eskiler CodeDom. C# kodu iki ortamda da derlenmeli:
  .NET 8'de `MethodInvoker` belirsiz → `System.Windows.Forms.MethodInvoker` yaz; WebClient yalnızca uyarı verir.
- **Yazı tipleri piksel cinsinden (`PxFont`, `new Font` kullanma):** yerleşim sabit piksel; punto yazılar Windows
  ölçeklemesinde (125/150%) büyüyüp kutulardan taşıyordu.
- 2025+ `menuMan` yok → başlatıcı menüyü `#cuiRegisterMenus` callback'iyle kurar (`CreateSubMenu`/`CreateAction ... 647394
  "MaxTools_Open`MaxTools"`), menü Max yeniden açılınca görünür.
- Bu bilgisayarda 3ds Max 2026 da kurulu: `C:\Program Files\Autodesk\3ds Max 2026\3dsmaxbatch.exe <test.ms>` ile
  arayüzsüz MAXScript çalıştırıp .NET 8 derlemesi test edilebilir (sonucu dosyaya yazdır).

## MAXScript tuzakları (hepsi yaşandı)
- Büyük/küçük harf duyarsız: `fE`=`fe`, `fN`=`fn`. Anahtar kelime/sınıf adı değişken olmaz (`mapped`, `box`, `path`, `index`, `color`...).
- Sonradan tanımlanan fonksiyona ileri referans `undefined` olur → en üstte `global` bildir.
- Döngü gövdesindeki local iç içe `for ... collect` tarafından okunuyor VE aynı isim başka yerde de varsa
  "Bad free thunk" → iç collect'i yardımcı fonksiyona taşı (`MT_ScalePts` vb.).
- `copy #()` / `copy #{}` → `OK` döndürdü; düz `#()` kullan. `format` içinde `%%` güvenilmez.
- Dosyalar **UTF-8 BOM** ile kaydedilmeli (`[IO.File]::WriteAllText(p, t, (New-Object System.Text.UTF8Encoding $true))`).
- PowerShell'de kısa fonksiyon adları alias'la çakışır (`R` = Invoke-History).
- Dosyalar git checkout sonrası **CRLF** olabilir: PowerShell `.Replace`/regex'te "`n" kalıbı yerine `\r?\n` kullan;
  sürüm gibi "·" içeren metinleri PowerShell betiğiyle değiştirme (karakter bozuluyor, değişiklik sessizce uygulanmıyor),
  Edit aracını kullan.
- `where`, `by`, `off` anahtar kelime, değişken adı olmaz. `fN` = `fn`! (büyük/küçük harf duyarsız)
- **`units.decodeValue` Türkçe Windows'ta ondalığı yanlış okur** ("1.5cm"→1, "0.4cm"→0, "1.2m"→100). Birimli
  uzunluk için HER ZAMAN `MT_DecodeLen s def` kullan (sayıyı kendisi okur, Max'ten yalnızca "1<birim>" çarpanını alır).
- Batch'te render alırken `renderers.current = Default_Scanline_Renderer()` yap: kullanıcının varsayılanı Corona, geçiş
  sınırı olmadan render bitmiyor (Corona testi gerekiyorsa `progressive_passLimit` ver).

## Modeling > Edges: Quad Chamfer (`MT_QuadChamfer`)
- Kullanıcının istediği: köşe TEK dörtgen (Quad tipinin "3 dörtgen" köşesi değil). Elle yaptığı iki aşamalı yöntem
  otomatik: 1) üst/alt yüzlere bakan keskin kenarlar, 2) yan yüzler arası keskin kenarlar + köşedeki şerit ek kenarları;
  her aşama düz pah (segments 0, standart). Nesne modunda bütün obje (Min angle); Edge modunda yalnızca seçili kenarlar
  (2. aşamanın dikey kenarları pahtan önce UÇ KONUMLARIYLA saklanır: 1. pah numaraları değiştirir, doğru aynı kalır).
  Ayrıntı ARCHITECTURE §8.1.
- Chamfer modifier'ın açı filtresini kapat (varsayılan min 20°: eğri yüzeyde hiçbir şey yapmıyor).

## UV sayfası: UV to Flat Mesh (`MT_UVFlat`)
- UV yerleşimini düz mesh yapar (gerçek ölçü) + aynı topolojide gizli 3B ikiz + Morpher (%0 düz, %100 şekil). Orijinal
  obje Morpher hedefi OLAMAZ (UV dikişleri noktaları böler). Ayrıntı ARCHITECTURE §8.2.

## Tiles sayfası (6. sayfa, `MT_Tl*` / `MT_TileGenerate`)
- Kaynağın snapshot'ından aynı düzlemde + kenardan bağlı yüzler bölge olur (`Dictionary` kenar haritası); desen
  bölgenin 2B düzleminde üretilip bölge üçgenlerine göre Sutherland–Hodgman ile kırpılır (kenar bayrakları: gerçek
  kenar bevel alır, kesik kenar almaz). Tamamı içerideki taş tek parça kalır. Duvarda U yatay, V yukarı (dünyaya bağlı).
- Bevel güvenliği: sivri köşede inset noktası en fazla 3*bevel kayar; iç yarıçapı < 1.5*bevel parçaya bevel yok
  (yoksa dev yüz oluşup görüntüyü kaplıyordu).
- Sonuç `<kaynak>_Tiles###` + `MT_TileSrc` = kaynak handle + `MT_TileFaces` = kaplanan yüzler ("" tüm obje). Poligon
  modunda yalnızca seçili poligonlar kaplanır (aynı objenin başka duvarı ayrı sonuç). Seçili sonuçla Generate onu yeniden
  üretir (materyal/ad/layer korunur). Live yalnızca seçili + birebir aynı yüzlü sonuca dokunur. Release Selected bağı koparır.
  Her sonuç ayarlarını `MT_TileSet` user prop'unda saklar; Load from Selected panele geri yükler (Live tetiklenmez).
- UV "Fit per tile" (varsayılan): her taş UV 0..1 (MultiTexture tek tahta dokuları için). Kesik taşın parçaları
  `MT_TlWeldRange` ile tek elemente birleşir (MultiMap element başına doku seçer).
- Test: 3dsmaxbatch ile render alınabilir (`render camera:... outputfile:... vfb:false`); derz/bevel görsel kontrolü için
  taban rengini kırmızı yap.

## MultiTexture sayfası (7. sayfa, `MT_Mtx*`) — Corona gerekir
- Kanal başına birden çok görsel → her kanal `CoronaMultiMap`; hepsi AYNI öğe sayısı + seed + mod ile kurulur, böylece
  varyasyonlar kanallar arasında eşleşir (Corona seçimi içerikten bağımsız; 2024 render ile doğrulandı). Ayrıntı ARCHITECTURE §8.7.
- Live YOK; her Generate yeni materyal üretip atar, sonra panelle bağı yok (kullanıcı kararı). Gloss/bump yüklenmemişse
  diffuse → Max'in Color Correction haritası (sat -100, contrast 15; CoronaColorCorrect değil) ikisine birden bağlanır. Veri haritaları `colorSpaceStr` = raw + `gamma = 1.0`
  (Gamma modunda yalnızca gamma etkili). Döndürmede normal map R/G'si `CoronaNormal` swap/flip ile düzeltilir (Corona yapmıyor).
- **Corona render testi yalnızca Max 2024 batch'inde** (`...\3ds Max 2024\3dsmaxbatch.exe`); 2026'da Corona render açılmaz.

## Macros sayfası (8. sayfa, `MT_Mc*`)
- Kayıt Max'in Macro Recorder'ı: bölmeye işaret yaz + `actionMan.executeAction 0 "40471"` (aç/kapa); Stop'ta bölme metni
  C# `SciAfter` ile okunur. **Yalnızca kendi sürecinin pencereleri (EnumWindows+PID), Unicode WM_GETTEXT, zaman aşımlı**:
  masaüstü taraması başka (render alan) Max yüzünden kilitlenip çöktü; SCI_GETTEXT (UTF-16, yarım tampon) belleği taşırıp
  çöktü; UIAccessor.GetWindowText metni kesiyor. Kaydedicinin açık olup olmadığı okunamıyor.
- Temizlemede `$Ad` → `MT_McTarget` (başta seçili) / `(MT_McNew k)` (kayıtta oluşan); oynatma seçili her objede ayrı.
- Arayüzsüz Max'te UI action'ları (40471, 50001...) süreci çökertir: batch testinde etkisiz yap. Ayrıntı ARCHITECTURE §8.8.

## Spline Array sayfası (9. sayfa, `MT_Sa*`) — RailClone benzeri
- Katmanlar C#'ta (Rail = profil süpürme, Posts = obje çoğaltma: uç / köşe / Spacing / Fill / aksan); tanım `SaDef()`
  "genel~katman~..." (`anahtar:değer|`), sonuçta `MT_ArrayDef` + `MT_ArraySrc` (yol handle). Kendi modeli: Posts Object /
  Accent pick, Rail Shape profili. Merdiven: Project onto surface + Step smoothing (burun çizgisi), Drop to surface.
- `meshop.attach ... sourceNode:` her zaman `deleteSourceNode:false` (varsayılan kaynağı siler). `at` anahtar kelime.
  Yol düzenlenince sonuç kendi tanımıyla yerinde güncellenir. Ayrıntı ARCHITECTURE §8.9.
- Köşe/uç parçası ayrı (`saCObj`, yön `saCDir`, dönüş `saCRot`), HEP dik, yalnızca Z'de döner; köşe noktaları tüm
  spline'lardan toplanıp 1cm içinde birleşir (break atılmış spline'da çift parça olmasın). Ara parçalar köşeye girmez.
- Spline Array Live varsayılan KAPALI; panel açılışı Live tetiklememeli. Edit Poly'ye çevrilmiş / modifier'lı sonuca
  Live ve yol izleme dokunmaz, Generate sorar (kullanıcı sonucu elle düzenleyip bitiriyor).

## Doğrulama (her değişiklikten sonra)
1. `powershell -File dev\check.ps1` → ileri referans, tanımsız MT_ fonksiyonu, büyük/küçük çakışma, anahtar kelime,
   parantez dengesi, buton id ↔ MT_Action, C# CodeDom derlemesi.
2. C# arayüz: `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` ile test harness derlenip form açılabilir,
   `DrawToBitmap` ile ekran görüntüsü alınıp kontrol edilir (MaxForm için küçük bir stub `MaxCustomControls.dll`).
3. Kullanıcı Max'te test eder; sol üstteki "build N" etiketi güncel dosyanın çalıştığını gösterir.

## Sürüm ve yayınlama
- Her değişiklikte `MaxTools.ms`: `MT_Version` + `MT_BuildNum` artır.
- **"Yayınla" (kullanıcı onayı şart — herkese açık yayın):** `version.json` (version, build = MT_BuildNum, notes, files)
  güncelle → commit (sonunda `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`) → push.
  Komut satırında GitHub kimliği YOK → kullanıcı **GitHub Desktop → Push origin** yapar.
- Depo: https://github.com/ktycnpkcn/Max-Tools (public, `main`). Kullanıcıların MaxTools'u açılışta
  `https://raw.githubusercontent.com/ktycnpkcn/Max-Tools/main/version.json` okur; build büyükse sorup günceller
  (`_update` → yedek `_update_backup` → yerine koy → `MT_ReloadAfterUpdate`). Raw CDN birkaç dakika gecikebilir.
- v3.8 ve öncesi kendini güncelleyemez (README'de tek seferlik elle geçiş anlatılıyor).

## Kullanıcı ile çalışma
- Fikirleri ham beyin fırtınası; en sağlam tasarımı sen seç, gerekçesini kısaca söyle.
- Değişiklikleri biriktir, **yayın yalnızca kullanıcı "yayınla / pushla / commit edelim" deyince** (toplu güncelleme).
- Uzun açıklama sevmiyor: kısa, net özet. Matcap/Zebra yapıldı ve reddedildi — tekrar önerme.

## Yapılabilecekler (konuşulmuş fikirler)
`docs/ARCHITECTURE.md` §13: Model Doktoru, hızlı ayna, scatter, toplu FBX export, polycount paneli, kamera yöneticisi,
özel kaydırma çubuğu, Reset UVs, Tiles için kavisli yüzey / preset / MultiTexture.
