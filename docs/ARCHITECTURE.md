# MaxTools — Teknik Mimari (tam referans)

> Bu doküman yeni bir Claude oturumunun projeyi sıfırdan, eksiksiz anlaması için yazıldı.
> Kısa kurallar ve tuzaklar `CLAUDE.md`'de; burası ayrıntılı referans. Son güncelleme: v4.7 · build 36 (2026-10-11).

---

## 1. Genel bakış

- **Ne:** 3ds Max 2024+ için tek panelli araç paketi (modelleme, UV, isimlendirme, LOD/collision, kablo üretici,
  parke/seramik kaplama). Arayüz C# (WinForms), araçlar MAXScript.
- **Kullanıcı:** Kutay (3D artist, Türkçe konuşur). Uygulama içi metinler İngilizce, kod yorumları Türkçe.
- **Desteklenen Max:** 2024 (.NET Framework 4.8, CodeDom) ve 2025/2026 (.NET 8, Autodesk `CSharpCompilationHelper`).
  Kullanıcının kendi makinesinde 2024 (ana) + 2026 (lisans bitmiş, ama `3dsmaxbatch.exe` çalışıyor) kurulu.
- **Depo / dağıtım:** https://github.com/ktycnpkcn/Max-Tools (public, `main`). Çalışma klasörü = git deposu =
  kullanıcının Max'inin yüklediği kurulum: `D:\3Ds Max Element Detach\Max Tools`. Kullanıcılar panel açılışında
  `raw.githubusercontent.com/.../main/version.json` okuyup daha büyük build varsa güncellenir.
- **Sürüm:** `MaxTools.ms` başında `MT_Version` ("v4.7  ·  build 36") ve `MT_BuildNum` (36). `dev\check.ps1` ikisinin
  build numarasının tuttuğunu kontrol eder.

## 2. Dosya yapısı

| Yol | Görev |
|---|---|
| `MaxTools.ms` (~4800 satır) | Tüm araçlar + C# köprüsü + panel kurulumu (`MT_Build`). UTF-8 BOM. |
| `MaxToolsUI.cs` (~2200 satır) | Panel (`MTForm`), kontroller, yerleşim, online güncelleyici. Max içinde derlenir. |
| `MaxToolsPacker.cs` | Raster tabanlı UV paketleyici (`MTPacker`), Pack butonu kullanır. |
| `MaxTools_SideBar.ms` | Viewport soluna yapışan "M" butonlu cui dialog bar (rollout `MaxToolsBar`). |
| `MaxTools_Install.ms` | Kurulum (bir kez): ikonlar, başlatıcı, menü. |
| `MaxTools_Uninstall.ms` | Kaldırma: başlatıcı, macro (.mcr), menü, ikonlar, ini; klasöre dokunmaz. |
| `icons\` | `MaxTools_16/24i/a.bmp` (eski ikon sistemi), `MaxTools\MaxTools_16..48.png` (yeni), `MaxTools_bar_24i/m.bmp` (sol çubuk; maske siyah=görünür). |
| `version.json` | Güncelleme manifesti: `version`, `build`, `notes`, `files` (indirilecek dosyalar, yeni dosya eklenince buraya!). |
| `README.txt` | Kullanıcı dokümanı (İngilizce): kurulum, güncelleme, kaldırma, özellik listesi. |
| `CLAUDE.md` | Claude için kısa kurallar (her oturumda otomatik yüklenir). |
| `docs\ARCHITECTURE.md` | Bu doküman. |
| `dev\check.ps1` | Statik kontroller (dağıtılmaz). |
| `MaxTools_diag.txt` | Teşhis çıktısı (gitignore). |
| `.gitignore` | diag, `_update/`, `_update_backup/`, `*.zip`. |

Kurulum dışı yollar (kullanıcı makinesi):
- `<userStartupScripts>\MaxTools_Startup.ms` — başlatıcı (Install yazar).
- `<userMacros>\MaxTools-MaxTools_Open.mcr` — Max'in macroScript kopyası.
- `<userIcons>\MaxTools\*.png` (+ Dark\, Light\) ve kökte BMP'ler.
- `<plugcfg>\MaxTools.ini` — `[Window] X,Y,W,H,Page`, `[Update] AutoCheck`, `[SideBar] Show`.
- Üst klasör `D:\3Ds Max Element Detach\` eski dosyalar + `_backup\` (zip yedekler); dokunma.

## 3. Yükleme akışı

1. `MaxTools_Install.ms` (bir kez): ikonları kopyalar, `MaxTools_Startup.ms` yazar ve çalıştırır.
   Başlatıcı: `macroScript MaxTools_Open category:"MaxTools"` (→ `fileIn <klasör>\MaxTools.ms`), menü
   (2024-: `menuMan`; 2025+: `callbacks.addScript #cuiRegisterMenus MaxTools_RegisterMenu id:#MaxToolsMenu`,
   `CreateSubMenu` + `CreateAction <guid> 647394 "MaxTools_Open`MaxTools"` — menü Max yeniden açılınca görünür),
   sol çubuk (`fileIn MaxTools_SideBar.ms`).
2. Panel açılışı = `fileIn MaxTools.ms`: eski paneli kapatır, globaller, tüm fonksiyonlar tanımlanır, en sonda `MT_Build()`.
3. `MT_Build`: `MT_GetUIAsm()` (C# derle, dosya tarihine göre önbellek) → `asm.CreateInstance "MTForm"` →
   `Build version startPage` → `SetStartSize` (ini) → `dotNet.loadAssembly ManagedServices.dll` + `SetMaxRoot` →
   köprü yoksa yedek olay (`dotNet.addEventHandler MT_UI "UIEvent" MT_OnUIEvent`, tek olay) → `ShowWith hwnd x y` →
   `MT_CableRefreshUI()` + (eski: `MT_InstShowSource()`) → `ConfigureUpdates MT_UpdateBase MT_ScriptDir MT_BuildNum` →
   ini AutoCheck != false ise `CheckForUpdates true`.
4. Callback'ler: `#preSystemShutdown` → `MT_Shutdown`; `#filePostOpen/#systemPostReset/#systemPostNew` → `MT_CableRefreshUI`.

## 4. C# derleme (`MT_CompileCS code defs refs tag`)

- 2026+ (.NET 8, CodeDom yok): `(dotNetClass "CSharpUtilities.CSharpCompilationHelper").Compile code #()` — Max'te yüklü
  tüm assembly'leri kendisi referanslar. `defs` ("MAXFORM") kaynağın başına `#define MAXFORM\n` eklenir.
- Eski sürümler: `Microsoft.CSharp.CSharpCodeProvider` + `CompilerParameters` (refs: System, System.Drawing,
  System.Windows.Forms, MAXFORM'da `MaxCustomControls.dll`; `/define:MAXFORM`).
- `MT_GetUIAsm`: önce MAXFORM (MaxForm'dan türer, Max klavye/odak davranışı), olmazsa düz `Form`. Hatalar diag'a.
- C# her iki derleyicide derlenmeli: `HashSet` yok (System.Core yok) → `List`; .NET 8'de `MethodInvoker` belirsiz →
  `System.Windows.Forms.MethodInvoker`; lambda/anonim metot serbest; `Action<int>` kullanılabilir.

## 5. Köprü (C# ↔ MAXScript)

### C# → MAXScript
- `Exec(cmd)`: `ManagedServices.MaxscriptSDK.ExecuteMaxscriptCommand` reflection ile. 2024: `(string)`; **2026:
  `(string, ScriptSource)`** → `FindBridge` iki parametreliyi de bulur, ek parametreyi varsayılan/0 (`NotSpecified`) doldurur
  (`execExtra`). Bulunamazsa yedek `UIEvent` + `PendingCmd`.
- `execDepth`: Exec içindeyken (ör. viewport'ta pickPoint sürerken) yeni buton komutları yok sayılır.
- Gönderilen komutlar: `MT_UIAction "<id>"`, `MT_UIAction "<id>Live"` (canlı güncelleme), `MT_UIClosed()`,
  `MT_ReloadAfterUpdate()`, `enableAccelerators = true/false` (metin kutusu odak alınca Max kısayollarını kapatır).

### MAXScript → C# (MTForm public API)
`Build(version,startPage)`, `SetStartSize(w,h)`, `ShowWith(hwnd,x,y)`, `SetMaxRoot`, `BridgeOK()`, `BridgeInfo()`,
`Alive()`, `SetStatus(msg,type 0 bilgi/1 ok/2 uyarı/3 hata/4 çalışıyor)`, `SetProgress(pct)`, `GetInt(name)` (Num: sınırlı
sayı; Segment: 1..n; Toggle: 1/0), `GetText(name)`, `SetLabelText(key,text)`, `ConfigureUpdates(base,dir,build)`,
`CheckForUpdates(silent)`, `LastX/LastY/LastW/LastH/Page` (kapanışta ini'ye), Kablo: `CableArg(i)`,
`CableSetRoutes(csv,cur)`, `CableSetList(items)`, `CableSelNames()`, `CableNames()`, `CableShow(data,label,pointMode)`,
`CablePointMoved()`, MultiTexture: `MtxFiles(ch)` (0 Diffuse, 1 Reflection, 2 Glossiness, 3 Bump; "a|b|c").

### MAXScript tarafı
- `MT_Num/MT_State/MT_Flag/MT_Text name` panel değerini okur (panel yoksa varsayılan).
- `MT_UIAction id`: sonu "Live" ise `MT_LiveRun = true` ve eki atar; `try (MT_Action id) catch` (hata durum çubuğuna +
  Listener'a); sonunda `MT_LiveRun = false`.
- `MT_Action id`: büyük `case` — buton id → fonksiyon (tam liste §8).
- `MaxTools_Status msg type:#ok/#warn/#error/#busy/#info`, `MaxTools_Progress pct`.
- **Kural:** MAXScript'te `dotNet.addEventHandler` YOK (yedek köprü hariç). Eskiden yüzlerce .NET olayı GC hatası veriyordu.

## 6. Arayüz çatısı (MaxToolsUI.cs)

- **Pencere:** kenarlıksız, `WM_NCHITTEST` ile kenardan boyutlandırma, sol menü + başlık + içerik + durum çubuğu.
  `#if MAXFORM` `MaxCustomControls.MaxForm`, değilse `Form`. Koyu tema renkleri sınıf başında (`cBg, cCard, cAccent`...).
- **Sayfalar:** `PageCount = 9`: 1 Modeling, 2 UV, 3 Naming, 4 LOD & Collision, 5 Cables, 6 Tiles, 7 MultiTexture, 8 Macros, 9 Spline Array. `PageInfo` (başlık/alt
  başlık), `PageIcons` (Segoe MDL2). `NewPage(idx)` → `NoJumpPanel` (AutoScroll; `ScrollToControl` override: odak
  değişince sayfa zıplamasın — yoksa tıklanan buton imlecin altından kayıyordu).
- **Kart / bölüm:** `Card(pg, col, title, sub, h)` 305px kart; `col` 2 sütunlu düzende tercih. `Section(pg, "Title")`
  bölüm başlığı (sonraki kartlar o bölüme girer). `PlaceCards`: her bölüm = blok (başlık + kartları); bloklar sığdığı kadar
  yan yana satırlara dizilir; bölümsüz sayfa tek blok. `LayoutCards` kaydırma çubuğu payını hesaba katar.
- **Sol menü:** `navs[]`; aktif sayfanın bölümleri altında alt madde (`navSubs`), tıklayınca `ScrollToSection` yumuşak
  kaydırma; aktif sayfa adına tekrar tıklama aç/kapa (▾/▸). Dar pencerede (`compact`, <640px) ikonlara küçülür.
- **Kontroller:** `Btn(par,txt,x,y,w,h,actionId,primary)` (Label tabanlı; `action null` → yalnızca C# Click; `SetBtnEnabled`),
  `Txt(...)` metin, `Num(...)` sınırlı tamsayı + **Spinner**, `Segment(...)` (states 1..n), `Toggle(...)` (states 1/0),
  `Combo(...)` (hazır değer → hedef metin kutusu), `Lbl/Muted`. Yazı tipleri **`PxFont`** (piksel; DPI ölçeklemede taşmasın).
- **Spinner** (`Spinner(bg,x,begin,delta)`): sağda ▲▼; basılı tut + yukarı/aşağı çek (4px = 1 adım, Shift ×10), tıklama üst
  +1 / alt −1. `FloatSpinner`: `FloatFields` (uzunluklar + `tlRotJit`, `tlTilt`) için; adım değerin büyüklüğüne göre
  (≥10: 1, ≥1: 0.1, <1: 0.01); birim korunur.
- **Uzunluk alanları** (`lenFields`): odaktan çıkınca `NormLen` → "1" → "1.0cm" (birim yoksa cm).
- **Değer değişimi:** `ValueChanged(name)` (Num/Spinner/Segment/Toggle/metin onayı) → `notify` kümesindeyse (kablo
  anahtarları) `cblSet` gönderir; sonra `LiveTrigger(name)`.
- **Metin onayı:** `HookCommit` (LostFocus/Enter), `HookCommitOnClick` (odak almayan yere tıklayınca odağı bırak),
  `Deactivate` → `CommitEdit()` (viewport'a geçerken de onaylanır).
- **Durum dizileri:** `texts` (ad→TextBox), `limits` (Num sınırları), `states` (Segment/Toggle/özel durumlar), `segLabels`,
  `toggles`, `namedLabels` (`SetLabelText`).
- **Online güncelleyici:** `CheckForUpdates` (arka plan iş parçacığı, `version.json` regex ile okunur) → build büyükse
  sor → `StartUpdate` (`_update\` klasörüne indir) → `ApplyUpdate` (eski dosyalar `_update_backup\`'a, yenileri yerine;
  hata olursa geri al) → `MT_ReloadAfterUpdate()`. Sadece `files` listesindeki dosyalar indirilir (alt klasör oluşturur).

## 7. Live update (canlı güncelleme)

- Kartlarda `LiveToggle` ("Live update"): `tlLive` (Tiles, varsayılan açık), `cblLive` (Cables, açık), `uvwLive` (UVW Map,
  kapalı), `lodLive` (LOD, kapalı), `colLive` (Collision, kapalı). MultiTexture'da Live YOK (kullanıcı istemedi: her sahne
  objesi için ayrı materyal üretilebilsin).
- `LiveTrigger(name)`: ada göre grup (`tl*`→tlGen, `uvw*`→uvwApply, `lod*`→lod, `col*`→col, kablo notify anahtarları→cblGen);
  anahtar açıksa `liveTimer` (350 ms) yeniden başlar → tick'te `Exec("MT_UIAction \"<act>Live\"")` (arka arkaya
  değişikliklerde tek çalışma).
- MAXScript'te `MT_LiveRun = true` iken: onay pencereleri açılmaz; **yalnızca zaten üretilmiş sonuçlar güncellenir**
  (Tiles: yalnızca SEÇİLİ sonuç ya da birebir aynı yüzlerden sonucu olan seçili kaynak — seçim boşken eski işlere dokunmaz; Cables: rotanın kablosu olmalı; LOD: `MT_LODSrc`;
  Collision: `MT_ColSrc`). Çok ağır Tiles (>20000 taş) canlıda atlanır.
- **Kablo noktası taşıma:** `MT_CableWatch` tüm `CablePoint_*` dummy'lerine `when transform ... changes id:#MTCablePts
  handleAt:#redrawViews obj do MT_CableMoved obj` bağlar (her `MT_CableRefreshUI`'de yeniden). `MT_CableMoved` rotayı
  `MT_CableDirty`'ye ekler + `MT_UI.CablePointMoved()`; C# `moveTimer` (250 ms) fare bırakılana kadar bekler, sonra
  `cblMovedLive` → `MT_CableRegenMoved` (kirli rotalar, kablosu olanlar, `MT_CableGenerateRun r`).

## 8. Sayfalar, araçlar, buton id → fonksiyon

### 8.1 Modeling (bölümler)
| Bölüm | Kart | id → fonksiyon | Not |
|---|---|---|---|
| Edges | Quad Chamfer | `qch`→`MT_QuadChamfer amt minAng` (chfAmt / chfAng) | Tek seferde düz pah (0 segment) 3 pahın buluştuğu köşeye üçgen koyar. Quad Chamfer tipi (1 segment, tension 1) köşeyi 3 dörtgene böler — kullanıcı bunu İSTEMEDİ: köşe TEK dörtgen olmalı. Kullanıcının elle yaptığı iki aşama otomatik: 1) objenin kendi Z'sine göre üst/alt bakan yüzlerin (|nz|>0.5) keskin kenarları, 2) iki yan yüz arasındaki keskin kenarlar (1. aşama şeritleri hariç) + uçlarındaki, iki şerit yüzü arasında kalan köşe kenarı. Her aşama Chamfer modifier (selectionoption 1, segments 0, chamfertype 1, açı filtresi kapalı — varsayılan min 20° eğri yüzeyde hiçbir şey yapmıyordu) + `CollapseNodeTo`. Yeni yüzler geçici mat ID (9991/9992) ile bulunur, `MT_QchRestoreIDs` komşu ID'yi verir. Nesne modunda bütün obje (Min angle); **Edge / Border modunda seçili kenarlar** (`MT_QchSelEdges`): seçili üst/alt kenarlar 1. aşama, kalan seçili kenarlar uç konumlarıyla saklanıp 1. pahtan sonra aynı doğru parçası üzerindeki kenar olarak bulunur (`MT_QchOnSeg`; pah numaraları değiştirir ama kenar doğrusunda kısalır), sonunda Edge moduna dönülür. Editable Poly (modifier'sız). 2024 testi: kutu, kullanıcı modeli, segmentli / döndürülmüş kutu, extrude L duvar (içbükey köşe dahil) → 0 üçgen. |
| Split & Merge | Attach / Detach | `detach`→`MT_Detach`, `attach`→`MT_Attach`, `splDetach`→`MT_SplineDetach`, `splAttach`→`MT_SplineAttach` | Element ayırma (pivot ortalı), attach+center pivot; spline'ları ayır (kopya+diğer spline'ları sil) / birleştir (`addAndWeld base s -1`). |
| Group | Group | `group`→`MT_Group` (yeni grup seçili), `ungroup`→`MT_Ungroup`, `grpOpen/grpOpenR`→`MT_GroupOpen false/true`, `grpClose`→`MT_GroupClose`, `grpAttach`→`max group attach`, `grpDetach`→`max group detach` | Open/Close Max'in kendi komutlarıyla (`max group open/close`; `setGroupOpen` pembe kutuyu çizmiyordu); iç gruplar `setGroupOpen` ile. |
| Instances | Make Instances | `instSrc`→`MT_InstPickSource`, `instMake`→`MT_MakeInstances copyMat`, `instSel`→`MT_SelectInstances` | `instanceReplace t src` (modifier dahil, transform korunur, ışıklarda da); farklı superclass atlanır; kaynak `MT_InstSource` (oturumluk), `SetLabelText "instSrc"`. |
| Transform | Pivot | `pvSet`→`MT_SetPivots xy z inGroups false local`, `pvWorld`→world 0 | 3×3 üstten görünüm (`pvXY` 1..9) + yükseklik (`pvZ` 1 üst/2 orta/3 alt) özel çizimli seçici; `pvSpace` Local (`nodeGetBoundingBox n n.transform`, nokta `* tm`) / World; grup kutusu üyelerden; sonra seçimi tazele + `completeRedraw` (gizmo güncellensin). |
| Transform | Reset XForm | `rxReset`→`MT_ResetXForms scope inGroups collapse` | Grup üyesinde `setGroupMember false`→`ResetXForm`→geri; instance → `InstanceMgr.MakeObjectsUnique`; aynalıda Normal flip; çocuklar yerinde; diğer modifier varsa collapse yok. |
| Transform | Drop to Ground | `drop`→`MT_DropToGround mode` | Z=0 ya da altındaki yüzey (5×5 ışın); kapalı grup bütün. |
| UV | UVW Map | `uvwApply`→`MT_ApplyUVWMap type size` | Box/Planar/Cylinder/Sphere, 100/200/300/Custom; üstte UVW Map varsa günceller. |
| UV | UV Shifter | `uvAll/uvSel`→`MT_UVRandomAll/Sel` | Element başına rastgele UV kaydırma. |
| Material & Color | Random Material ID | `mtidRand`→`MT_RandomMatIDs mode maxId` | Poly (baseObject) / Mesh; diğerine Material modifier. |
| Material & Color | Random Wirecolor | `wcRand`→`MT_RandomWirecolor scope byGroup` | Grup içi aynı renk seçeneği. |
| Scene | Cross-Scene Copy/Paste | `copy/paste`→`MT_Copy/MT_Paste` | temp .max üzerinden. |
| Scene | Reference Image | `ref`→`MT_Ref` | Oranlı dokulu plane. |

### 8.2 UV sayfası
Seams (`seamAdd/seamDel/seamClear/peel`), Hard Edge (`selHard`, `autoUnwrap` — Smoothing/By Angle), Pack (`pack`→
`MT_UV_PackMax` C# raster paketleyici, padding, rotation, texel eşitleme), Straighten (`straight`). Teknik notlar
CLAUDE.md'de (Unwrap kenar numaraları, `MT_UV_PolyToUnwrapEdges`, `MT_UV_PrimeSeams`, quickPeel yok).

**UV to Flat Mesh** (`uvFlat` → `MT_UVFlat ch realSize addMorph`, ayarlar uvfCh / uvfReal / uvfMorph): snapshot'ın
map kanalı yüzlerinden yeni topoloji (her kullanılan map vertex'i bir köşe; UV dikişleri böylece bölünür). İki mesh aynı
yüz listesiyle kurulur (`MT_UVFlatBuild`: UV, mat ID, smoothing, kenar görünürlüğü korunur → Poly'de dörtgenler kalır):
`<obje>_UVFlat` köşeler = UV × ölçek (gerçek ölçü: ölçek = √(3B alan / UV alanı)), `<obje>_UVFlat_3D` köşeler = orijinal
3B konumlar (gizli, düz mesh'in çocuğu). Düz mesh'e Morpher, kanal 1 = ikiz (`WM3_MC_BuildFromNode`): orijinal obje hedef
olamaz çünkü dikişlerde nokta sayısı farklı. İkisi de kendi taban-merkezine göre kurulur, düğümler aynı noktada
(orijinalin sağında) durur → Morpher yerinde dönüşür. 2024 testi: alan birebir, %100'de ikizle fark < 1e-5.

**RizomUV Bridge** (`rzSend` → `MT_RzSend`, `rzGet` → `MT_RzGet`, `rzPath` → `MT_RzSetExe`; Python tarafı
`MaxTools_Rizom.py`): Send seçili objelerin stack sonucunu (geçici kopya + convertToPoly; UV'siz obje vt'siz gider, Rizom 3B şekli UV'ye koyar — otomatik UV atma, kullanıcı istemedi)
tek OBJ'ye yazar (`<temp>\MaxTools_Rizom\`, Y yukarı, cm, `o <ad>` grupları) + yan dosya `handle nv nf`. Python
(Max'in kendi Python'u, `python.import` + her çağrıda reload) RizomUVLink ile Rizom'u `-id <port>` ile başlatır,
bağlantıyı `sys._mt_rizom_link`'te tutar (sonraki Send aynı Rizom'a yükler; canlılık yalnızca port ile: Rizom'da
açık bir uyarı varken komutlar 10 sn zaman aşımına düşer → "busy", ikinci Rizom açılmaz). Get: `link.Save` aynı
OBJ'ye, sonra vt/f okunup kanal 1'e orijinal objenin üstüne yazılır (köşeler vertex no ile eşlenir; yüz/vertex sayısı
tutmazsa yazmaz). Modifier'lı / Poly olmayan obje sorulup Editable Poly'ye çökertilir. Rizom 2024.1 OBJ kaydında
vertex/yüz/köşe sırasını koruyor (tek kalan vertex dahil) — 2024 batch ile uçtan uca doğrulandı. Python/bağlantı
yoksa Rizom OBJ ile açılır (`ShellLaunch`), kullanıcı Ctrl+S yapar, Get dosyayı okur. Exe: ini [Rizom] Exe, yoksa
`Program Files\Rizom Lab\RizomUV*` en yenisi. Kartta Map channel (`rzCh`): Send o kanalı yollar, yan dosyanın ilk
satırı `channel N`, Get oraya yazar (lightmap'i Rizom'da elle düzeltmek için 2). Rizom komut satırı: `/cfi <lua>` var ama Git Bash `/cfi`'yi yola
çeviriyor; Lua'ya gerek kalmadı.

**Lightmap UV** (`lmMake` → `MT_LightmapUV ch res padPx`, ayarlar lmCh / lmRes 64-512 / lmPad): kullanıcı akışı
kanal 1 = normal UV (texel için 0..1 dışına taşar), kanal 2 = lightmap (0..1'e çakışmasız). Kanal 1 Channel Info ile
kopyalanır (`MT Lightmap Copy` = UVW Mapping Paste), üstüne kanal ch'de `MT Lightmap UV` Unwrap, sonra
`MT_UV_PackMax res padPx 2 true` (90° döndürme, texel eşitleme). Tekrar basınca "MT Lightmap*" modifier'lar silinip
yeniden kurulur. Rizom link `Pack` bazı modellerde hiçbir şey yapmadan döndü (parametre denemeleri dahil) → Max içinde.

### 8.3 Naming
`nameFix` (prefix/suffix, hazır listeler), `nameClean`, `nameRen` (Name_01..), `nameRep` (find/replace).

### 8.4 LOD & Collision
- **LOD** (`lod`): ProOptimizer ile kopyalar (`MT_MakeLOD`), `<ad>_LOD1..4`, `MT_LODSrc` = kaynak handle; tekrar
  üretimde eskiler silinir; LOD kopyası seçiliyse kaynağına döner (`MT_SourcesOf`).
- **Collision** (`col`): Convex (hull), Parts (grid kutular), Box, Sphere; Unreal adları `UCX_/UBX_/USP_<ad>_NN`;
  `MT_ColSrc` = kaynak handle; tekrar üretimde eskiler silinir.
- **Unreal FBX Export** (`uex`→`MT_UnrealExport oneFile withCol dir`, `uexBrowse`→`MT_UExBrowse`; uexMode / uexCol /
  uexDir): birim = seçimdeki üst düğüm + seçili alt düğümleri (+ collision: `MT_ColSrc` bağı ya da `UCX_<ad>[_NN]` adı;
  seçili collision kaynağına çevrilir). Üst düğümler pivot 0,0,0'a gelecek kadar ötelenir (dönüş/ölçek/pivot aynı),
  `exportFile ... selectedOnly:true using:FBXEXP`, transformlar her durumda geri yazılır (`undo off`, `animate off`).
  File per object: `<klasör>\<ad>.fbx`; One file: tek birimde pivot, çok birimde seçimin taban-ortası merkeze, ad ilk
  objeden. `uexName` doluysa: One file → o ad; per object → `Ad_1, Ad_2...` (tek birimse yalnızca `Ad`); ".fbx" atılır. FBX ayarları (animasyon/kamera/ışık kapalı, smoothing groups, tangent, Z up) geçici; eskileri geri yüklenir.
  Klasör boşsa sahnenin klasörü, o da yoksa sorulur; `[UnrealExport] Folder` ini'de. 2024 batch testi: dışa aktarılan
  FBX içe alınınca pivot 0,0,0, collision göreli yerinde, sahnedeki objeler eski yerinde.

### 8.5 Cables (5. sayfa, `MT_Cable*`)
- **Veri modeli:** Rota noktaları yalnızca `CablePoint_R<rota>_<no>` adlı **Dummy**'ler (`MT_CableParse` kalıbı katı;
  başka dummy alınmaz). Ad oluşturulurken verilir, değişmez (no = rotadaki en büyük + 1). Sıra `MT_CableOrder` user prop.
  Noktaya özel ayar `MT_C_<anahtar>` user prop. Rota ayarları **File Properties > Custom** `MTCable_R<rota>` =
  "anahtar=değer;..." (`MT_CableRouteGet/Set`). Anahtarlar `MT_CableKeys` / varsayılanlar `MT_CableDefs`;
  noktaya özel olabilenler `MT_CablePtKeys` (cSag, cStiff, cTangle, cTwist, cSpread, cSurf).
- **UI:** rota seçici (özel koyu menü), nokta listesi (owner-draw, çoklu seçim, ● = özel ayarlı), Add Points
  (viewport'ta art arda `pickPoint`, yüzeye ışın; seçili noktanın arkasına ekler), Remove, Up/Down (C#'ta sıralayıp
  `cblOrder`), Refresh, Shape kartı (noktaya özel: liste seçiliyken değerler noktaya yazılır, ● ile geri alınır),
  Cable kartı (rota geneli), Live update.
- **Üretim** (`MT_CableGenerateRun r`): uç noktalar (zemin/hava algısı), aralık başına catenary (sarkma) ya da zemin
  çizgisi, zemine oturtma, sertliğe göre değişken pencereli bulanıklaştırma (min. demet genişliği), rota kendini kesiyorsa
  üstten geçme (`MT_CableLiftCrossings`), yerçekimi çerçevesi, eğrilik kısıtı (iç kablolar düğüm atmasın), demet
  (havada halka, yerde yan yana), burgu, karmaşa (noise), uyarlanır nokta yoğunluğu. Çıktı `Cable_R<r>_<nn>`
  (+`MT_CableRoute` prop): yuvarlak = renderable spline, flat = elle kurulan dikdörtgen kesitli poly (bant).
  Her üretim rotanın eski kablolarını siler.

### 8.6 Tiles (6. sayfa, `MT_Tl*`, `MT_TileGenerate o`)
- **Girdi:** seçili geometri / kapalı spline (spline → kopya `convertToMesh`); seçili taş objesi → kaynağı (`MT_TileSrc`).
- **Bölgeler:** snapshot mesh → yüz normal/merkez → kenar haritası (`Dictionary #string`) → aynı düzlem (3°,
  %0.2 boyut toleransı) + kenardan bağlı yüzler BFS → alan ağırlıklı ortalama düzlem. Duvarda U yatay, V yukarı; zeminde
  U = dünya X. Flip side → normal ters.
- **Desenler** (`MT_TlPattern`): 1 Grid, 2 Brick (sabit sıra kayması), 3 Planks (Floor Generator "Standard": her sıra
  öncekine göre min..max % kayar, min uzunluk %, min genişlik %), 4 Herringbone (`s*(L,-L)+k*(W,W)` kafesi), 5 Basket.
  Derz = taş başına g/2 küçültme. Scale % uzunluk+genişliği ölçekler.
- **Kırpma:** taş (dışbükey) × bölge üçgenleri, Sutherland–Hodgman (`MT_TlClipHalf/ClipTri`), kenar bayrakları
  (gerçek kenar = bevel, kesik kenar = düz); tamamı içerideyse tek parça.
- **Hacim** (`MT_TlEmit`): halkalar taban/bevel/üst, kenar başına inset (`MT_TlInset`, sivri köşe 3*bevel sınırı,
  dar parçada bevel yok), eğim (Tilt), dönme sapması, UV (taş ekseninde, rastgele kaydırma/çevirme), rastgele Material ID.
  Mesh `MT_TlBuildMesh` (gizli köşegenler) → isteğe bağlı Editable Poly. Sonuç `<kaynak>_Tiles###` + `MT_TileSrc`.
- **Hedef = (kaynak, yüz anahtarı)** (`MT_TlAddTarget`). Anahtar "" = tüm obje; kaynak Modify panelinde poligon / element
  (mesh'te face) alt nesne modundaysa `MT_TlSelKey` = snapshot'ın yüz seçimi (`getFaceSelection (snapshotAsMesh)`, poligon
  seçimini korur) → `MT_TileSurface ... fsel` yalnızca o yüzleri bölgelere alır. Sonuçta `MT_TileFaces` = anahtar.
  Seçili sonuç → kendi kaynağı + kendi anahtarı. Aynı objenin başka duvarı ayrı sonuç olur, eskisini silmez.
- **Değiştirme:** Generate, anahtarı ÇAKIŞAN eski sonuçları (`MT_TlOverlapping`; "" her şeyle çakışır) siler; farklı
  anahtarlı olanlar da silinecekse önce sorar. Yeni sonuç eskisinin materyalini, adını ve layer'ını alır (MultiTexture
  materyali kaybolmasın). Live yalnızca birebir aynı anahtarlı sonucu (`MT_TlExact`) günceller. Kaynağı gizle yalnızca
  tüm obje kaplanınca. **Release Selected** (`tlRelease` → `MT_TlRelease`): `MT_TileSrc` / `MT_TileFaces` silinir, sonuç
  normal objedir (bir daha güncellenmez / silinmez).
- **Ayarlar sonuçta saklı:** her üretimde `MT_TileSet` = C# `TileSettings()` ("ad:değer|...", `TileDefaults` adları).
  **Load from Selected** (`tlLoad` → `MT_TlLoad`): `ApplyTileSettings` ile panele yükler (suppressNotify, Live
  tetiklenmez; Release edilmiş sonuçtan da okunur → ayarı başka yüzeye kopyalamak için). Eski sürüm sonuçlarında yok.
- **UV modu** (`tlUV`, o[25]): 1 **Fit per tile** (varsayılan): taşın derz düşülmüş boy/en aralığı UV 0..1 (`uvInfo[7]` =
  #(eksen min/max, dik min/max)); kesik parça dokunun kendi kısmını gösterir, rastgele kaydırma uygulanmaz, çevirme 1-u.
  Tek tahtalık dokular + MultiTexture için (Floor Generator gibi). 2 **Real size**: eski davranış (doku tekrarı = taş boyu,
  rastgele kaydırma). Doku dikey çizilmişse MultiTexture'da Rotation 90.
- **Kesik taş tek element:** bölge üçgenlerine göre kırpılan parçalar ayrı üretilir; `MT_TlWeldRange` çakışan köşeleri
  birleştirir ve parçalar arasındaki iç duvar dörtgenlerini (`MT_TlQuadKey`, ardışık hid 4/1 üçgen çifti) siler. Yoksa
  CoronaMultiMap (element başına) aynı tahtanın parçalarına farklı doku veriyordu; dörtgen silinmezse Poly'ye çevirme
  geometriyi parçalıyordu (2024 testi: 42 taş = 42 element, mesh ve poly).
- **Ayarlar** (C# adları): tlPat, tlLen, tlWid, tlScale, tlBrick (row offset min), tlBrickMax, tlMinLen, tlMinW, tlGrout,
  tlBevel, tlHeight, tlHVar, tlRotJit, tlTilt, tlRot, tlOffU, tlOffV, tlFlip, tlIDs, tlSeed, tlRandUV, tlUVFlip, tlPoly,
  tlHide, tlUV, tlLive. Varsayılanlar tek kaynakta: C# `TileDefaults` (+ Reset to Defaults). MAXScript'e `MT_Action "tlGen"`
  içinde 25 elemanlı dizi olarak geçer (sıra `MT_TileGenerate` yorumunda).

### 8.7 MultiTexture (7. sayfa, `MT_Mtx*`, `MT_MtxGenerate a`) — Corona gerekir
- **Amaç:** Max'te kanal başına birden çok haritayı rastgele dağıtan hazır araç yok → her kanal için `CoronaMultiMap`.
  **Senkron:** Corona öğeyi yalnızca (seed, element/ID/obje, öğe sayısı) ile seçer, harita içeriğine bakmaz (2024 + Corona
  render ile doğrulandı: iki ayrı MultiMap 36/36 elementte aynı sırayı seçti). Bu yüzden tüm kanalların MultiMap'leri aynı
  öğe sayısı n (= en çok görselli kanal), aynı seed ve modla kurulur; az görselli kanal sırayla tekrarlanır (1,2,1...).
  Tek görselli kanal düz `CoronaBitmap`. Eşleşme sıraya göre: liste doğal sıralanır (`NatCmp`, Wood_2 < Wood_10),
  şeritte her görselin numarası görünür.
- **Materyal:** `CoronaLegacyMtl`: `texmapDiffuse/mapAmountDiffuse`, `levelReflect`, `fresnelIor`, `texmapReflect/mapamountReflect`,
  `reflectGlossiness`, `texmapReflectGlossiness/mapamountReflectGlossiness`, `texmapBump/mapamountBump` (Strength, varsayılan 1.0).
  Normal → `CoronaNormal` (`normalMap`, `flipgreen`), B&W bump → görsel doğrudan. Veri haritaları (refl/gloss/bump):
  `CoronaBitmap.colorSpaceStr = ColorPipelineMgr.DataColorSpace` ("raw") + `gamma = 1.0`; diffuse otomatik (sRGB).
  **Gamma modunda (2024 varsayılanı) `colorSpaceStr` yok sayılır, doğrusal okumayı `gamma = 1.0` sağlar** (ölçüldü: gri 128
  varsayılan/raw → aynı, gamma 1 → belirgin parlak); OCIO modunda raw geçerli → ikisi birlikte ayarlanır.
  Roughness → `output.invert`. UV tiling → `uvwScale`. Rotation (`mtxRot` 0/90/180/270) → `wAngle` (derece, UV'de saat
  yönünde). **Corona döndürülmüş normal map'in yönlerini düzeltmez**; `CoronaNormal` önce flip sonra swap uygular:
  90 = swap + flip red, 180 = flip red + green, 270 = swap + flip green, DirectX ise green bir kez daha (XOR). 2024 + Corona
  render ile 10 durumda doğrulandı (iki ışık yönünde ortalama parlaklık imzası).
  Test görselleri .NET ile üretilmeli: Max'in `save` komutu gamma modunda değerleri değiştiriyor. Rastgeleleme: `randomizeMeshElement` / `randomizeMaterialId` /
  `randomizeInstance` (Tiles sonucu: her taş bir element; ya da Tiles'ın rastgele Material ID'leri).
- **Bağ yok:** her Generate YENİ materyal üretip seçime atar; işaret / canlı güncelleme yok (kullanıcı kararı: sonrası
  Material Editor'de damlalıkla). Ad boşsa ilk dosya adından (`MT_MtxNameFrom`: kanal sözcükleri, sayılar, 2k/4k atılır).
- **Diffuse'tan gloss / bump** (`mtxGGen`, `mtxBGen`, varsayılan açık): o kanala görsel yüklenmemişse diffuse haritası →
  tek Max `ColorCorrection` (`map`, saturation -100 = siyah beyaz, contrast 15; CoronaColorCorrect DEĞİL: contrast'ı
  farklı çalışıyor, kullanıcı Max'inkini istedi) → gloss ve bump yuvalarına AYNI örnek bağlanır
  (bump B&W olarak). Gloss varsayılanları: değer 0.65, map amount %45.
- **UI:** `ThumbStrip` (iç sınıf, Panel): sürükle-bırak (dosya/klasör), boş yere tıklama → OpenFileDialog, × / sağ tık siler,
  10'dan fazlası "+N". Küçük resimler tek arka plan iş parçacığında (`ThumbWorker`, 92px, `thumbCache`); TGA için kendi
  okuyucu (`ReadTgaThumb`, örnekleyerek), EXR/HDR/PSD/DDS yer tutucu (uzantı adı). "Texture Set" alanı (`ch = -1`)
  `ClassifyMap` ile dağıtır: normal/nrm → Bump (Normal; dx → Flip green), rough → Gloss (invert), gloss, refl/spec,
  bump/height (normal yoksa, B&W), diffuse/albedo/basecolor/col; AO/opacity/metal/mask... kullanılmaz; tanınmayan → diffuse
  (başka diffuse yoksa). Dosya alan kanalların eski listesi değiştirilir. Ayarlar: mtxName, mtxMode, mtxRot, mtxSeed, mtxTile,
  mtxView, mtxDAmt, mtxRLvl, mtxIor, mtxRAmt, mtxGloss, mtxGAmt, mtxGInv, mtxGGen, mtxBType, mtxBStr, mtxBFlip, mtxBGen (`MtxDefaultVals`;
  Reset Settings görselleri silmez).

### 8.8 Macros (8. sayfa, `MT_Mc*`)
- **Kayıt = 3ds Max'in Macro Recorder'ı.** `macroRecorder` bir WindowStream (yazılabilir, okunamaz). Record: bölmeye
  benzersiz işaret satırı (`-- MT_MACRO_<zaman>_<rastgele>`) yazılır, kaydedici `actionMan.executeAction 0 "40471"` (aç/kapa)
  ile açılır. Bölme bulunamazsa Listener açılır (`40472`). Stop: tekrar 40471, bölme metni okunur.
- **Okuma (tamamı C#'ta: `SciHas` / `SciAfter`):** bölme `MXS_Scintilla` sınıflı pencere. `OwnScintillas`: EnumWindows ile
  YALNIZCA bu sürecin (PID) üst pencereleri → EnumChildWindows + GetClassName (mesajsız). Metin `SendMessageTimeoutW`
  WM_GETTEXTLENGTH / WM_GETTEXT (Unicode, 1.5 sn zaman aşımı). **Yaşanan iki çökme:** (1) MAXScript
  `windows.getChildrenHWND 0` masaüstündeki tüm pencerelerin metnini soruyordu → render alan başka bir Max cevap veremeyince
  Max kilitlenip kapandı; (2) Scintilla metni UTF-16 veriyor, SCI_GETTEXT ile bayt sayıp yarım tampon ayırmak belleği taşırıp
  Max'i çökertti. `UIAccessor.GetWindowText` ise uzun metni kesiyor. Bu kurallara uy.
- **Kaydedicinin açık/kapalı durumu okunamıyor** (`isChecked` "?" döndü). Hiçbir satır yakalanmazsa kullanıcı uyarılır
  (zaten açıktıysa Record kapatmış, Stop açmış olur).
- **Temizleme** (`MT_McClean`): işaret / 40471 / 40472 / `MT_UIAction "mc*"` satırları ve boşlar atılır. `$Ad` ve `$'Ad'`
  referansları (`MT_McRewriteLine`, tam ad eşleşmesi: `$Object0033` ≠ `$Object003`): kayıt başında seçili obje →
  `MT_McTarget` (birden çoksa `(MT_McSel i)`), kayıtta oluşan objeler (handle > başlangıçtaki en büyük handle, handle
  sırası) → `(MT_McNew k)`. Yalnız `$` (o anki seçim) dokunulmaz.
- **Oynatma** (`MT_McRun code each lbl`): "Run on each selected object" açıksa seçili her obje için: seç, `MT_McTarget`,
  `MT_McH0` = o anki en büyük handle (MT_McNew buna göre), kod modPanel/SubObject/EditablePoly içeriyorsa `max modify mode`,
  `execute code`, sonra `subobjectLevel = 0`. Tek `undo "MaxTools Macro"`. Hata olursa durur ve kaçıncı objede olduğunu yazar.
- **MaxTools butonları da kayda girer:** kayıt sürerken `MT_UIAction` (Live ve mc* hariç) `MT_UIAction "<id>"` satırını
  bölmeye yazar; oynatırken panel değerleri o anki halinden okunur (panel açık olmalı).
- **Kütüphane:** `<plugcfg>\MaxTools_Macros\<ad>.ms` (UTF-8 BOM). Liste C# `MacroSetList`, seçili `MacroSelected`, kod
  `MacroSetCode` / `GetText "mcCode"`. **Make Button**: `macroScript MTM_<ad> category:"MaxTools Macros"` (execute → Max
  usermacros'a .mcr yazar); gövde dosyayı oynatır (`MT_McPlayFile f true`), MaxTools yüklü değilse önce panel açılır.
- **Test:** arayüzsüz Max'te 40471/40472/50001 gibi UI action'ları süreci çökertiyor → batch testinde bunlar etkisiz
  yapılır; Record/Stop gerçek Max'te denenir. Testler kullanıcının gerçek plugcfg / usermacros klasörüne yazar: sonra temizle.

### 8.9 Spline Array (9. sayfa, `MT_Sa*`) — RailClone benzeri katmanlı dizi
- **Veri:** katmanlar C#'ta (`saLayers`, `SaLayer{Rail, V}`); kontroller ortak adlı (saH, saRW...), katman seçilince
  `SaLoadPanel` değerleri yükler, değişen değer `ValueChanged → SaStore` ile seçili katmana yazılır (execDepth'te de).
  MAXScript tanımı `MT_UI.SaDef()` ile okur: `genel~katman~...`, kayıt `anahtar:değer|...` (user prop'a "=" girmesin diye
  `:`). Genel: saDetail, saCAng, saProj, saStep, saSurf(+N). Objeler handle + ad (`saObj/saAcc/saCObj/saShp` + `N`; handle
  bulunamazsa adla). `SaApply` geri yükler, `SaSetObj key handle name` pick sonucunu yazar.
- **Butonlar:** `saGen`→`MT_SaGenerate`, `saLoad`, `saRelease`, `saPickObj/Acc/CObj/Shp/Surf`→`MT_SaPick key` (pickObject),
  `saMovedLive`→`MT_SaRegenMoved`. Live: `sa*` → `saGen` (yalnızca seçili sonuç / sonucu olan seçili yol).
- **Yol:** kopya → `convertToSplineShape`, her spline `MT_SaSplinePts` (eğri segment `detail` parça, düz segment bölünmez),
  köşe = yön değişimi > saCAng (eğim değişimi dahil). Ölçüler 3B yol uzunluğuyla.
- **Rail** (`MT_SaSweep`): yol önce dikey (saH) + yatay sağa gönyeli (`MT_SaVertRight`) kaydırılır; segment çerçevesi
  dir / up (dünya Z'nin dik bileşeni) / side = dir×up; düğümde halka, gelen segment çerçevesinden açıortay düzlemine
  izdüşümle (gönye). Yüzler `[a,d,c],[c,b,a]` (CCW profil → dışa normal), köşegen gizli. Smoothing: profilin keskin
  köşeleri (>40°) grupları ayırır, yol köşesinden sonra parity ile ayrı bit seti. UV 1 = 1 m. Açık uçta kulak kırpma
  kapak (içbükey Shape profili için). Shape profili: ilk spline, shape'in yerel XY'si, pivot = yol çizgisi.
- **Köşe / uç parçaları** (build 39, `MT_SaJoints` → `MT_SaMergeJoint` → `MT_SaJointPosts`): BÜTÜN spline'ların köşe
  ve açık uç noktaları tek listede; 1cm'den yakın olanlar tek nokta (break atılmış spline'lar buluşunca eksik gelen /
  giden yön tamamlanır, yön değişimi > saCAng ise köşe olur). Köşe objesi `saCObj` (yoksa ana obje), `saCorn` köşelere,
  `saEnds` açık uçlara (ve düz buluşan kırık noktalara). Çerçeve `MT_SaJointFrame` HEP dik, yalnızca Z dönüşü:
  saCDir 1 gelen kol (varsayılan; kare dikme 90°'de iki kola oturur), 2 açıortay, 3 dünya X; ayrı dönüş `saCRot`.
  Yatay yön `MT_SaHz` (dikeye yakın segment = basamak alnı yok sayılır, komşu segmente bakılır).
- **Posts ara parçaları** (`MT_SaPosts`): yalnızca köşe/uç ARASINDA (onlara hiç girmez): Spacing (Even ise eşit bölünmüş)
  ya da Fill (önceki Posts katmanlarının ara parçaları + köşe/uç arası). Clearance aralık uçlarından uzak tutar. Çerçeve
  (`MT_SaFrame`): X yatay yol yönü (`MT_SaHzSeg`), Upright Z dünya / Follow slope eğime dik; dönüş `saRot`, aksan
  yalnızca ara parçalarda; yan ofset gönyeli. Tek parça yerleştirme `MT_SaPut`. Parça yerel bbox
  altıyla oturur; varsayılan parça (Box / Cylinder) ve Stretch Z ölçeğiyle boy alır. Yerleştirme: geçici mesh node
  (`tmpN`) dönüşümü = `inverse(kaynak.transform) * ölçek * çerçeve`, `meshop.attach out tmpN.mesh targetNode:resN
  sourceNode:tmpN deleteSourceNode:false` (**deleteSourceNode varsayılanı true: kaynağı siliyor**). 400 parça / 370k yüz
  ~0.5 sn (2026 batch).
- **Eğim / merdiven:** `MT_SaProject` yolu ~4cm aralıkla (+ düğümler) yukarıdan ışınla yüzeye indirir (saSurf ya da
  görünür tüm geometri; yol, sonuçlar, parça kaynakları, geçici node'lar hariç). Step smoothing > 0: `MT_SaStepSmooth`
  üst zarf — i'den en uzak j: aradaki hiçbir nokta kirişin üstünde değil (eğim(i,k) ≤ eğim(i,j)) ve kirişin altındaki
  boşluk ≤ tol; iki koşul koşu maksimum / minimum eğimle O(n·pencere). Merdivende burun çizgisi, iniş yönünde de
  çalışır; sahanlıkta boşluk sınırı çizgiyi zemine indirir. Sonra `MT_SaSimplify`. Posts "Drop to surface": taban yol
  noktasının 1 birim üstünden aşağı ilk yüzeye, tepe yol + saH + saLen'de kalır (boy uzar). 2026 batch testi: 10 basamak
  + sahanlık, düz çizilmiş yol → köşe dikmeleri merdiven başı / sonunda, çubuklar basamaklarda, küpeşte burun çizgisinde.
- **Sonuç:** `<yol>_Array` Editable Mesh, pivot yol pivotunda; `MT_ArraySrc` = yol handle, `MT_ArrayDef` = tanım.
  Yeniden üretimde eski sonuç modifier'sız Editable Mesh ise YERİNDE (`r.mesh = ...`; seçim / materyal / ad korunur),
  değilse yenisi adı, materyali, rengi, layer'ı alır. `MT_SaWatch`: sonucu olan yollara `when geometry/transform ...
  id:#MTSaPaths` → `MT_SaPathChanged` → C# `SaPathMoved` (saLive açıksa, fare bırakılınca) → `MT_SaRegenMoved`: her yol
  KENDİ kayıtlı tanımıyla, `undo off` (geri alma yolu değiştirir, o da yeniden üretir). Panel kapalıyken güncelleme yok.
  `#filePostOpen` ve `MT_Build`'de yeniden bağlanır.
- **Düzenlenmiş sonuç koruması** (build 40): `MT_SaEdited` = Editable Mesh değil ya da modifier'lı. Live ve
  `MT_SaRegenMoved` böyle sonucun yoluna dokunmaz; Generate düğmesi sorar (Hayır = atla). saLive varsayılan KAPALI ve
  panel açılışındaki `SaPreset(false)` Live tetiklemez (eskiden seçili sonucu presetle eziyordu).

## 9. Sahne veri sözleşmeleri

| Anahtar | Nerede | Anlam |
|---|---|---|
| `CablePoint_R<r>_<n>` | Dummy adı | Kablo rotası noktası |
| `MT_CableOrder` | user prop (nokta) | Sıra |
| `MT_C_<key>` | user prop (nokta) | Noktaya özel kablo ayarı |
| `MTCable_R<r>` | File Properties > Custom | Rota ayarları |
| `MT_CableRoute` | user prop (kablo) | Ait olduğu rota |
| `MT_TileSrc` | user prop (taş objesi) | Kaynak node handle |
| `MT_TileFaces` | user prop (taş objesi) | Kaplanan yüzler (snapshot mesh, "#{..}"; boş = tüm obje) |
| `MT_TileSet` | user prop (taş objesi) | Üretildiği panel ayarları ("tlPat:3\|tlLen:120.0cm\|...") |
| `MT_LODSrc` | user prop (LOD kopyası) | Kaynak node handle |
| `MT_ColSrc` | user prop (collision) | Kaynak node handle |
| `#MTCablePts` | change handler id | Kablo noktası taşıma izleme |
| `MT_ArraySrc` | user prop (Spline Array sonucu) | Yol node handle |
| `MT_ArrayDef` | user prop (Spline Array sonucu) | Üretildiği tanım (`SaDef` biçimi) |
| `#MTSaPaths` | change handler id | Spline Array yol düzenleme izleme |

## 10. Test altyapısı

- `dev\check.ps1`: çift tanım, ileri referans (global bildirilmemiş), tanımsız `MT_` adı, fonksiyon içi büyük/küçük
  harf çakışması, anahtar kelime değişken, parantez dengesi, `Btn(c, ..., "id"` ↔ `MT_Action` eşlemesi (ilk 8000
  karakter), C# CodeDom derlemesi, sürüm etiketi = build, BOM.
- **C# arayüz testi:** `csc.exe` (Framework64 v4) ile küçük harness (`MTForm` oluştur, `Build`, `ShowWith(0,..)`,
  `DrawToBitmap` → png, reflection ile `OnClick/OnMouseDown`). Köprü yokken komutlar `MTForm.TestLog`'a düşer.
- **MAXScript testi (Max 2026 arayüzsüz):** `"C:\Program Files\Autodesk\3ds Max 2026\3dsmaxbatch.exe" test.ms`.
  Desen: test betiği `MaxTools.ms`'den ilgili bloğu (fn ... arası) okuyup stub'larla (`MaxTools_Status` dosyaya yazar,
  `MT_UIAlive = false`) birleştirir, sonucu dosyaya yazar. Viewport/arayüz gerektiren şeyler (pickPoint, change
  handler tetiklenmesi, gizmo, matcap) burada test edilemez → kullanıcı Max'te dener.
- Render ile görsel kontrol: batch'te `render camera:... outputfile:... vfb:false` (scanline). **Corona render yalnızca
  Max 2024 batch'inde açılır** (`...\3ds Max 2024\3dsmaxbatch.exe`); 2026'da "Unable to open renderer".
- .NET 8 derleme kontrolü: batch'te `CSharpCompilationHelper.Compile`.

## 11. Yayın süreci

- Değişiklikler yerelde birikir; kullanıcı "yayınla / pushla / commit edelim" deyince:
  `MT_Version`+`MT_BuildNum` (Edit aracıyla!) → `README.txt` (başlık sürümü + özellik listesi) → `version.json`
  (version, build, notes İngilizce, yeni dosyalar `files`'a) → `check.ps1` → commit (mesaj sonu
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; mesajı BOM'suz dosyadan `git commit -F`).
- Push'u kullanıcı **GitHub Desktop → Push origin** ile yapar (komut satırında kimlik yok). Sonra kontrol:
  `git ls-remote origin refs/heads/main` + raw `version.json` (CDN birkaç dakika gecikebilir).
- Elle dağıtım gerekirse: zip (MaxTools.ms, UI.cs, Packer.cs, SideBar, Install, Uninstall, README, icons\).

## 12. Geri çekilen / reddedilen

- **Matcap / Zebra viewport shader'ları** (DX11 .fx + DirectX_9_Shader, kök düğümde materyal saklama): yapıldı, kullanıcı
  beğenmedi, tamamen kaldırıldı. Kullanıcı istemedikçe tekrar önerme.

## 13. Fikir listesi (konuşulmuş, yapılmadı)

Model Doktoru (n-gon, ters normal, isolated vertex, ölçek, eksik UV + tek tıkla düzeltme), hızlı ayna, scatter,
toplu FBX export, polycount paneli, kamera yöneticisi / clay render, özel koyu kaydırma çubuğu, Reset UVs, Tiles:
kavisli yüzey (yüzey UV'si ile), derz boy/en ayrı, preset kaydet/yükle; kablolar başka kabloların üstüne yatsın; MultiTexture:
seçili materyalden ayarları / görselleri panele geri yükleme, diffuse renk varyasyonu (MultiMap hueRandom / gammaRandom),
opacity / displacement kanalları.
