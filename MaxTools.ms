-- =========================================
-- MaxTools v4.2
-- Hızlı modelleme araçları paketi
-- =========================================

global MT_UI, MT_UIAsm, MT_UIAsmStamp
global MT_Version = "v5.0  ·  build 44"
-- Online güncelleme: GitHub'daki version.json'daki build bu sayıdan büyükse güncelleme önerilir
global MT_BuildNum = 44
global MT_UpdateBase = "https://raw.githubusercontent.com/ktycnpkcn/Max-Tools/main/"
global MT_OnUIEvent
global MT_UFind
global MT_UVMapCache
global MT_ShellPositions, MT_ScalePts, MT_RotatePts, MT_Pts2D, MT_InflateRects, MT_PickPts, MT_FlipY
global MT_PackerObj, MT_PackerStamp
-- Panelden canlı güncelleme ("<id>Live" eylemleri): true iken onay pencereleri açılmaz
global MT_LiveRun = false
global MT_CableWatch   -- kablo noktası izleme (liste yenilemeden önce tanımlı değil: ileri referans)

-- Teşhis notları scriptin yanındaki MaxTools_diag.txt dosyasına yazılır
global MT_ScriptDir = try (getFilenamePath (getThisScriptFilename())) catch (getDir #temp + "\\")
fn MT_DiagWrite txt =
(
    try
    (
        local diagFile = MT_ScriptDir + "MaxTools_diag.txt"
        local f = openFile diagFile mode:"a"
        if f == undefined do f = createFile diagFile
        format "%\n" txt to:f
        close f
    )
    catch()
)

-- C# kaynağını bellekte derler; Assembly ya da undefined döndürür (hatalar MaxTools_diag.txt'ye).
-- 3ds Max 2026+ (.NET 8): CodeDom yok -> Autodesk'in CSharpUtilities.CSharpCompilationHelper'ı (Max'te yüklü
-- tüm assembly'leri kendisi referanslar; tanım kaynağın başına #define olarak eklenir).
-- Eski sürümler (.NET Framework): CodeDom. defs: "MAXFORM" gibi tek tanım ya da "", refs: CodeDom referansları.
fn MT_CompileCS code defs refs tag =
(
    local asm = undefined
    local helper = try (dotNetClass "CSharpUtilities.CSharpCompilationHelper") catch undefined
    if helper != undefined then
    (
        try (asm = helper.Compile ((if defs != "" then "#define " + defs + "\n" else "") + code) #())
        catch (MT_DiagWrite (tag + " compile failed (" + defs + "): " + (getCurrentException()) as string))
    )
    else
    (
        try
        (
            local provider = dotNetObject "Microsoft.CSharp.CSharpCodeProvider"
            local cparams = dotNetObject "System.CodeDom.Compiler.CompilerParameters"
            for rf in refs do cparams.ReferencedAssemblies.Add rf
            if defs != "" do cparams.CompilerOptions = "/define:" + defs
            cparams.GenerateInMemory = true
            cparams.GenerateExecutable = false
            local cr = provider.CompileAssemblyFromSource cparams #(code)
            if cr.Errors.HasErrors then
            (
                for ei = 0 to cr.Errors.Count - 1 do
                    try (MT_DiagWrite (tag + " compile error (" + defs + "): " + (cr.Errors.item[ei]).ToString())) catch()
            )
            else asm = cr.CompiledAssembly
        )
        catch (MT_DiagWrite (tag + " compile failed (" + defs + "): " + (getCurrentException()) as string))
    )
    asm
)

-- Önceki sürümleri kapat (eski MAXScript/.NET arayüz kalıntıları dahil)
try (MT_UI.Close()) catch()
try (MT_Timer.Stop()) catch()
try (MT.form.Close()) catch()
try (destroyDialog MaxTools_Main) catch()
try (destroyDialog MaxToolsUI) catch()

fn MT_Ini = getDir #plugcfg + "\\MaxTools.ini"

-- =========================================
-- DURUM ÇUBUĞU (C# arayüzüne yazar)
-- =========================================
fn MT_UIAlive = (MT_UI != undefined and (try (MT_UI.Alive()) catch false))

fn MaxTools_Status msg type:#info =
(
    if MT_UIAlive() do
    (
        local code = case type of
        (
            #ok:    1
            #warn:  2
            #error: 3
            #busy:  4
            default: 0
        )
        try (MT_UI.SetStatus msg code) catch()
    )
)

-- Birimli uzunluk okur ("1.5cm", "1,5 cm", "12mm", "0.3" = görüntü birimi) -> sistem birimi; geçersizse def.
-- units.decodeValue Türkçe Windows'ta ondalığı yanlış okuyor ("1.5cm" -> 1, "0.4cm" -> 0): sayı burada okunur,
-- Max'ten yalnızca birim çarpanı ("1cm") alınır.
fn MT_DecodeLen s def =
(
    local str = trimLeft (trimRight (substituteString (s as string) "," "."))
    local i = 1
    while i <= str.count and (findString "0123456789.-+" str[i]) != undefined do i += 1
    local v = (substring str 1 (i - 1)) as float
    if v == undefined then def
    else
    (
        local f = try (units.decodeValue ("1" + (trimLeft (substring str i -1)))) catch undefined
        if f == undefined or f <= 0 then def else v * f
    )
)

fn MaxTools_Progress pct =
(
    if MT_UIAlive() do try (MT_UI.SetProgress (pct as float)) catch()
)

-- =========================================
-- ARAÇLAR: MODELLEME
-- =========================================
fn MT_Explode obj =
(
    if (classOf obj != Editable_Poly) do convertTo obj Editable_Poly

    local totalFaces = polyop.getNumFaces obj
    local currentFaces = #{1..totalFaces}
    local count = 0

    while not currentFaces.isEmpty do
    (
        local faceArr = currentFaces as array
        if faceArr.count == 0 do exit

        local elemFaces = polyop.getElementsUsingFace obj faceArr[1]

        if elemFaces.numberset == currentFaces.numberset then exit
        else
        (
            local newName = uniqueName (obj.name + "_part_")
            polyop.detachFaces obj elemFaces asNode:true name:newName
            local newNode = getNodeByName newName
            if newNode != undefined do centerPivot newNode
            count += 1
        )

        currentFaces = #{1..(polyop.getNumFaces obj)}
        local perc = ((totalFaces - currentFaces.numberset) as float / totalFaces as float) * 100.0
        MaxTools_Progress perc
        MaxTools_Status ("Detach  ·  Detaching... %" + (perc as integer) as string) type:#busy
        windows.processPostedMessages()
    )

    centerPivot obj
    count
)

fn MT_Detach =
(
    if selection.count == 0 then MaxTools_Status "Detach  ·  Please select an object." type:#warn
    else if selection.count > 1 then MaxTools_Status "Detach  ·  Please select only ONE object." type:#warn
    else
    (
        local selObj = selection[1]
        MaxTools_Status "Detach  ·  Preparing (this may take a while)..." type:#busy
        undo "Detach Elements" on
        (
            local n = MT_Explode selObj
            MaxTools_Progress 100
            MaxTools_Status ("Detach  ·  " + n as string + " parts detached.") type:#ok
        )
    )
)

fn MT_ClipPath = getDir #temp + "\\max_clipboard_tool.max"

fn MT_Copy =
(
    if selection.count > 0 then
    (
        MaxTools_Status "Copy  ·  Copying..." type:#busy
        windows.processPostedMessages()
        saveNodes selection (MT_ClipPath()) quiet:true
        MaxTools_Status ("Copy  ·  " + selection.count as string + " objects copied to clipboard.") type:#ok
    )
    else MaxTools_Status "Copy  ·  Select objects to copy." type:#warn
)

fn MT_Paste =
(
    if doesFileExist (MT_ClipPath()) then
    (
        MaxTools_Status "Paste  ·  Pasting..." type:#busy
        windows.processPostedMessages()
        mergeMAXFile (MT_ClipPath()) #select #autoRenameDups #renameMtlDups quiet:true
        MaxTools_Status "Paste  ·  Pasted successfully." type:#ok
    )
    else MaxTools_Status "Paste  ·  Clipboard is empty." type:#warn
)

fn MT_Group =
(
    if selection.count > 1 then
    (
        undo "Quick Group" on
        (
            local newName = uniqueName "QuickGroup_"
            local g = group selection name:newName
            -- Yeni grubu seç (yoksa sahnede ayrıca tıklamak gerekiyordu)
            if g != undefined do select g
            MaxTools_Status ("Group  ·  " + newName + " created and selected.") type:#ok
        )
    )
    else if selection.count == 1 then MaxTools_Status "Group  ·  Select at least 2 objects." type:#warn
    else MaxTools_Status "Group  ·  Please select objects." type:#warn
)

fn MT_Attach =
(
    local validObjs = for o in selection where (superClassOf o == GeometryClass or superClassOf o == shape) collect o
    if validObjs.count > 0 then
    (
        MaxTools_Status "Merge  ·  Merging, please wait..." type:#busy
        windows.processPostedMessages()
        undo "Quick Attach" on
        (
            local baseObj = validObjs[1]
            if classOf baseObj != Editable_Poly do convertTo baseObj Editable_Poly
            for i = 2 to validObjs.count do
            (
                local obj = validObjs[i]
                if isValidNode obj do
                (
                    if classOf obj != Editable_Poly do convertTo obj Editable_Poly
                    polyop.attach baseObj obj
                )
            )
            centerPivot baseObj
            select baseObj
        )
        MaxTools_Status "Merge  ·  Merged into one object and centered." type:#ok
    )
    else MaxTools_Status "Merge  ·  No valid geometry in selection." type:#warn
)

-- ----- Spline attach / detach -----
fn MT_SelShapes = (for o in selection where superClassOf o == Shape and not (isGroupHead o) collect o)

-- Seçili shape'leri ilkinde birleştirir (Editable Spline), pivotu ortalar
fn MT_SplineAttach =
(
    local shps = MT_SelShapes()
    if shps.count < 2 then MaxTools_Status "Splines  ·  Select at least 2 shapes." type:#warn
    else
    (
        local base = shps[1]
        undo "Attach Splines" on
        (
            convertToSplineShape base
            for i = 2 to shps.count do
            (
                convertToSplineShape shps[i]
                addAndWeld base shps[i] -1   -- kaynak shape silinir, uçlar kaynaşmaz
            )
            updateShape base
            centerPivot base
            select base
        )
        MaxTools_Status ("Splines  ·  " + shps.count as string + " shapes attached into " + base.name + ".") type:#ok
    )
)

-- Her ayrı spline'ı kendi objesine ayırır (kopyalayıp diğer spline'ları siler: renderable ayarları ve materyal korunur)
fn MT_SplineDetach =
(
    local shps = MT_SelShapes()
    if shps.count == 0 then MaxTools_Status "Splines  ·  Please select shapes." type:#warn
    else
    (
        local made = #(), skipped = 0
        undo "Detach Splines" on
        (
            for o in shps do
            (
                convertToSplineShape o
                local n = numSplines o
                if n < 2 then skipped += 1
                else
                (
                    for k = 1 to n do
                    (
                        local c = copy o
                        c.name = uniqueName (o.name + "_spline_")
                        for d = n to 1 by -1 where d != k do deleteSpline c d
                        updateShape c
                        centerPivot c
                        append made c
                    )
                    delete o
                )
            )
            if made.count > 0 do select made
        )
        local msg = "Splines  ·  " + made.count as string + " spline object(s) created"
        if skipped > 0 do msg += ", " + skipped as string + " shape(s) already had a single spline"
        MaxTools_Status (msg + ".") type:(if made.count > 0 then #ok else #warn)
    )
)

fn MT_Ref =
(
    local imgPath = getOpenFileName caption:"Select Reference Image" types:"Image Files (*.jpg;*.jpeg;*.png;*.bmp;*.tif)|*.jpg;*.jpeg;*.png;*.bmp;*.tif|All Files (*.*)|*.*|"
    if imgPath != undefined do
    (
        local bmp = openBitmap imgPath
        if bmp != undefined then
        (
            local w = bmp.width as float
            local h = bmp.height as float
            close bmp
            local pLength = 100.0
            local pWidth = pLength * (w / h)
            local refPlane
            undo "Add Reference Image" on
            (
                refPlane = Plane length:pLength width:pWidth lengthsegs:1 widthsegs:1 pos:[0,0,0]
                refPlane.name = uniqueName "Reference_Image_"
                local bmpTex = Bitmaptexture filename:imgPath
                local mat
                if classOf PhysicalMaterial != undefined then
                (
                    mat = PhysicalMaterial name:(refPlane.name + "_Mat")
                    mat.base_color_map = bmpTex
                    mat.roughness = 1.0
                )
                else
                (
                    mat = Standard name:(refPlane.name + "_Mat")
                    mat.diffuseMap = bmpTex
                )
                refPlane.material = mat
                showTextureMap mat bmpTex on
                select refPlane
            )
            MaxTools_Status ("Reference  ·" + refPlane.name + " added.") type:#ok
        )
        else MaxTools_Status "Reference  ·  Error: could not read image." type:#error
    )
)

-- =========================================
-- ARAÇLAR: ZEMİNE OTURT
-- Gruplar tek obje gibi davranır: en dıştaki grup başı taşınır, en alt nokta tüm üyelerden hesaplanır.
-- =========================================

-- Grup üyesiyse en dıştaki KAPALI grup başına çıkar.
-- Grup Open ile açıldıysa içindeki objeler kendi başına taşınır (açık grubun başında durulur).
fn MT_GroupRoot n =
(
    local r = n
    while r.parent != undefined and (isGroupMember r) and not (isOpenGroupHead r.parent) do r = r.parent
    r
)

-- Ebeveyn zincirinde listedeki bir düğüm var mı (varsa onunla birlikte zaten taşınır)
fn MT_HasAncestorIn n nodeList =
(
    local p = n.parent
    local found = false
    while p != undefined and not found do
    (
        if (findItem nodeList p) > 0 do found = true
        p = p.parent
    )
    found
)

-- Birimin (tek obje ya da tüm grup) görünür geometrileri
fn MT_UnitGeometry root =
(
    local geos = #()
    local stack = #(root)
    while stack.count > 0 do
    (
        local n = stack[stack.count]
        deleteItem stack stack.count
        if superClassOf n == GeometryClass and not (isGroupHead n) and not n.isHidden do append geos n
        if isGroupHead n do
            for ch in n.children where (isGroupMember ch) do append stack ch
    )
    geos
)

-- Geometrilerin dünya uzayındaki ortak sınır kutusu: #(min, max)
fn MT_UnitBounds geos =
(
    local mnx = 1e30, mny = 1e30, mnz = 1e30, mxx = -1e30, mxy = -1e30, mxz = -1e30
    for g in geos do
    (
        local bb = nodeGetBoundingBox g (matrix3 1)
        mnx = amin mnx bb[1].x; mny = amin mny bb[1].y; mnz = amin mnz bb[1].z
        mxx = amax mxx bb[2].x; mxy = amax mxy bb[2].y; mxz = amax mxz bb[2].z
    )
    #([mnx, mny, mnz], [mxx, mxy, mxz])
)

-- Birimin altındaki en yüksek yüzeyin Z'si (taban izdüşümünde 5x5 noktadan aşağı ışın); yoksa undefined
fn MT_SurfaceBelow geos ubounds =
(
    local mn = ubounds[1], mx = ubounds[2]
    local startZ = mn.z + 0.001 * (amax 1.0 (mx.z - mn.z))
    local cands = for o in geometry where not o.isHidden and (findItem geos o) == 0 and \
                  o.min.z < startZ and o.max.x >= mn.x and o.min.x <= mx.x and o.max.y >= mn.y and o.min.y <= mx.y collect o
    local best = undefined
    for i = 0 to 4 do for j = 0 to 4 do
    (
        local px = mn.x + (mx.x - mn.x) * i / 4.0
        local py = mn.y + (mx.y - mn.y) * j / 4.0
        local downRay = ray [px, py, startZ] [0, 0, -1]
        for o in cands do
        (
            local hit = intersectRay o downRay
            if hit != undefined and hit.pos.z <= startZ do
                if best == undefined or hit.pos.z > best do best = hit.pos.z
        )
    )
    best
)

-- mode 1: dünya zemini (Z=0), mode 2: altındaki yüzey
fn MT_DropToGround mode =
(
    if selection.count == 0 then MaxTools_Status "Ground  ·  Please select objects or groups." type:#warn
    else
    (
        local roots = #()
        for o in selection do appendIfUnique roots (MT_GroupRoot o)
        roots = for rt in roots where not (MT_HasAncestorIn rt roots) collect rt

        local moved = 0, skipped = 0
        undo "Drop to Ground" on
        (
            for rt in roots do
            (
                local geos = MT_UnitGeometry rt
                if geos.count == 0 then skipped += 1
                else
                (
                    local ub = MT_UnitBounds geos
                    local targetZ = if mode == 2 then MT_SurfaceBelow geos ub else 0.0
                    if targetZ == undefined then skipped += 1
                    else
                    (
                        move rt [0, 0, targetZ - ub[1].z]
                        moved += 1
                    )
                )
            )
        )
        local msg = "Ground  ·  " + moved as string + " object(s)/group(s) dropped" + (if mode == 2 then " onto surfaces below" else " to Z=0")
        if skipped > 0 do msg += ", " + skipped as string + " skipped" + (if mode == 2 then " (nothing below)" else "")
        MaxTools_Status (msg + ".") type:(if moved == 0 then #warn else #ok)
    )
)

-- =========================================
-- ARAÇLAR: GRUP (Ungroup / Open / Open Recursively / Close)
-- =========================================
-- Seçimdeki en dıştaki grup başları (iç içe seçilmiş başlar tekrar sayılmaz)
fn MT_TopHeads =
(
    local hs = for o in selection where isGroupHead o collect o
    for h in hs where not (MT_HasAncestorIn h hs) collect h
)

fn MT_Ungroup =
(
    local heads = MT_TopHeads()
    if heads.count == 0 then MaxTools_Status "Group  ·  Please select a group." type:#warn
    else
    (
        local kids = #()
        undo "Ungroup" on
        (
            for h in heads do
            (
                for c in h.children do append kids c
                ungroup h
            )
            kids = for k in kids where isValidNode k collect k
            select kids
        )
        MaxTools_Status ("Group  ·  " + heads.count as string + " group(s) ungrouped, " + kids.count as string + " object(s) selected.") type:#ok
    )
)

-- Attach / Detach: Max'in kendi Group > Attach / Detach komutları (aynı davranış)
fn MT_GroupAttach =
(
    if selection.count == 0 then MaxTools_Status "Group  ·  Select the objects to add, then pick a group." type:#warn
    else
    (
        MaxTools_Status "Group  ·  Click the group to attach to in a viewport (right-click to cancel)." type:#busy
        max group attach
    )
)

fn MT_GroupDetach =
(
    local n = (for o in selection where isGroupMember o collect o).count
    if n == 0 then MaxTools_Status "Group  ·  Open the group and select the objects to detach." type:#warn
    else
    (
        max group detach
        local left = (for o in selection where isGroupMember o collect o).count
        MaxTools_Status ("Group  ·  " + (n - left) as string + " object(s) detached" + \
                         (if left > 0 then " (open the group first to detach its objects)." else ".")) type:(if left < n then #ok else #warn)
    )
)

-- İç (alt) grupları açar / kapatır; dıştaki grup Max'in kendi komutuyla açılıp kapanır
-- (setGroupOpen yalnızca bayrağı değiştiriyor, pembe grup kutusu çizilmiyordu)
fn MT_OpenNested h =
(
    local n = 0
    for c in h.children where isGroupHead c do
    (
        if not (isOpenGroupHead c) do (setGroupOpen c true; n += 1)
        n += MT_OpenNested c
    )
    n
)

fn MT_CloseNested h =
(
    for c in h.children where isGroupHead c do
    (
        MT_CloseNested c
        if isOpenGroupHead c do setGroupOpen c false
    )
)

fn MT_GroupOpen recursive =
(
    local heads = MT_TopHeads()
    if heads.count == 0 then MaxTools_Status "Group  ·  Please select a closed group." type:#warn
    else
    (
        local n = 0
        for h in heads where not (isOpenGroupHead h) do n += 1
        if recursive do for h in heads do n += MT_OpenNested h
        select heads
        max group open
        MaxTools_Status ("Group  ·  " + n as string + " group(s) opened" + (if recursive then " (including nested groups)." else ".")) type:(if n > 0 then #ok else #info)
    )
)

fn MT_GroupClose =
(
    -- Seçili objelerin içinde bulunduğu en dıştaki açık grup
    local heads = #()
    for o in selection do
    (
        local top = undefined
        local p = if isGroupHead o then o else o.parent
        while p != undefined and isGroupHead p do
        (
            if isOpenGroupHead p do top = p
            p = p.parent
        )
        if top != undefined do appendIfUnique heads top
    )
    if heads.count == 0 then MaxTools_Status "Group  ·  Select an open group or an object inside it." type:#warn
    else
    (
        for h in heads do MT_CloseNested h
        select heads
        max group close
        MaxTools_Status ("Group  ·  " + heads.count as string + " group(s) closed and selected.") type:#ok
    )
)

-- =========================================
-- ARAÇLAR: UVW MAP (hazır tip ve boyut)
-- Üstte zaten UVW Map varsa yenisi eklenmez, o güncellenir (hazır ayarlar hızlıca denenebilsin).
-- =========================================
-- mapType: 1 Box, 2 Planar, 3 Cylinder, 4 Sphere. size: görüntü birimiyle (UVW Map panelindeki gibi)
fn MT_ApplyUVWMap mapType size =
(
    local geos = for o in selection where superClassOf o == GeometryClass and not (isGroupHead o) collect o
    if geos.count == 0 then MaxTools_Status "UVW Map  ·  Please select geometry." type:#warn
    else
    (
        local sz = MT_DecodeLen size undefined
        if sz == undefined or sz <= 0 do sz = size as float
        local mt = (#(4, 0, 1, 2))[mapType]
        local typeName = (#("Box", "Planar", "Cylinder", "Sphere"))[mapType]
        local added = 0, updated = 0
        undo "UVW Map Preset" on
        (
            for o in geos do
            (
                local m = undefined
                if o.modifiers.count > 0 and classOf o.modifiers[1] == Uvwmap then (m = o.modifiers[1]; updated += 1)
                else (m = Uvwmap(); addModifier o m; added += 1)
                m.maptype = mt
                m.length = sz
                m.width = sz
                m.height = sz
                m.utile = 1.0
                m.vtile = 1.0
                m.wtile = 1.0
                try (m.realWorldMapSize = false) catch()
            )
        )
        local msg = "UVW Map  ·  " + typeName + " " + size as string + " applied to " + geos.count as string + " object(s)"
        if updated > 0 do msg += " (" + updated as string + " existing UVW Map updated)"
        MaxTools_Status (msg + ".") type:#ok
    )
)

-- =========================================
-- ARAÇLAR: PIVOT (sınır kutusuna göre konumlandırma)
-- Dünya eksenli sınır kutusu kullanılır ("alt" her zaman yere en yakın taraf). Gruplar bir bütün sayılır;
-- inGroups açıksa grup içindeki her obje (ve alt grup) kendi kutusuna göre ayrıca ayarlanır.
-- =========================================
-- Grup başının altındaki tüm üyeler (iç içe gruplar dahil)
fn MT_GroupDescendants head =
(
    local res = #()
    local stack = #(head)
    while stack.count > 0 do
    (
        local n = stack[stack.count]
        deleteItem stack stack.count
        for ch in n.children where isGroupMember ch do (append res ch; append stack ch)
    )
    res
)

-- p: #(x, y, z) her biri -1 min, 0 orta, 1 max. worldZero: pivotu dünya merkezine al.
-- localSpace: kutu objenin kendi eksenlerinde (döndürülmüş objenin kendi hatları); değilse dünya eksenli kutu.
fn MT_PivotTarget n p worldZero localSpace =
(
    if worldZero then [0, 0, 0]
    else
    (
        local tm = if localSpace then n.transform else (matrix3 1)
        local mn = undefined, mx = undefined
        if isGroupHead n then
        (
            -- Grup başının kendi kutusu güvenilir değil: üyelerin ortak kutusu
            for m in (MT_GroupDescendants n) where not (isGroupHead m) do
            (
                local bb = nodeGetBoundingBox m tm
                if mn == undefined then (mn = bb[1]; mx = bb[2])
                else
                (
                    mn.x = amin mn.x bb[1].x; mn.y = amin mn.y bb[1].y; mn.z = amin mn.z bb[1].z
                    mx.x = amax mx.x bb[2].x; mx.y = amax mx.y bb[2].y; mx.z = amax mx.z bb[2].z
                )
            )
        )
        if mn == undefined do
        (
            local bb = nodeGetBoundingBox n tm
            mn = bb[1]; mx = bb[2]
        )
        local c = (mn + mx) / 2.0
        local q = [(if p[1] < 0 then mn.x else if p[1] > 0 then mx.x else c.x), \
                   (if p[2] < 0 then mn.y else if p[2] > 0 then mx.y else c.y), \
                   (if p[3] < 0 then mn.z else if p[3] > 0 then mx.z else c.z)]
        q * tm
    )
)

-- xy: 1..9 (üstten bakış, satır satır: arka-sol ... ön-sağ), z: 1 üst, 2 orta, 3 alt
fn MT_SetPivots xy z inGroups worldZero localSpace =
(
    local units = #()
    for o in selection do appendIfUnique units (MT_GroupRoot o)
    units = for u in units where not (MT_HasAncestorIn u units) collect u
    if units.count == 0 then MaxTools_Status "Pivot  ·  Please select objects or groups." type:#warn
    else
    (
        local col = mod (xy - 1) 3, row = (xy - 1) / 3
        local p = #((col as integer) - 1, 1 - row, (#(1, 0, -1))[z])
        local nObj = 0, nGrp = 0, nInner = 0
        undo "Set Pivot" on
        (
            for u in units do
            (
                -- Önce grup içindekiler, grup başı en son
                if isGroupHead u and inGroups do
                    for m in (MT_GroupDescendants u) do (m.pivot = MT_PivotTarget m p worldZero localSpace; nInner += 1)
                u.pivot = MT_PivotTarget u p worldZero localSpace
                if isGroupHead u then nGrp += 1 else nObj += 1
            )
        )
        -- Move gizmo'su eski pivotta kalıyordu: seçimi tazele ve tamamen yeniden çiz
        local sel = selection as array
        clearSelection()
        select sel
        completeRedraw()
        local posTxt = if worldZero then "world origin" else \
            ((#("Left", "Center", "Right"))[(col as integer) + 1] + " / " + (#("Back", "Center", "Front"))[row + 1] + " / " + (#("Top", "Middle", "Bottom"))[z] + \
             (if localSpace then " (local)" else " (world)"))
        local msg = "Pivot  ·  " + posTxt + ": " + nObj as string + " object(s), " + nGrp as string + " group(s)"
        if nInner > 0 do msg += ", " + nInner as string + " object(s) inside groups"
        MaxTools_Status (msg + ".") type:#ok
    )
)

-- =========================================
-- ARAÇLAR: INSTANCE (kaynak objeyle değiştir)
-- Hedeflerin objesi kaynağın instance'ı olur (modifier'lar dahil); konum/dönüş/ölçek korunur. Işıklarda da çalışır.
-- =========================================
global MT_InstSource

fn MT_InstShowSource =
(
    if MT_UIAlive() do
    (
        local txt = if MT_InstSource != undefined and isValidNode MT_InstSource then ("Source:  " + MT_InstSource.name) \
                    else "Source:  none (select one object, Pick Source)"
        try (MT_UI.SetLabelText "instSrc" txt) catch()
    )
)

fn MT_InstPickSource =
(
    if selection.count != 1 then MaxTools_Status "Instances  ·  Select exactly one object as the source." type:#warn
    else
    (
        MT_InstSource = selection[1]
        MT_InstShowSource()
        MaxTools_Status ("Instances  ·  Source: " + MT_InstSource.name + ". Now select the objects to replace and press Make Instances.") type:#ok
    )
)

fn MT_MakeInstances copyMat =
(
    local src = MT_InstSource
    if src == undefined or not (isValidNode src) then
    (
        MT_InstSource = undefined
        MT_InstShowSource()
        MaxTools_Status "Instances  ·  Pick a source object first." type:#warn
    )
    else
    (
        local targets = for o in selection where o != src and not (isGroupHead o) collect o
        if targets.count == 0 then MaxTools_Status "Instances  ·  Select the objects to replace (the source may stay selected)." type:#warn
        else
        (
            local done = 0, skipped = 0, already = 0
            undo "Make Instances" on
            (
                for t in targets do
                (
                    if superClassOf t != superClassOf src then skipped += 1
                    else if areNodesInstances t src then already += 1
                    else
                    (
                        instanceReplace t src
                        -- Kaynağın materyali yoksa hedefinkine dokunma (yanlışlıkla silinmesin)
                        if copyMat and src.material != undefined do t.material = src.material
                        done += 1
                    )
                )
            )
            redrawViews()
            local msg = "Instances  ·  " + done as string + " object(s) are now instances of " + src.name
            if already > 0 do msg += ", " + already as string + " already were"
            if skipped > 0 do msg += ", " + skipped as string + " skipped (different type, e.g. light vs. geometry)"
            MaxTools_Status (msg + ".") type:(if done > 0 then #ok else #warn)
        )
    )
)

-- Seçili objenin (yoksa kaynağın) tüm instance'larını seçer
fn MT_SelectInstances =
(
    local src = if selection.count > 0 then selection[1] else MT_InstSource
    if src == undefined or not (isValidNode src) then MaxTools_Status "Instances  ·  Select an object first." type:#warn
    else
    (
        local inst = #()
        InstanceMgr.GetInstances src &inst
        select inst
        MaxTools_Status ("Instances  ·  " + inst.count as string + " instance(s) of " + src.name + " selected.") type:#ok
    )
)

-- =========================================
-- ARAÇLAR: RASTGELE MATERYAL ID / WIRECOLOR
-- =========================================
-- Editable Poly (taban obje): her elemente rastgele ID; dönüş: element sayısı
fn MT_RandIDsPolyElements p maxId =
(
    local nf = polyop.getNumFaces p
    local done = #{}
    done.count = nf
    local n = 0
    for f = 1 to nf where not done[f] do
    (
        local el = polyop.getElementsUsingFace p #{f}
        polyop.setFaceMatID p el (random 1 maxId)
        done += el
        n += 1
    )
    n
)

-- Editable Mesh (modifier'sız): her elemente rastgele ID
fn MT_RandIDsMeshElements o maxId =
(
    local nf = o.numfaces
    local done = #{}
    done.count = nf
    local n = 0
    for f = 1 to nf where not done[f] do
    (
        local el = meshop.getElementsUsingFace o #{f}
        local id = random 1 maxId
        for g in el do setFaceMatID o g id
        done += el
        n += 1
    )
    update o
    n
)

-- mode: 1 her element, 2 her obje. Poly/Mesh dışındaki objelere Material modifier eklenir (obje tipi değişmez).
fn MT_RandomMatIDs mode maxId =
(
    local geos = for o in selection where superClassOf o == GeometryClass and not (isGroupHead o) collect o
    if geos.count == 0 then MaxTools_Status "Material ID  ·  Please select geometry." type:#warn
    else
    (
        local nElem = 0, nObj = 0, nMod = 0
        undo "Random Material IDs" on
        (
            for o in geos do
            (
                local isPoly = classOf o.baseObject == Editable_Poly
                local isMesh = classOf o == Editable_mesh
                if isPoly then
                (
                    if mode == 1 then nElem += MT_RandIDsPolyElements o.baseObject maxId
                    else (polyop.setFaceMatID o.baseObject #{1..(polyop.getNumFaces o.baseObject)} (random 1 maxId); nObj += 1)
                )
                else if isMesh then
                (
                    if mode == 1 then nElem += MT_RandIDsMeshElements o maxId
                    else
                    (
                        local id = random 1 maxId
                        for f = 1 to o.numfaces do setFaceMatID o f id
                        update o
                        nObj += 1
                    )
                )
                else
                (
                    local mm = Materialmodifier()
                    mm.materialID = random 1 maxId
                    addModifier o mm
                    nMod += 1
                )
            )
        )
        redrawViews()
        local parts = #()
        if nElem > 0 do append parts (nElem as string + " element(s)")
        if nObj > 0 do append parts (nObj as string + " object(s)")
        if nMod > 0 do append parts (nMod as string + " object(s) via Material modifier")
        local txt = ""
        for i = 1 to parts.count do txt += (if i > 1 then ", " else "") + parts[i]
        MaxTools_Status ("Material ID  ·  Random IDs 1-" + maxId as string + ": " + txt + ".") type:#ok
    )
)

-- Okunaklı rastgele renk (çok koyu / çok parlak değil)
fn MT_RandomColor =
(
    local c = color 200 100 100
    c.h = random 0.0 255.0
    c.s = random 110.0 200.0
    c.v = random 150.0 235.0
    c
)

-- scope: 1 seçim, 2 tüm sahne. byGroup: bir grubun içindekiler aynı rengi alır
fn MT_RandomWirecolor scope byGroup =
(
    local src = if scope == 2 then (objects as array) else (selection as array)
    src = for o in src where not (isGroupHead o) collect o
    if src.count == 0 then MaxTools_Status ("Wirecolor  ·  " + (if scope == 2 then "The scene is empty." else "Please select objects.")) type:#warn
    else
    (
        local heads = #(), cols = #()
        undo "Random Wirecolor" on
        (
            for o in src do
            (
                local c = undefined
                if byGroup and isGroupMember o and o.parent != undefined then
                (
                    -- en dıştaki grup başı
                    local h = o.parent
                    while h.parent != undefined and isGroupHead h.parent do h = h.parent
                    local i = findItem heads h
                    if i == 0 then (c = MT_RandomColor(); append heads h; append cols c) else c = cols[i]
                )
                else c = MT_RandomColor()
                o.wirecolor = c
            )
        )
        redrawViews()
        local msg = "Wirecolor  ·  " + src.count as string + " object(s) recolored"
        if heads.count > 0 do msg += " (" + heads.count as string + " group(s) share one color each)"
        MaxTools_Status (msg + ".") type:#ok
    )
)

-- =========================================
-- ARAÇLAR: RESET XFORM (grup içindekiler dahil)
-- Max'in Reset XForm'u grup üyelerinde kapalı; üyelik geçici kaldırılıp geri verilir.
-- Instance'lar önce unique yapılır, aynalı objelerin normalleri düzeltilir, çocuklar yerinde kalır.
-- =========================================
fn MT_IsXFormTarget o =
(
    local cs = (classOf o) as string
    not (isGroupHead o) and (superClassOf o == GeometryClass or superClassOf o == Shape) and \
    cs != "TargetObject" and cs != "BoneGeometry" and not (matchPattern cs pattern:"Biped*") and \
    (superClassOf o == Shape or canConvertTo o Editable_Mesh)
)

fn MT_NodeDepth o =
(
    local d = 0, p = o.parent
    while p != undefined do (d += 1; p = p.parent)
    d
)

fn MT_CmpDepth a b = (if a[1] < b[1] then -1 else if a[1] > b[1] then 1 else 0)

-- Dönüşü ve ölçeği zaten sıfır mı
fn MT_IsCleanTM tm =
    (distance tm.row1 [1, 0, 0]) < 1e-4 and (distance tm.row2 [0, 1, 0]) < 1e-4 and (distance tm.row3 [0, 0, 1]) < 1e-4

fn MT_ChildTMs o =
(
    local res = #()
    for c in o.children do append res #(c, c.transform)
    res
)

fn MT_RestoreTMs items = (for it in items do it[1].transform = it[2])

-- scope: 1 seçim, 2 tüm sahne
fn MT_ResetXForms scope inGroups doCollapse =
(
    local src = if scope == 2 then (objects as array) else (selection as array)
    local items = #()
    for o in src where (MT_IsXFormTarget o) and (inGroups or not (isGroupMember o)) do append items #(MT_NodeDepth o, o)
    qsort items MT_CmpDepth   -- önce ebeveynler

    local go = items.count > 0
    if not go then
        MaxTools_Status ("Reset XForm  ·  " + (if scope == 2 then "No geometry or shapes in the scene." else "Please select objects or groups.")) type:#warn
    else if scope == 2 do
        go = queryBox ("Reset XForm on " + items.count as string + " object(s) in the whole scene?") title:"MaxTools"

    if go do
    (
        local done = 0, clean = 0, inGrp = 0, uniq = 0, kept = 0, mirr = 0
        undo "Reset XForm" on
        (
            for k = 1 to items.count do
            (
                local o = items[k][2]
                if MT_IsCleanTM o.transform then clean += 1
                else
                (
                    -- Instance'a modifier eklemek diğer kopyaları da bozar: önce unique
                    local inst = #()
                    InstanceMgr.GetInstances o &inst
                    if inst.count > 1 do (InstanceMgr.MakeObjectsUnique #(o) #individual; uniq += 1)

                    local tm = o.transform
                    local mirrored = superClassOf o == GeometryClass and (dot (cross tm.row1 tm.row2) tm.row3) < 0
                    local hadMods = o.modifiers.count > 0
                    local kids = MT_ChildTMs o
                    local wasMember = isGroupMember o
                    if wasMember do setGroupMember o false
                    ResetXForm o
                    if mirrored do (addModifier o (Normalmodifier flip:true); mirr += 1)
                    if wasMember do (setGroupMember o true; inGrp += 1)
                    MT_RestoreTMs kids
                    if doCollapse and not hadMods then collapseStack o
                    else if hadMods do kept += 1
                    done += 1
                )
                if (mod k 20) == 0 do
                (
                    MaxTools_Progress (100.0 * k / items.count)
                    MaxTools_Status ("Reset XForm  ·  " + k as string + " / " + items.count as string) type:#busy
                )
            )
        )
        MaxTools_Progress 100
        local msg = "Reset XForm  ·  " + done as string + " object(s) reset"
        if inGrp > 0 do msg += " (" + inGrp as string + " inside groups)"
        if clean > 0 do msg += ", " + clean as string + " already clean"
        if uniq > 0 do msg += ", " + uniq as string + " instance(s) made unique"
        if mirr > 0 do msg += ", " + mirr as string + " mirrored (normals fixed)"
        if kept > 0 do msg += ", " + kept as string + " kept XForm on top of their modifiers"
        MaxTools_Status (msg + ".") type:(if done > 0 then #ok else #info)
    )
)

-- =========================================
-- ARAÇLAR: UV KAYDIRICI
-- =========================================
fn MT_RandomizeUVs obj faces =
(
    if (classOf obj != Editable_Poly) do return 0
    local mapChannel = 1
    if not (polyop.getMapSupport obj mapChannel) do
    (
        addModifier obj (Uvwmap maptype:4)
        convertTo obj Editable_Poly
    )

    local remainingFaces = copy faces
    local elemCount = 0
    while not remainingFaces.isEmpty do
    (
        local faceArr = remainingFaces as array
        local elemFaces = polyop.getElementsUsingFace obj faceArr[1]

        local mapVerts = #{}
        for f in elemFaces where f <= polyop.getNumFaces obj do
        (
            local faceMapVerts = polyop.getMapFace obj mapChannel f
            for i = 1 to faceMapVerts.count do mapVerts[faceMapVerts[i]] = true
        )

        local uOffset = random -100.0 100.0
        local vOffset = random -100.0 100.0
        for mv in mapVerts do
        (
            local oldPos = polyop.getMapVert obj mapChannel mv
            polyop.setMapVert obj mapChannel mv [oldPos.x + uOffset, oldPos.y + vOffset, oldPos.z]
        )

        remainingFaces -= elemFaces
        elemCount += 1
    )
    update obj
    elemCount
)

fn MT_UVRandomAll =
(
    if selection.count == 1 then
    (
        local selObj = selection[1]
        undo "UV Randomize All" on
        (
            if classOf selObj != Editable_Poly do convertTo selObj Editable_Poly
            local cnt = MT_RandomizeUVs selObj #{1..(polyop.getNumFaces selObj)}
            MaxTools_Status ("UV  ·  " + cnt as string + " elements' UVs shifted.") type:#ok
        )
    )
    else MaxTools_Status "UV  ·  Please select only 1 object." type:#warn
)

fn MT_UVRandomSel =
(
    local obj = if selection.count == 1 then selection[1] else undefined
    local valid = obj != undefined and classOf obj == Editable_Poly and (subObjectLevel == 4 or subObjectLevel == 5)
    local selFaces = if valid then polyop.getFaceSelection obj else #{}
    if selFaces.isEmpty then
        MaxTools_Status "UV  ·  Select faces in Editable Poly (Polygon/Element mode)." type:#warn
    else
    (
        undo "UV Randomize Selected" on
        (
            local cnt = MT_RandomizeUVs obj selFaces
            MaxTools_Status ("UV  ·  " + cnt as string + " selected elements' UVs shifted.") type:#ok
        )
    )
)

-- =========================================
-- ARAÇLAR: UNWRAP
-- =========================================
fn MT_UV_GetMod create:true =
(
    if selection.count != 1 do
    (
        MaxTools_Status "UV  ·  Please select a single object." type:#warn
        return undefined
    )
    local obj = selection[1]
    if superClassOf obj != GeometryClass do
    (
        MaxTools_Status "UV  ·  Selected object is not geometry." type:#warn
        return undefined
    )

    local um = undefined
    for md in obj.modifiers do if um == undefined and classOf md == Unwrap_UVW do um = md

    if um == undefined do
    (
        if not create do
        (
            MaxTools_Status "UV  ·  No Unwrap UVW on object. Mark seams and unwrap first." type:#warn
            return undefined
        )
        um = Unwrap_UVW()
        addModifier obj um
    )

    max modify mode
    if modPanel.getCurrentObject() != um do modPanel.setCurrentObject um
    um
)

-- Yeni eklenen Unwrap'ta seam dizisi boş (boyutu 0) olabiliyor; setPeltSelectedSeams o zaman yok sayılır.
-- Max'in kendi peltEdgeSelToSeam komutunu boş seçimle çağırmak diziyi hazırlar.
fn MT_UV_PrimeSeams um =
(
    try
    (
        local se = um.getSelectedEdges()
        local ss = um.getPeltSelectedSeams()
        um.selectEdges #{}
        um.peltEdgeSelToSeam false
        um.setPeltSelectedSeams ss
        um.selectEdges se
    )
    catch (format "MaxTools: seam init error: %\n" (getCurrentException()))
)

fn MT_UV_SeamAdd =
(
    local um = MT_UV_GetMod()
    if um != undefined do
    (
        MT_UV_PrimeSeams um
        undo "Mark Seams" on
        (
            local before = um.getPeltSelectedSeams()
            um.peltEdgeSelToSeam false
            local added = ((um.getPeltSelectedSeams()) - before).numberSet

            if added > 0 then
                MaxTools_Status ("UV  ·  " + added as string + " edges marked as seams.") type:#ok
            else
                MaxTools_Status "UV  ·  Select edges in Unwrap UVW Edge mode first." type:#warn
        )
    )
)

fn MT_UV_SeamRemove =
(
    local um = MT_UV_GetMod create:false
    if um != undefined do
    (
        MT_UV_PrimeSeams um
        undo "Remove Seams" on
        (
            local before = um.getPeltSelectedSeams()
            um.peltEdgeSelToSeam true            -- geçici: seam = sadece seçili edge'ler
            local selE = um.getPeltSelectedSeams()
            local removed = (before * selE).numberSet
            um.setPeltSelectedSeams (before - selE)

            if selE.isEmpty then MaxTools_Status "UV  ·  Select seam edges to remove." type:#warn
            else MaxTools_Status ("UV  ·  " + removed as string + " seams removed.") type:#ok
        )
    )
)

fn MT_UV_SeamClear =
(
    local um = MT_UV_GetMod create:false
    if um != undefined do
    (
        MT_UV_PrimeSeams um
        undo "Clear Seams" on
        (
            local n = (um.getPeltSelectedSeams()).numberSet
            um.setPeltSelectedSeams #{}
            MaxTools_Status ("UV  ·  " + n as string + " seams cleared.") type:#ok
        )
    )
)

fn MT_UV_Peel =
(
    local um = MT_UV_GetMod create:false
    if um != undefined do
    (
        MT_UV_PrimeSeams um
        if (um.getPeltSelectedSeams()).isEmpty then
            MaxTools_Status "UV  ·  Mark seams first (Mark Seams or Select Hard Edges)." type:#warn
        else
        (
            MaxTools_Status "UV  ·  Unwrapping from seams..." type:#busy
            windows.processPostedMessages()
            um.selectFaces #{1..(um.numberPolygons())}
            -- Max 2024'te quickPeel yok: önce Unfold3D (RizomUV motoru), olmazsa LSCM
            local used = undefined
            undo "UV Peel" on
            (
                try (um.Unfold3DSolve(); used = "Unfold3D") catch()
                if used == undefined do try (um.LSCMSolve(); used = "LSCM") catch()
            )
            if used != undefined then MaxTools_Status ("UV  ·  Unwrapped from seams (" + used + ").") type:#ok
            else MaxTools_Status "UV  ·  Unwrap command failed (Unfold3D / LSCM)." type:#error
        )
    )
)

fn MT_SafeFaceNormal base f = (local n = polyop.getFaceNormal base f; if n == undefined then [0,0,1] else n)

-- Açıya göre smoothing group'ları kendi hesabımızla atar (hard edge = açı eşiği ve üstü).
-- Yumuşak kenarla bağlı yüzler aynı gruba, hard edge ile komşu adalar farklı gruplara düşer.
-- Kullanılan grup sayısını döndürür.
fn MT_SmoothByAngle base ang =
(
    local nf = polyop.getNumFaces base
    local faceNrm = for f = 1 to nf collect (MT_SafeFaceNormal base f)

    local par = for i = 1 to nf collect i
    local hardPairs = #()
    for e = 1 to polyop.getNumEdges base do
    (
        local fs = polyop.getEdgeFaces base e
        if fs != undefined and fs.count == 2 do
        (
            local d = amin 1.0 (amax (-1.0) (dot faceNrm[fs[1]] faceNrm[fs[2]]))
            if (acos d) < ang then
            (
                local r1 = MT_UFind par fs[1]
                local r2 = MT_UFind par fs[2]
                if r1 != r2 do par[r2] = r1
            )
            else append hardPairs fs
        )
    )

    -- Adalar arası komşuluk (hard edge'ler üzerinden)
    local root = for f = 1 to nf collect (MT_UFind par f)
    local nbr = Dictionary #integer
    for fs in hardPairs do
    (
        local a = root[fs[1]], b = root[fs[2]]
        if a != b do
        (
            if not HasDictValue nbr a do PutDictValue nbr a #()
            if not HasDictValue nbr b do PutDictValue nbr b #()
            appendIfUnique (GetDictValue nbr a) b
            appendIfUnique (GetDictValue nbr b) a
        )
    )

    -- Açgözlü boyama: her adaya komşularında kullanılmayan ilk smoothing grubu (1..32)
    local islandGroup = Dictionary #integer
    local groupFaces = for i = 1 to 32 collect #{}
    for f = 1 to nf do
    (
        local r = root[f]
        if not HasDictValue islandGroup r do
        (
            local usedG = #{}
            if HasDictValue nbr r do
                for nb in (GetDictValue nbr r) where HasDictValue islandGroup nb do usedG[GetDictValue islandGroup nb] = true
            local g = 1
            while g < 32 and usedG[g] do g += 1
            PutDictValue islandGroup r g
        )
        groupFaces[GetDictValue islandGroup r][f] = true
    )
    local usedCount = 0
    for g = 1 to 32 where not groupFaces[g].isEmpty do
    (
        polyop.setFaceSmoothGroup base groupFaces[g] (bit.set 0 g true)
        usedCount += 1
    )
    usedCount
)

-- ----- Unwrap kenar eşlemesi -----
-- Unwrap'ın geometri kenarı numaraları Editable Poly'den tamamen farklı ve dışarıdan okunamıyor.
-- Ama UV kenarlarının uçları okunabiliyor (selectEdges + edgeToVertSelect) ve Unwrap UV kenar seçimini
-- kendi içinde doğru geometri kenarına çeviriyor (peltEdgeSelToSeam). Bu yüzden UV kenarları üzerinden gidiyoruz.
fn MT_EdgeKey a b = if a < b then (a as string + "_" + b as string) else (b as string + "_" + a as string)

fn MT_PolyEdgeKey base e = (local vv = polyop.getEdgeVerts base e; MT_EdgeKey vv[1] vv[2])

-- Teşhis: tek bir Unwrap kenarı üzerinde ilgili tüm komutların ne döndürdüğünü dosyaya yazar.
fn MT_UV_DiagProbe um base u =
(
    MT_DiagWrite ("--- Sonda: Unwrap kenar " + u as string + "  (poly kenar " + u as string + " vertexleri: " + (polyop.getEdgeVerts base u) as string + ")")
    local savedSeams = try (um.getPeltSelectedSeams()) catch #{}
    local savedLevel = subObjectLevel

    try
    (
        subObjectLevel = 2
        um.selectEdges #{}
        um.setSelectedGeomEdges #{u}
        MT_DiagWrite ("A geomKenar=" + (um.getSelectedGeomEdges()) as string + "  tvKenar=" + (um.getSelectedEdges()) as string + \
                      "  geomVertex=" + (um.getSelectedGeomVerts()) as string + "  tvVertex=" + (um.getSelectedVertices()) as string)
    ) catch (MT_DiagWrite ("A hata: " + (getCurrentException()) as string))

    try
    (
        um.expandGeomEdgeSelection()
        MT_DiagWrite ("B büyütme sonrası geomKenar=" + (um.getSelectedGeomEdges()) as string)
        local pv = polyop.getEdgesUsingVert base ((polyop.getEdgeVerts base u) as bitarray)
        MT_DiagWrite ("  poly'de ortak vertexli kenarlar=" + pv as string)
    ) catch (MT_DiagWrite ("B hata: " + (getCurrentException()) as string))

    try
    (
        um.setSelectedGeomEdges #{u}
        subObjectLevel = 1
        MT_DiagWrite ("C vertex moduna geçince geomVertex=" + (um.getSelectedGeomVerts()) as string + "  tvVertex=" + (um.getSelectedVertices()) as string)
        subObjectLevel = 2
    ) catch (MT_DiagWrite ("C hata: " + (getCurrentException()) as string))

    try
    (
        um.setSelectedGeomEdges #{}
        um.selectEdges #{u}
        um.edgeToVertSelect()
        local tvs = um.getSelectedVertices()
        local gvs = #()
        for f = 1 to um.numberPolygons() do
            for j = 1 to (um.numberPointsInFace f) do
                if tvs[um.getVertexIndexFromFace f j] do appendIfUnique gvs (um.getVertexGeomIndexFromFace f j)
        MT_DiagWrite ("D tvKenar " + u as string + " -> tvVertex=" + tvs as string + " -> geomVertex=" + (sort gvs) as string)
    ) catch (MT_DiagWrite ("D hata: " + (getCurrentException()) as string))

    try
    (
        um.setSelectedGeomEdges #{}
        um.selectEdges #{u}
        um.peltEdgeSelToSeam true
        MT_DiagWrite ("E1 sadece tvKenar seçiliyken Seam Yap -> seam=" + (um.getPeltSelectedSeams()) as string)
        um.selectEdges #{}
        um.setSelectedGeomEdges #{u}
        um.peltEdgeSelToSeam true
        MT_DiagWrite ("E2 sadece geomKenar seçiliyken Seam Yap -> seam=" + (um.getPeltSelectedSeams()) as string)
    ) catch (MT_DiagWrite ("E hata: " + (getCurrentException()) as string))

    try (um.setPeltSelectedSeams savedSeams) catch()
    try (um.selectEdges #{}; um.setSelectedGeomEdges #{}) catch()
    subObjectLevel = savedLevel
)

-- Tek bir UV kenarının iki UV vertex'ini Unwrap'a sorar (bulunamazsa undefined)
fn MT_UV_ProbeTVEdge um k =
(
    try
    (
        um.selectEdges #{k}
        um.edgeToVertSelect()
        local tvs = (um.getSelectedVertices()) as array
        if tvs.count == 2 then tvs else undefined
    )
    catch undefined
)

-- UV kenarlarını yüz köşelerinden numaralar (order 1: ileri a->b, 2: önceki köşeyle, 3: köşeler tersten).
-- Sonuç: UV kenar sırası -> #(tvA, tvB)
fn MT_UV_TVEdgeOrder um order =
(
    local d = Dictionary #string
    local pairs = #()
    for f = 1 to um.numberPolygons() do
    (
        local n = um.numberPointsInFace f
        local tv = for j = 1 to n collect (um.getVertexIndexFromFace f j)
        local js = if order == 3 then (for j = n to 1 by -1 collect j) else (for j = 1 to n collect j)
        for j in js do
        (
            local a = tv[j]
            local b = if order == 1 then tv[(if j == n then 1 else j + 1)] else tv[(if j == 1 then n else j - 1)]
            local key = MT_EdgeKey a b
            if not HasDictValue d key do (append pairs #(a, b); PutDictValue d key pairs.count)
        )
    )
    pairs
)

-- Geometri kenar anahtarı ("vA_vB") -> o kenara ait UV kenar indeksleri.
-- Önce hızlı kuralları 16 örnekle doğrular; hiçbiri tutmazsa tüm UV kenarlarını tek tek sorar. Önbellekli.
fn MT_UV_TVEdgeIndex um obj =
(
    local nf = um.numberPolygons()
    local ntv = um.numberVertices()
    local cache = MT_UVMapCache
    if cache != undefined and cache[1] == obj.handle and cache[2] == nf and cache[3] == ntv then cache[4]
    else
    (
        local savedE = um.getSelectedEdges()
        local savedV = um.getSelectedVertices()

        -- UV vertex -> geometri vertex
        local tv2g = #()
        local degSum = 0
        for f = 1 to nf do
        (
            local n = um.numberPointsInFace f
            degSum += n
            for j = 1 to n do tv2g[um.getVertexIndexFromFace f j] = um.getVertexGeomIndexFromFace f j
        )

        -- UV kenar sayısı (fazla bitler kırpılır)
        um.selectEdges #{1..degSum}
        local nT = (um.getSelectedEdges()).numberSet

        -- Hızlı kuralları örneklerle sına
        local samples = for i = 1 to 16 collect (1 + ((i - 1) * (nT - 1)) / 15)
        local truth = for k in samples collect (MT_UV_ProbeTVEdge um k)
        local pairs = undefined
        local bestDesc = "tam tarama"
        for order = 1 to 3 while pairs == undefined do
        (
            local cand = MT_UV_TVEdgeOrder um order
            local hits = 0
            if cand.count == nT do
                for i = 1 to samples.count where truth[i] != undefined do
                (
                    local c = cand[samples[i]]
                    if (MT_EdgeKey c[1] c[2]) == (MT_EdgeKey truth[i][1] truth[i][2]) do hits += 1
                )
            MT_DiagWrite ("  UV kenar kuralı " + order as string + ": " + hits as string + "/16  (aday kenar=" + cand.count as string + ", unwrap UV kenar=" + nT as string + ")")
            if hits == samples.count do (pairs = cand; bestDesc = "kural " + order as string)
        )

        -- Hiçbiri tutmadıysa tüm UV kenarlarını tek tek sor
        if pairs == undefined do
        (
            pairs = #()
            for k = 1 to nT do
            (
                append pairs (MT_UV_ProbeTVEdge um k)
                if (mod k 100) == 0 do
                (
                    MaxTools_Progress (100.0 * k / nT)
                    MaxTools_Status ("UV  ·  Mapping UV edges..." + k as string + " / " + nT as string) type:#busy
                    windows.processPostedMessages()
                )
            )
        )

        -- Geometri kenar anahtarı -> UV kenar indeksleri
        local edgeIndex = Dictionary #string
        local found = 0
        for k = 1 to pairs.count where pairs[k] != undefined do
        (
            local ga = tv2g[pairs[k][1]], gb = tv2g[pairs[k][2]]
            if ga != undefined and gb != undefined do
            (
                local key = MT_EdgeKey ga gb
                if not HasDictValue edgeIndex key do PutDictValue edgeIndex key #()
                append (GetDictValue edgeIndex key) k
                found += 1
            )
        )
        MT_DiagWrite ("----- UV kenar eşleme  ·  " + localTime + "  ·  " + obj.name + "  UV kenar=" + nT as string + \
                      "  eşlenen=" + found as string + "  geometri kenarı=" + edgeIndex.count as string + "  yöntem=" + bestDesc)

        um.selectEdges savedE
        try (um.selectVertices savedV) catch()
        MT_UVMapCache = #(obj.handle, nf, ntv, edgeIndex)
        edgeIndex
    )
)

-- Poly kenar bitarray'ini Unwrap'ın doğru geometri kenarlarına çevirir:
-- ilgili UV kenarlarını seçer, Unwrap'ın kendi dönüştürmesiyle seam'e çevirip okur, seam'leri geri yükler.
-- Sonuç: #(geometri kenar bitarray'i, UV kenar bitarray'i, eşlenemeyen sayısı)
fn MT_UV_PolyToUnwrapEdges um obj base polyBits =
(
    local edgeIndex = MT_UV_TVEdgeIndex um obj
    local tvBits = #{}
    local missing = 0
    for e in polyBits do
    (
        local key = MT_PolyEdgeKey base e
        if HasDictValue edgeIndex key then (for k in (GetDictValue edgeIndex key) do tvBits[k] = true)
        else missing += 1
    )
    MT_UV_PrimeSeams um
    local savedSeams = um.getPeltSelectedSeams()
    um.setSelectedGeomEdges #{}
    um.selectEdges tvBits
    um.peltEdgeSelToSeam true
    local geomBits = um.getPeltSelectedSeams()
    um.setPeltSelectedSeams savedSeams
    #(geomBits, tvBits, missing)
)

-- Hard edge'leri bulur (mode 1: smoothing group sınırı, mode 2: açı eşiği) ve SADECE seçer.
-- Unwrap'ın Edge modunda seçer; kullanıcı isterse Seam Yap ile seam'e çevirir.
-- Editable Poly seviyesinde de seçer.
fn MT_UV_SelectHardEdges mode ang =
(
    local um = MT_UV_GetMod()
    if um != undefined do
    (
        local base = selection[1].baseObject
        if classOf base != Editable_Poly then
            MaxTools_Status "UV  ·  Base object must be Editable Poly to select hard edges." type:#warn
        else
        (
            local bits = #{}
            for e = 1 to polyop.getNumEdges base do
            (
                local fs = polyop.getEdgeFaces base e
                if fs != undefined and fs.count == 2 do
                (
                    local isHard = if mode == 1 then
                        (bit.and (polyop.getFaceSmoothGroup base fs[1]) (polyop.getFaceSmoothGroup base fs[2])) == 0
                    else
                        (acos (amin 1.0 (amax (-1.0) (dot (MT_SafeFaceNormal base fs[1]) (MT_SafeFaceNormal base fs[2]))))) >= ang
                    if isHard do bits[e] = true
                )
            )
            MaxTools_Status "UV  ·  Mapping Unwrap edges..." type:#busy
            windows.processPostedMessages()
            local res = undefined
            undo "Select Hard Edges" on
            (
                polyop.setEdgeSelection base bits
                subObjectLevel = 2
                res = MT_UV_PolyToUnwrapEdges um selection[1] base bits
                -- Hem geometri hem UV kenar seçimi doğru kenarlarda olsun
                um.setSelectedGeomEdges res[1]
                um.selectEdges res[2]
            )
            redrawViews()
            MaxTools_Progress 100
            local msg = "UV  ·  " + (res[1]).numberSet as string + " hard edges selected. Use 'Mark Seams' to turn them into seams."
            if res[3] > 0 do msg += " (" + res[3] as string + " edges could not be mapped)"
            MaxTools_Status msg type:(if res[3] > 0 then #warn else #ok)
        )
    )
)

-- Auto Unwrap'ın oluşturacağı UV adası sayısını önceden hesaplar (Flatten by Smoothing Group mantığıyla).
-- mode 1: ortak smoothing grubu olan komşu yüzler aynı adada (grubu 0 olan her yüz tek başına bir ada)
-- mode 2: açı eşiğinin altındaki kenarlarla bağlı yüzler aynı adada
fn MT_CountUVIslands base mode ang =
(
    local nf = polyop.getNumFaces base
    local par = for i = 1 to nf collect i
    local sgs = if mode == 1 then (for f = 1 to nf collect (polyop.getFaceSmoothGroup base f)) else #()
    local nrm = if mode == 2 then (for f = 1 to nf collect (MT_SafeFaceNormal base f)) else #()
    for e = 1 to polyop.getNumEdges base do
    (
        local fs = polyop.getEdgeFaces base e
        if fs != undefined and fs.count == 2 do
        (
            local joined = if mode == 1 then (bit.and sgs[fs[1]] sgs[fs[2]]) != 0 \
                           else (acos (amin 1.0 (amax (-1.0) (dot nrm[fs[1]] nrm[fs[2]])))) < ang
            if joined do
            (
                local r1 = MT_UFind par fs[1]
                local r2 = MT_UFind par fs[2]
                if r1 != r2 do par[r2] = r1
            )
        )
    )
    local roots = #{}
    for f = 1 to nf do roots[MT_UFind par f] = true
    roots.numberSet
)

-- Bu sayının üstünde Max'in Flatten yerleşimi çok uzun sürebilir; kullanıcıya sorulur
global MT_IslandLimit = 500

-- mode 1: mevcut hard edge'lerden (smoothing group), mode 2: açıya göre.
-- Açı modunda smoothing geçici olarak değişir, UV açıldıktan sonra orijinali geri yüklenir.
fn MT_UV_AutoUnwrap mode ang =
(
    local um = MT_UV_GetMod()
    if um != undefined do
    (
        local obj = selection[1]
        local base = obj.baseObject
        -- Güvenlik kontrolü: çok fazla ada oluşacaksa önce sor
        local proceed = true
        local islandCount = -1
        if classOf base == Editable_Poly do
        (
            MaxTools_Status "UV  ·  Counting UV islands..." type:#busy
            windows.processPostedMessages()
            islandCount = MT_CountUVIslands base mode ang
            if islandCount > MT_IslandLimit do
            (
                local reason = if mode == 1 then \
                    "Many faces share no smoothing group (common for sculpted or imported meshes).\nTry 'By Angle' with a higher angle, or mark seams manually and use 'Unwrap Seams'." \
                else \
                    ("The surface is too detailed for " + ang as string + "°.\nTry a higher angle, or mark seams manually and use 'Unwrap Seams'.")
                proceed = queryBox ("Auto Unwrap would create " + islandCount as string + " UV islands.\n\n" + reason + \
                                    "\n\nThis can take a very long time (Esc cancels). Continue anyway?") title:"MaxTools"
            )
        )

        if not proceed then
            MaxTools_Status ("UV  ·  Cancelled: " + islandCount as string + " islands would be created. Try a higher angle or manual seams.") type:#warn
        else if mode == 2 and classOf base != Editable_Poly then
            MaxTools_Status "UV  ·  Base object must be Editable Poly for angle mode." type:#warn
        else
        (
            MaxTools_Status (if mode == 2 then "UV  ·  " + ang as string + "°+ edges: unwrapping..." else "UV  ·  Unwrapping from hard edges...") type:#busy
            windows.processPostedMessages()
            local relaxed = undefined
            local groups = 0
            undo "Auto Unwrap" on
            (
                local saved = undefined
                if mode == 2 do
                (
                    saved = for f = 1 to polyop.getNumFaces base collect (polyop.getFaceSmoothGroup base f)
                    groups = MT_SmoothByAngle base ang
                    classOf obj   -- modifier yığınını yeni smoothing ile yeniden değerlendir
                )

                um.selectFaces #{1..(um.numberPolygons())}
                um.FlattenBySmoothingGroup true false 0.01
                um.selectFaces #{1..(um.numberPolygons())}
                try (um.Unfold3DSolve(); relaxed = "Unfold3D") catch()
                if relaxed == undefined do try (um.LSCMSolve(); relaxed = "LSCM") catch()

                -- Orijinal smoothing'i geri yükle (UV'ler Unwrap'ta kalır)
                if saved != undefined do
                (
                    for f = 1 to saved.count do polyop.setFaceSmoothGroup base #{f} saved[f]
                    classOf obj
                )
            )
            local msg = if mode == 2 then "UV  ·  " + ang as string + "°+ edges unwrapped (" + groups as string + " smoothing groups)" \
                        else "UV  ·  Unwrapped from hard edges"
            if relaxed != undefined do msg += ", relaxed with " + relaxed
            MaxTools_Status (msg + ".") type:#ok
        )
    )
)

-- 2B convex hull (monotone chain)
fn MT_CmpPt a b = (if a.x < b.x then -1 else if a.x > b.x then 1 else if a.y < b.y then -1 else if a.y > b.y then 1 else 0)
fn MT_Cross2 o a b = (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)

fn MT_Hull2D pts =
(
    local p = for q in pts collect q
    qsort p MT_CmpPt
    if p.count < 3 do return p
    local lower = #()
    for q in p do
    (
        while lower.count >= 2 and (MT_Cross2 lower[lower.count - 1] lower[lower.count] q) <= 0 do deleteItem lower lower.count
        append lower q
    )
    local upper = #()
    for i = p.count to 1 by -1 do
    (
        local q = p[i]
        while upper.count >= 2 and (MT_Cross2 upper[upper.count - 1] upper[upper.count] q) <= 0 do deleteItem upper upper.count
        append upper q
    )
    deleteItem lower lower.count
    deleteItem upper upper.count
    join lower upper
)

-- En küçük alanlı dikdörtgeni veren açı: #(açı, genişlik, yükseklik)
fn MT_BestAngle hull =
(
    local bestA = 1e30, bestAng = 0.0, bestW = 0.0, bestH = 0.0
    for i = 1 to hull.count do
    (
        local a = hull[i]
        local b = hull[(mod i hull.count) as integer + 1]
        local ang = atan2 (b.y - a.y) (b.x - a.x)
        local c = cos ang, s = sin ang
        local mnx = 1e30, mxx = -1e30, mny = 1e30, mxy = -1e30
        for q in hull do
        (
            local rx = q.x * c + q.y * s
            local ry = -q.x * s + q.y * c
            mnx = amin mnx rx; mxx = amax mxx rx
            mny = amin mny ry; mxy = amax mxy ry
        )
        local area = (mxx - mnx) * (mxy - mny)
        if area < bestA - 1e-12 do (bestA = area; bestAng = ang; bestW = mxx - mnx; bestH = mxy - mny)
    )
    #(bestAng, bestW, bestH)
)

fn MT_UFind par x =
(
    while par[x] != x do (par[x] = par[par[x]]; x = par[x])
    x
)

-- Unwrap yüzlerinden UV shell'lerini bulur: #(shell vertex dizileri, shell yüz bitarray'leri)
fn MT_UV_Shells um faces =
(
    local nv = um.numberVertices()
    local par = for i = 1 to nv collect i
    local used = #{}
    for f in faces do
    (
        local k = um.numberPointsInFace f
        local v0 = um.getVertexIndexFromFace f 1
        used[v0] = true
        local r0 = MT_UFind par v0
        for j = 2 to k do
        (
            local vj = um.getVertexIndexFromFace f j
            used[vj] = true
            local r1 = MT_UFind par vj
            if r1 != r0 do par[r1] = r0
        )
    )

    local shellOf = for i = 1 to nv collect 0
    local shellsV = #(), shellsF = #()
    for v in used do
    (
        local r = MT_UFind par v
        if shellOf[r] == 0 do
        (
            append shellsV #()
            append shellsF #{}
            shellOf[r] = shellsV.count
        )
        append shellsV[shellOf[r]] v
    )
    for f in faces do
    (
        local r = MT_UFind par (um.getVertexIndexFromFace f 1)
        shellsF[shellOf[r]][f] = true
    )
    #(shellsV, shellsF)
)

-- Bir shell'i eksene hizalar. mode: 1 otomatik, 2 yatay, 3 dikey. Döndürdüyse true.
fn MT_UV_OrientShell um sh mode =
(
    local P = for v in sh collect (um.getVertexPosition 0 v)
    local hull = MT_Hull2D (MT_Pts2D P)
    if hull.count < 2 then false
    else
    (
        local best = MT_BestAngle hull
        local r = -best[1], w = best[2], h = best[3]
        while r > 45.0 do (r -= 90.0; swap w h)
        while r <= -45.0 do (r += 90.0; swap w h)
        if mode == 2 and w < h do (r += (if r <= 0 then 90.0 else -90.0); swap w h)
        if mode == 3 and h < w do (r += (if r <= 0 then 90.0 else -90.0); swap w h)

        if abs r <= 0.001 then false
        else
        (
            local mnx = 1e30, mxx = -1e30, mny = 1e30, mxy = -1e30
            for q in P do (mnx = amin mnx q.x; mxx = amax mxx q.x; mny = amin mny q.y; mxy = amax mxy q.y)
            local cx = (mnx + mxx) / 2.0, cy = (mny + mxy) / 2.0
            local c = cos r, s = sin r
            for i = 1 to sh.count do
            (
                local q = P[i]
                local dx = q.x - cx, dy = q.y - cy
                um.setVertexPosition 0 sh[i] [cx + dx * c - dy * s, cy + dx * s + dy * c, q.z]
            )
            true
        )
    )
)

fn MT_Flat2D q = [q.x, q.y, 0.0]

fn MT_TurnAngle a b c =
(
    local d1 = b - a, d2 = c - b
    local l1 = length d1, l2 = length d2
    if l1 < 1e-12 or l2 < 1e-12 then 0.0
    else acos (amin 1.0 (amax (-1.0) ((dot d1 d2) / (l1 * l2))))
)

fn MT_PolyLen pts =
(
    local total = 0.0
    for i = 2 to pts.count do total += distance pts[i] pts[i - 1]
    total
)

fn MT_SignedArea pts =
(
    local a = 0.0
    for i = 1 to pts.count do
    (
        local p = pts[i]
        local q = pts[(if i == pts.count then 1 else i + 1)]
        a += p.x * q.y - q.x * p.y
    )
    a / 2.0
)

fn MT_CmpDescX a b = (if a.x > b.x then -1 else if a.x < b.x then 1 else 0)

-- Şerit dikdörtgenleştirme: tüm vertex'leri sınırda olan ve 4 belirgin köşesi olan shell'i
-- (harf yan şeridi, duvar bandı vb.) iç üçgen/n-gon yapısından bağımsız olarak tam dikdörtgene açar.
-- Uzun iki kenar (ray) kendi uzunluklarına göre yatay, kısa kenarlar dikey çizgi olur.
fn MT_UV_RectStrip um shV shF =
(
    -- UV kenarlarını say: bir kez geçen kenar sınırdır
    local cnt = Dictionary #string
    for f in shF do
    (
        local deg = um.numberPointsInFace f
        for j = 1 to deg do
        (
            local a = um.getVertexIndexFromFace f j
            local b = um.getVertexIndexFromFace f (if j == deg then 1 else j + 1)
            local key = if a < b then (a as string + "_" + b as string) else (b as string + "_" + a as string)
            PutDictValue cnt key ((if HasDictValue cnt key then GetDictValue cnt key else 0) + 1)
        )
    )
    local nb = Dictionary #integer
    for key in cnt.keys where (GetDictValue cnt key) == 1 do
    (
        local parts = filterString key "_"
        local a = parts[1] as integer, b = parts[2] as integer
        if not HasDictValue nb a do PutDictValue nb a #()
        if not HasDictValue nb b do PutDictValue nb b #()
        append (GetDictValue nb a) b
        append (GetDictValue nb b) a
    )

    -- Şart: tüm vertex'ler sınırda ve sınır tek bir döngü
    local ok = (nb.count == shV.count) and shV.count >= 4
    if ok do for v in shV while ok do if not (HasDictValue nb v) or (GetDictValue nb v).count != 2 do ok = false
    if not ok then false
    else
    (
        local loop = #(shV[1])
        local prev = 0, cur = shV[1]
        local walking = true
        while walking do
        (
            local ns = GetDictValue nb cur
            local nxt = if ns[1] != prev then ns[1] else ns[2]
            if nxt == shV[1] or loop.count > shV.count then walking = false
            else (append loop nxt; prev = cur; cur = nxt)
        )
        local n = loop.count
        if n != shV.count then false
        else
        (
            local P = for v in loop collect (MT_Flat2D (um.getVertexPosition 0 v))
            local Wz = for v in loop collect (um.getVertexPosition 0 v).z

            -- En keskin 4 köşe
            local turns = for i = 1 to n collect (MT_TurnAngle P[(if i == 1 then n else i - 1)] P[i] P[(if i == n then 1 else i + 1)])
            local tp = for i = 1 to n collect [turns[i], i]
            qsort tp MT_CmpDescX
            if tp[4].x < 45.0 then false
            else
            (
                local corners = sort (for i = 1 to 4 collect (tp[i].y as integer))
                local sides = #()
                for s = 1 to 4 do
                (
                    local a = corners[s]
                    local b = corners[(if s == 4 then 1 else s + 1)]
                    local ids = #()
                    local i = a
                    local going = true
                    while going do
                    (
                        append ids i
                        if i == b then going = false else i = (if i == n then 1 else i + 1)
                    )
                    append sides ids
                )
                local lens = for sd in sides collect (MT_PolyLen (MT_PickPts P sd))
                local railPair = if (lens[1] + lens[3]) >= (lens[2] + lens[4]) then #(1, 3) else #(2, 4)
                local shortPair = if railPair[1] == 1 then #(2, 4) else #(1, 3)
                local railA = sides[railPair[1]]
                local sb = sides[railPair[2]]
                local railB = for i = sb.count to 1 by -1 collect sb[i]
                local W = (lens[railPair[1]] + lens[railPair[2]]) / 2.0
                local H = (lens[shortPair[1]] + lens[shortPair[2]]) / 2.0
                if W < 1e-9 or H < 1e-9 then false
                else
                (
                    local newP = for i = 1 to n collect [0.0, 0.0, 0.0]
                    for pass = 1 to 2 do
                    (
                        local rail = if pass == 1 then railA else railB
                        local vv = if pass == 1 then 0.0 else H
                        local total = MT_PolyLen (MT_PickPts P rail)
                        local acc = 0.0
                        for k = 1 to rail.count do
                        (
                            if k > 1 do acc += distance P[rail[k]] P[rail[k - 1]]
                            newP[rail[k]] = [(if total > 1e-12 then W * acc / total else 0.0), vv, 0.0]
                        )
                    )
                    -- Yön (ayna) korunsun
                    if (MT_SignedArea P) * (MT_SignedArea newP) < 0 do
                        newP = MT_FlipY newP H

                    -- Eski merkezine yerleştir
                    local mnx = 1e30, mxx = -1e30, mny = 1e30, mxy = -1e30
                    for q in P do (mnx = amin mnx q.x; mxx = amax mxx q.x; mny = amin mny q.y; mxy = amax mxy q.y)
                    local ox = (mnx + mxx) / 2.0 - W / 2.0
                    local oy = (mny + mxy) / 2.0 - H / 2.0
                    for i = 1 to n do um.setVertexPosition 0 loop[i] [ox + newP[i].x, oy + newP[i].y, Wz[i]]
                    true
                )
            )
        )
    )
)

-- mode: 1 otomatik, 2 yatay (uzun kenar yatay), 3 dikey
fn MT_UV_Straighten mode rectStrips =
(
    local um = MT_UV_GetMod create:false
    if um != undefined do
    (
        local nf = um.numberPolygons()
        local faces = try (um.getSelectedFaces()) catch #{}
        if faces.isEmpty do faces = #{1..nf}
        local sh = MT_UV_Shells um faces
        local strips = 0, rotated = 0

        MaxTools_Status "UV  ·  Straightening..." type:#busy
        windows.processPostedMessages()
        undo "UV Straighten" on
        (
            for i = 1 to sh[1].count where sh[1][i].count >= 2 do
            (
                if rectStrips and (MT_UV_RectStrip um sh[1][i] sh[2][i]) do strips += 1
                if MT_UV_OrientShell um sh[1][i] mode do rotated += 1
            )
        )
        local msg = "UV  ·  " + sh[1].count as string + " shells:"
        if rectStrips do msg += strips as string + " strips rectangularized,"
        MaxTools_Status (msg + rotated as string + " rotated.") type:#ok
    )
)

-- ----- Nokta dizisi yardımcıları -----
-- İç içe 'for ... collect' döngülerinin dış döngü değişkenlerini yakalaması MAXScript'te
-- "Bad free thunk" hatasına yol açıyor; bu işlemleri ayrı fonksiyonlarda yapıyoruz.
fn MT_ShellPositions um verts = for v in verts collect (um.getVertexPosition 0 v)
fn MT_ScalePts pts factor = for q in pts collect [q.x * factor, q.y * factor, q.z]
fn MT_RotatePts pts ca sa = for q in pts collect [q.x * ca - q.y * sa, q.x * sa + q.y * ca, q.z]
fn MT_Pts2D pts = for q in pts collect [q.x, q.y]
fn MT_InflateRects rects sc pad = for rc in rects collect [rc.x * sc + pad, rc.y * sc + pad]
fn MT_PickPts pts ids = for i in ids collect pts[i]
fn MT_FlipY pts hgt = for q in pts collect [q.x, hgt - q.y, 0.0]

-- ----- Skyline paketleyici (kap: 0..1 kare) -----
-- sky: Point3 dizisi [x, y, genişlik]
fn MT_SkyFit sky i w =
(
    local x = sky[i].x
    if x + w > 1.0 + 1e-9 then -1.0
    else
    (
        local y = sky[i].y
        local left = w
        local j = i
        local fits = true
        while fits and left > 1e-12 do
        (
            if j > sky.count then fits = false
            else
            (
                y = amax y sky[j].y
                left -= sky[j].z
                j += 1
            )
        )
        if fits then y else -1.0
    )
)

fn MT_SkyAdd sky i x y w h =
(
    insertItem [x, y + h, w] sky i
    local endX = x + w
    local j = i + 1
    local trimming = true
    while trimming and j <= sky.count do
    (
        local s = sky[j]
        if s.x < endX - 1e-12 then
        (
            local cut = endX - s.x
            if s.z - cut <= 1e-12 then deleteItem sky j
            else (sky[j] = [s.x + cut, s.y, s.z - cut]; trimming = false)
        )
        else trimming = false
    )
    local k = 1
    while k < sky.count do
    (
        if abs (sky[k].y - sky[k + 1].y) < 1e-12 then
        (
            sky[k] = [sky[k].x, sky[k].y, sky[k].z + sky[k + 1].z]
            deleteItem sky (k + 1)
        )
        else k += 1
    )
)

-- rects: Point2 [genişlik, yükseklik] dizisi. Sonuç: Point3 [x, y, döndürüldü(0/1)] dizisi ya da undefined
fn MT_SkyPack rects allowRot =
(
    local order = for i = 1 to rects.count collect [(if allowRot then amax rects[i].x rects[i].y else rects[i].y), i]
    qsort order MT_CmpDescX
    local sky = #([0.0, 0.0, 1.0])
    local out = for i = 1 to rects.count collect [0.0, 0.0, 0.0]
    local failed = false
    for o in order while not failed do
    (
        local id = o.y as integer
        local best = undefined
        local rotOpts = if allowRot then #(0, 1) else #(0)
        for rt in rotOpts do
        (
            local rw = if rt == 1 then rects[id].y else rects[id].x
            local rh = if rt == 1 then rects[id].x else rects[id].y
            for i = 1 to sky.count do
            (
                local fy = MT_SkyFit sky i rw
                if fy >= 0 and (fy + rh) <= 1.0 + 1e-9 do
                (
                    local top = fy + rh
                    if best == undefined or top < best[1] - 1e-9 or ((abs (top - best[1])) <= 1e-9 and sky[i].x < best[2]) do
                        best = #(top, sky[i].x, i, rt, rw, rh, fy)
                )
            )
        )
        if best == undefined then failed = true
        else
        (
            out[id] = [best[2], best[7], best[4]]
            MT_SkyAdd sky best[3] best[2] best[7] best[5] best[6]
        )
    )
    if failed then undefined else out
)

-- Adaları 0..1 alanına, piksel boşluğu sabit kalacak şekilde mümkün olan en büyük ölçekte yerleştirir.
-- Yedek: sınır kutusu tabanlı skyline paketleyici (C# derlenemezse kullanılır)
fn MT_UV_PackBoxes texSize padPx allowRot equalize =
(
    local um = MT_UV_GetMod create:false
    if um != undefined do
    (
        MaxTools_Status "UV  ·  Packing..." type:#busy
        windows.processPostedMessages()
        local nf = um.numberPolygons()
        local sh = MT_UV_Shells um #{1..nf}
        local shV = sh[1], shF = sh[2]
        local n = shV.count
        if n == 0 then MaxTools_Status "UV  ·  No UV islands to pack." type:#warn
        else
        (
            local P = for sv in shV collect (MT_ShellPositions um sv)

            -- 1) Texel yoğunluğunu eşitle (UV alanı / 3B alan oranı tüm adalarda aynı olsun)
            if equalize do
            (
                for i = 1 to n do
                (
                    local x = 0.0, y = 0.0, w = 0.0, h = 0.0, ua = 0.0, ga = 0.0
                    um.getArea shF[i] &x &y &w &h &ua &ga
                    if ua > 1e-14 and ga > 0 do
                    (
                        P[i] = MT_ScalePts P[i] (sqrt (ga / ua))
                    )
                )
            )

            -- 2) Döndürme serbestse her adayı en küçük alanlı dikdörtgenine hizala
            if allowRot do
            (
                for i = 1 to n where P[i].count >= 3 do
                (
                    local hull = MT_Hull2D (MT_Pts2D P[i])
                    if hull.count >= 3 do
                    (
                        local rotA = -((MT_BestAngle hull)[1])
                        P[i] = MT_RotatePts P[i] (cos rotA) (sin rotA)
                    )
                )
            )

            -- 3) Sınır kutuları
            local mins = #(), rects = #()
            for i = 1 to n do
            (
                local mnx = 1e30, mny = 1e30, mxx = -1e30, mxy = -1e30
                for q in P[i] do (mnx = amin mnx q.x; mxx = amax mxx q.x; mny = amin mny q.y; mxy = amax mxy q.y)
                append mins [mnx, mny]
                append rects [mxx - mnx, mxy - mny]
            )

            -- 4) En büyük ölçeği ikili arama ile bul (boşluk piksel cinsinden sabit)
            local pad = (padPx as float) / texSize
            local area = 0.0, maxDim = 0.0
            for rc in rects do (area += rc.x * rc.y; maxDim = amax maxDim (amax rc.x rc.y))
            if area < 1e-20 or maxDim < 1e-12 then MaxTools_Status "UV  ·  Islands have zero area, cannot pack." type:#warn
            else
            (
                local hi = amin (1.0 / sqrt area) ((1.0 - pad) / maxDim)
                local lo = 0.0, bestS = 0.0, bestPos = undefined
                local searching = true
                for it = 1 to 22 while searching do
                (
                    local sc = if it == 1 then hi else (lo + hi) / 2.0
                    local pos = MT_SkyPack (MT_InflateRects rects sc pad) allowRot
                    if pos != undefined then
                    (
                        lo = sc; bestS = sc; bestPos = pos
                        if it == 1 do searching = false
                    )
                    else hi = sc
                    MaxTools_Progress (100.0 * it / 22)
                    windows.processPostedMessages()
                )

                if bestPos == undefined then MaxTools_Status "UV  ·  No valid layout found (padding may be too large)." type:#error
                else
                (
                    undo "UV Pack" on
                    (
                        for i = 1 to n do
                        (
                            local pl = bestPos[i]
                            local mn = mins[i]
                            local hs = rects[i].y * bestS
                            for k = 1 to shV[i].count do
                            (
                                local q = P[i][k]
                                local u = (q.x - mn.x) * bestS
                                local v = (q.y - mn.y) * bestS
                                if pl.z > 0.5 do (local t = u; u = hs - v; v = t)
                                um.setVertexPosition 0 shV[i][k] [pl.x + pad / 2.0 + u, pl.y + pad / 2.0 + v, q.z]
                            )
                        )
                    )
                    local fill = (area * bestS * bestS * 100.0) as integer
                    MaxTools_Progress 100
                    MaxTools_Status ("UV  ·  " + n as string + " islands packed, area coverage %" + fill as string + \
                                     " (" + texSize as string + " px, " + padPx as string + " px padding).") type:#ok
                )
            )
        )
    )
)

-- ----- Şekil tabanlı (raster) paketleyici: C# çekirdeği -----
-- MaxToolsPacker.cs scriptin yanında durur; ilk kullanımda Max içinde derlenir.
-- Dosya değişirse (tarihinden anlaşılır) yeniden derlenir.
fn MT_GetPacker =
(
    local src = MT_ScriptDir + "MaxToolsPacker.cs"
    if not (doesFileExist src) then
    (
        MT_DiagWrite ("C# packer file missing: " + src)
        undefined
    )
    else
    (
        local stamp = getFileModDate src
        if MT_PackerObj != undefined and MT_PackerStamp == stamp then MT_PackerObj
        else
        (
            local result = undefined
            try
            (
                local code = (dotNetClass "System.IO.File").ReadAllText src
                local asm = MT_CompileCS code "" #("System.dll") "Packer"
                if asm == undefined then
                    format "MaxTools: C# packer failed to compile (see MaxTools_diag.txt).\n"
                else
                (
                    result = asm.CreateInstance "MTPacker"
                    MT_PackerObj = result
                    MT_PackerStamp = stamp
                )
            )
            catch
            (
                MT_DiagWrite ("C# packer could not be loaded: " + (getCurrentException()) as string)
                format "MaxTools: C# packer could not be loaded: %\n" (getCurrentException())
            )
            result
        )
    )
)

-- Bir adanın yüzlerini üçgenlere bölüp "x0,y0,x1,y1,x2,y2,..." metnine çevirir
fn MT_IslandCsv um faces posOf =
(
    local ss = stringStream ""
    for f in faces do
    (
        local deg = um.numberPointsInFace f
        local cornerTV = for cj = 1 to deg collect (um.getVertexIndexFromFace f cj)
        for tj = 2 to deg - 1 do
        (
            local pa = posOf[cornerTV[1]], pb = posOf[cornerTV[tj]], pc = posOf[cornerTV[tj + 1]]
            format "%,%,%,%,%,%," pa.x pa.y pb.x pb.y pc.x pc.y to:ss
        )
    )
    ss as string
)

-- Ada noktalarını döndür, ölçekle, taşı ve Unwrap'a yaz
fn MT_ApplyPlacement um verts pts ang tx ty sc =
(
    local ca = cos ang, sa = sin ang
    for k = 1 to verts.count do
    (
        local q = pts[k]
        um.setVertexPosition 0 verts[k] [(q.x * ca - q.y * sa) * sc + tx, (q.x * sa + q.y * ca) * sc + ty, q.z]
    )
)

-- rotMode: 1 yok, 2 90°, 3 serbest (45° adım)
fn MT_UV_PackMax texSize padPx rotMode equalize =
(
    local um = MT_UV_GetMod create:false
    if um != undefined do
    (
        local packer = MT_GetPacker()
        if packer == undefined then
        (
            format "MaxTools: C# packer unavailable, falling back to box packer.\n"
            MT_UV_PackBoxes texSize padPx (rotMode > 1) equalize
        )
        else
        (
            MaxTools_Status (if rotMode == 3 then "UV  ·  Packing (free rotation, may take a while)..." else "UV  ·  Packing...") type:#busy
            windows.processPostedMessages()
            local nf = um.numberPolygons()
            local sh = MT_UV_Shells um #{1..nf}
            local shV = sh[1], shF = sh[2]
            local n = shV.count
            if n == 0 then MaxTools_Status "UV  ·  No UV islands to pack." type:#warn
            else
            (
                local P = for sv in shV collect (MT_ShellPositions um sv)

                -- Texel yoğunluğunu eşitle
                if equalize do
                (
                    for i = 1 to n do
                    (
                        local x = 0.0, y = 0.0, w = 0.0, h = 0.0, ua = 0.0, ga = 0.0
                        um.getArea shF[i] &x &y &w &h &ua &ga
                        if ua > 1e-14 and ga > 0 do P[i] = MT_ScalePts P[i] (sqrt (ga / ua))
                    )
                )

                -- UV vertex -> güncel konum
                local posOf = #()
                for i = 1 to n do for k = 1 to shV[i].count do posOf[shV[i][k]] = P[i][k]

                -- Adaları C# paketleyiciye ver (döndürmede başlangıç: en sıkı dikdörtgen açısı)
                packer.Clear()
                for i = 1 to n do
                (
                    local baseAng = 0.0
                    if rotMode > 1 and P[i].count >= 3 do
                    (
                        local hull = MT_Hull2D (MT_Pts2D P[i])
                        if hull.count >= 3 do baseAng = -((MT_BestAngle hull)[1])
                    )
                    packer.AddIsland (MT_IslandCsv um shF[i] posOf) (baseAng as float)
                )

                local res = packer.Pack texSize (padPx as float) (rotMode - 1) 0.0 512
                if res == undefined or res == "" then
                (
                    format "MaxTools: shape-based layout failed, falling back to box packer.\n"
                    MT_UV_PackBoxes texSize padPx (rotMode > 1) equalize
                )
                else
                (
                    local parts = filterString res "|"
                    local head = filterString parts[1] ","
                    local sc = head[1] as float
                    local fill = ((head[2] as float) * 100.0) as integer
                    undo "UV Pack" on
                    (
                        for i = 1 to n do
                        (
                            local pv = filterString parts[i + 1] ","
                            MT_ApplyPlacement um shV[i] P[i] (pv[1] as float) (pv[2] as float) (pv[3] as float) sc
                        )
                    )
                    MaxTools_Progress 100
                    MaxTools_Status ("UV  ·  " + n as string + " islands packed, area coverage %" + fill as string + \
                                     " (" + texSize as string + " px, " + padPx as string + " px padding).") type:#ok
                )
            )
        )
    )
)

-- =========================================
-- ARAÇLAR: İSİMLENDİRME
-- =========================================
fn MT_CleanName s =
(
    local trPairs = #(#("ç","c"), #("Ç","C"), #("ğ","g"), #("Ğ","G"), #("ı","i"), #("İ","I"), \
                      #("ö","o"), #("Ö","O"), #("ş","s"), #("Ş","S"), #("ü","u"), #("Ü","U"))
    for p in trPairs do s = substituteString s p[1] p[2]

    local valid = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
    local out = ""
    for i = 1 to s.count do
    (
        local ch = s[i]
        out += (if findString valid ch != undefined then ch else "_")
    )
    while findString out "__" != undefined do out = substituteString out "__" "_"
    out = trimRight (trimLeft out "_") "_"
    if out == "" do out = "Object"
    out
)

fn MT_NameAddFix pre suf =
(
    local objs = selection as array
    if objs.count == 0 then MaxTools_Status "Name  ·  Please select objects." type:#warn
    else if pre == "" and suf == "" then MaxTools_Status "Name  ·  Enter a prefix or suffix." type:#warn
    else
    (
        undo "Add Prefix / Suffix" on
        (
            for o in objs do
            (
                local n = o.name
                if pre != "" and not (matchPattern n pattern:(pre + "*") ignoreCase:false) do n = pre + n
                if suf != "" and not (matchPattern n pattern:("*" + suf) ignoreCase:false) do n = n + suf
                o.name = n
            )
        )
        MaxTools_Status ("Name  ·" + objs.count as string + " objects updated.") type:#ok
    )
)

fn MT_NameRename base startNum pad =
(
    local objs = selection as array
    if objs.count == 0 then MaxTools_Status "Name  ·  Please select objects." type:#warn
    else if base == "" then MaxTools_Status "Name  ·  Enter a new name." type:#warn
    else
    (
        local fmt = "0" + pad as string + "d"
        undo "Rename + Number" on
        (
            for i = 1 to objs.count do
                objs[i].name = base + "_" + (formattedPrint (startNum + i - 1) format:fmt)
        )
        MaxTools_Status ("Name  ·" + objs.count as string + " objects renamed.") type:#ok
    )
)

fn MT_NameReplace findTxt replTxt =
(
    local objs = selection as array
    if objs.count == 0 then MaxTools_Status "Name  ·  Please select objects." type:#warn
    else if findTxt == "" then MaxTools_Status "Name  ·  Enter text to find." type:#warn
    else
    (
        local cnt = 0
        undo "Find / Replace" on
        (
            for o in objs do
            (
                local n = substituteString o.name findTxt replTxt
                if n != o.name do (o.name = n; cnt += 1)
            )
        )
        MaxTools_Status ("Name  ·" + cnt as string + " names changed.") type:(if cnt > 0 then #ok else #warn)
    )
)

fn MT_NameClean =
(
    local objs = selection as array
    if objs.count == 0 then MaxTools_Status "Name  ·  Please select objects." type:#warn
    else
    (
        local cnt = 0
        undo "Clean Names" on
        (
            for o in objs do
            (
                local n = MT_CleanName o.name
                if n != o.name do (o.name = n; cnt += 1)
            )
        )
        MaxTools_Status ("Name  ·" + cnt as string + " names cleaned.") type:#ok
    )
)

-- =========================================
-- ARAÇLAR: LOD
-- =========================================
-- ProOptimizer özellik adları sürümden sürüme değişebildiği için alternatifleri dener
fn MT_TrySet m props val =
(
    local ok = false
    for p in props while not ok do
        if isProperty m p do ok = (try (setProperty m p val; true) catch false)
    if not ok do format "MaxTools: could not set ProOptimizer property: %\n" props
    ok
)

fn MT_TriCount n =
(
    local m = snapshotAsMesh n
    local t = m.numfaces
    delete m
    t
)

-- opts: #(kenarModu, uvKoru, normalKoru, materyalKoru, polyCevir)
fn MT_MakeLOD src pct newName opts =
(
    local c = copy src
    c.name = newName

    local po = ProOptimizer()
    addModifier c po

    -- 0: Crunch Borders, 1: Protect Borders, 2: Exclude Borders
    MT_TrySet po #(#OptimizationMode) opts[1]
    MT_TrySet po #(#KeepUV, #KeepTextures) opts[2]
    if opts[2] do MT_TrySet po #(#KeepUVBoundaries, #KeepUVBoundary, #UVBoundaries) true
    MT_TrySet po #(#KeepNormals) opts[3]
    MT_TrySet po #(#LockMat, #KeepMaterialBoundaries) opts[4]
    MT_TrySet po #(#PreventFlip) true
    MT_TrySet po #(#VertexPercent) (pct as float)

    -- ProOptimizer hesaplamayı Modify panelinde aktifken yapar
    max modify mode
    select c
    modPanel.setCurrentObject po
    po.Calculate = true
    MT_TrySet po #(#VertexPercent) (pct as float)

    if opts[5] do convertTo c Editable_Poly
    c
)

-- Bir kaynağa bağlı sonuç objeleri (LOD / collision): prop = kaynak handle
fn MT_Linked prop h = (for s in objects where (getUserProp s prop) == h collect s)

-- Seçimdeki sonuç objelerini (prop ile bağlı) kaynağına çevirir; diğerlerinde filtre uygulanır
fn MT_SourcesOf prop filterFn =
(
    local res = #()
    for o in selection do
    (
        local h = getUserProp o prop
        if h != undefined then
        (
            local sn = maxOps.getNodeByHandle h
            if sn != undefined and isValidNode sn do appendIfUnique res sn
        )
        else if filterFn o do appendIfUnique res o
    )
    res
)

fn MT_IsGeo o = superClassOf o == GeometryClass and not (isGroupHead o)

fn MT_LOD cnt pcts opts renameLOD0 offset =
(
    -- LOD kopyası seçiliyse kaynağına dön; önceki LOD'lar silinip yeniden üretilir (çoğalmaz)
    local srcs = MT_SourcesOf "MT_LODSrc" MT_IsGeo
    -- Canlı güncelleme yalnızca LOD'u olan objeleri günceller
    if MT_LiveRun do srcs = for sn in srcs where (MT_Linked "MT_LODSrc" sn.inode.handle).count > 0 collect sn
    if srcs.count == 0 then MaxTools_Status "LOD  ·  Please select geometry." type:#warn
    else
    (
        local created = #()
        local report = ""
        local total = srcs.count * cnt
        local done = 0

        undo "Create LODs" on
        (
            for src in srcs do
            (
                delete (MT_Linked "MT_LODSrc" src.inode.handle)
                local baseName = src.name
                if matchPattern baseName pattern:"*_LOD0" do baseName = substring baseName 1 (baseName.count - 5)
                if renameLOD0 do src.name = baseName + "_LOD0"

                local w = src.max.x - src.min.x
                report = "LOD0 " + (MT_TriCount src) as string

                for i = 1 to cnt do
                (
                    MaxTools_Status ("LOD  ·  " + baseName + "_LOD" + i as string + " calculating...") type:#busy
                    windows.processPostedMessages()

                    local c = MT_MakeLOD src pcts[i] (baseName + "_LOD" + i as string) opts
                    setUserProp c "MT_LODSrc" src.inode.handle
                    if offset do move c [w * 1.25 * i, 0, 0]
                    append created c
                    report += " › " + (MT_TriCount c) as string

                    done += 1
                    MaxTools_Progress (100.0 * done / total)
                )
            )
            select srcs
        )

        MaxTools_Status ("LOD  ·  " + created.count as string + " LODs created. Tris:" + report) type:#ok
        format "MaxTools LOD: %\n" report
    )
)

-- =========================================
-- ARAÇLAR: COLLISION
-- =========================================
fn MT_IsColName n =
(
    matchPattern n pattern:"UCX_*" or matchPattern n pattern:"UBX_*" or matchPattern n pattern:"USP_*"
)

fn MT_IsColSource o = (MT_IsGeo o) and not (MT_IsColName o.name)

fn MT_ColName prefix src =
(
    local i = 1
    local n
    do
    (
        n = prefix + src.name + "_" + (formattedPrint i format:"02d")
        i += 1
    )
    while getNodeByName n != undefined
    n
)

fn MT_WorldVerts src =
(
    local m = snapshotAsMesh src
    local v = for i = 1 to m.numverts collect getVert m i
    delete m
    v
)

-- Küre üzerine eşit dağılmış yönlerde en uç noktaları seçer
fn MT_SampleExtremes verts nDirs =
(
    local ga = 180.0 * (3.0 - sqrt 5.0)  -- altın açı (derece)
    local picked = #{}
    for k = 0 to nDirs - 1 do
    (
        local y = 1.0 - (k as float / (nDirs - 1)) * 2.0
        local r = sqrt (amax 0.0 (1.0 - y * y))
        local d = [r * cos (ga * k), y, r * sin (ga * k)]

        local maxD = -1e30, minD = 1e30, iMax = 1, iMin = 1
        for i = 1 to verts.count do
        (
            local t = dot verts[i] d
            if t > maxD do (maxD = t; iMax = i)
            if t < minD do (minD = t; iMin = i)
        )
        picked[iMax] = true
        picked[iMin] = true
    )
    for i in picked collect verts[i]
)

fn MT_FaceNormal pts f =
(
    local c = cross (pts[f[2]] - pts[f[1]]) (pts[f[3]] - pts[f[1]])
    local l = length c
    if l < 1e-12 then [0,0,0] else c / l
)

-- Artımlı 3B convex hull. Yüzler dışa bakan #(a,b,c) indeks dizileri.
fn MT_HullFaces pts =
(
    local n = pts.count
    if n < 4 do return #()

    local i0 = 1, i1 = 0, i2 = 0, i3 = 0, best = 0.0
    for i = 1 to n do (local d = distance pts[i] pts[i0]; if d > best do (best = d; i1 = i))
    if best < 1e-6 do return #()
    local eps = best * 1e-5

    local dir = normalize (pts[i1] - pts[i0])
    best = 0.0
    for i = 1 to n do
    (
        local v = pts[i] - pts[i0]
        local d = length (v - dir * (dot v dir))
        if d > best do (best = d; i2 = i)
    )
    if i2 == 0 or best < eps do return #()

    local nrm = normalize (cross (pts[i1] - pts[i0]) (pts[i2] - pts[i0]))
    best = 0.0
    for i = 1 to n do
    (
        local d = abs (dot (pts[i] - pts[i0]) nrm)
        if d > best do (best = d; i3 = i)
    )
    if i3 == 0 or best < eps do return #()

    local cen = (pts[i0] + pts[i1] + pts[i2] + pts[i3]) / 4.0
    local faces = #()
    for f in #(#(i0,i1,i2), #(i0,i2,i3), #(i0,i3,i1), #(i1,i3,i2)) do
    (
        if dot (MT_FaceNormal pts f) (pts[f[1]] - cen) < 0 then append faces #(f[1], f[3], f[2])
        else append faces f
    )

    for p = 1 to n do
    (
        if p == i0 or p == i1 or p == i2 or p == i3 do continue
        local pt = pts[p]
        local vis = for f in faces collect ((dot (MT_FaceNormal pts f) (pt - pts[f[1]])) > eps)
        if findItem vis true == 0 do continue

        local edgeKeys = #()
        for k = 1 to faces.count where vis[k] do
        (
            local f = faces[k]
            append edgeKeys (f[1] * 1000 + f[2])
            append edgeKeys (f[2] * 1000 + f[3])
            append edgeKeys (f[3] * 1000 + f[1])
        )

        local newFaces = for k = 1 to faces.count where not vis[k] collect faces[k]
        for key in edgeKeys do
        (
            local a = key / 1000
            local b = key - a * 1000
            -- karşı yönlü kenar görünür yüzlerde yoksa ufuk kenarıdır
            if findItem edgeKeys (b * 1000 + a) == 0 do append newFaces #(a, b, p)
        )
        faces = newFaces
    )
    faces
)

fn MT_MakeConvex src nDirs =
(
    local verts = MT_WorldVerts src
    if verts.count < 4 do return undefined
    local pts = MT_SampleExtremes verts nDirs
    local faces = MT_HullFaces pts
    if faces.count == 0 do return undefined

    local remap = for i = 1 to pts.count collect 0
    local outV = #()
    for f in faces do
        for idx in f where remap[idx] == 0 do (append outV pts[idx]; remap[idx] = outV.count)
    local outF = for f in faces collect [remap[f[1]], remap[f[2]], remap[f[3]]]

    local c = mesh vertices:outV faces:outF
    c.pivot = src.pivot
    c
)

fn MT_MakeBox src =
(
    local tm = src.transform.rotationPart as matrix3
    tm.row4 = src.transform.pos
    local bb = nodeGetBoundingBox src tm
    local mn = bb[1], mx = bb[2]
    local b = Box width:(amax 0.01 (mx.x - mn.x)) length:(amax 0.01 (mx.y - mn.y)) height:(amax 0.01 (mx.z - mn.z))
    b.transform = (transMatrix [(mn.x + mx.x) / 2.0, (mn.y + mx.y) / 2.0, mn.z]) * tm
    convertToMesh b
    b
)

fn MT_MakeSphere src =
(
    local verts = MT_WorldVerts src
    local cen = (src.min + src.max) / 2.0
    local r = 0.0
    for v in verts do r = amax r (distance v cen)
    local s = Sphere radius:(amax 0.01 r) segs:16 pos:cen
    convertToMesh s
    s
)

-- Objenin kendi eksenlerinde, vertex koordinatlarından ızgara çizgileri çıkarır.
-- Böylece kapı/pencere kenarları ızgaraya tam oturur.
fn MT_AxisLines vals maxLines =
(
    sort vals
    local mn = vals[1]
    local mx = vals[vals.count]
    local ext = mx - mn
    if ext < 1e-4 do return undefined
    local tol = ext * 0.001
    local lines = #(mn)
    for v in vals where (v - lines[lines.count]) > tol do append lines v
    -- Çok karmaşık modelde eşit aralıklı ızgaraya düş
    if lines.count > maxLines + 1 do
        lines = for i = 0 to maxLines collect (mn + ext * i / maxLines)
    lines
)

fn MT_MakeParts src maxLines =
(
    local tm = src.transform.rotationPart as matrix3
    tm.row4 = src.transform.pos
    local itm = inverse tm

    -- Yerel uzayda vertex ve üçgenler
    local m = snapshotAsMesh src
    local lv = for i = 1 to m.numverts collect ((getVert m i) * itm)
    local tris = #()
    for i = 1 to m.numfaces do
    (
        local f = getFace m i
        local a = lv[f.x as integer], b = lv[f.y as integer], c = lv[f.z as integer]
        local d = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
        -- Yukarıdan bakınca alanı olmayan (dik) yüzler Z ışınını kesmez
        if abs d > 1e-9 do
            append tris #(a, b, c, d, amin a.x b.x c.x, amax a.x b.x c.x, amin a.y b.y c.y, amax a.y b.y c.y)
    )
    delete m
    if lv.count < 4 or tris.count == 0 do return #()

    local lx = MT_AxisLines (for v in lv collect v.x) maxLines
    local ly = MT_AxisLines (for v in lv collect v.y) maxLines
    local lz = MT_AxisLines (for v in lv collect v.z) maxLines
    if lx == undefined or ly == undefined or lz == undefined do return #()

    local nx = lx.count - 1, ny = ly.count - 1, nz = lz.count - 1
    local nxy = nx * ny
    local solid = #{}

    -- Her (x,y) sütununa Z yönünde ışın: kesişim sayısı tekse hücre objenin içinde.
    -- Işın noktası hücre ortasından hafif kaydırıldı ki üçgen köşegenlerine denk gelmesin.
    for i = 1 to nx do
    (
        local px = lx[i] + (lx[i+1] - lx[i]) * 0.637
        for j = 1 to ny do
        (
            local py = ly[j] + (ly[j+1] - ly[j]) * 0.571
            local zs = #()
            for t in tris where px >= t[5] and px <= t[6] and py >= t[7] and py <= t[8] do
            (
                local a = t[1], b = t[2], c = t[3], d = t[4]
                local u = ((b.x - px) * (c.y - py) - (c.x - px) * (b.y - py)) / d
                local v = ((c.x - px) * (a.y - py) - (a.x - px) * (c.y - py)) / d
                local w = 1.0 - u - v
                if u >= 0 and v >= 0 and w >= 0 do append zs (u * a.z + v * b.z + w * c.z)
            )
            if zs.count > 0 do
            (
                for k = 1 to nz do
                (
                    local zc = (lz[k] + lz[k+1]) / 2.0
                    local cnt = 0
                    for z in zs where z > zc do cnt += 1
                    if (mod cnt 2) == 1 do solid[i + (j - 1) * nx + (k - 1) * nxy] = true
                )
            )
        )
        windows.processPostedMessages()
    )

    -- Dolu hücreleri açgözlü (greedy) şekilde en büyük kutulara birleştir
    local used = #{}
    local boxes = #()
    for k = 1 to nz do for j = 1 to ny do for i = 1 to nx do
    (
        local id = i + (j - 1) * nx + (k - 1) * nxy
        if solid[id] and not used[id] do
        (
            local i2 = i
            while i2 < nx and solid[id + (i2 - i) + 1] and not used[id + (i2 - i) + 1] do i2 += 1

            local j2 = j
            local ok = true
            while ok and j2 < ny do
            (
                for ii = i to i2 while ok do
                (
                    local q = ii + j2 * nx + (k - 1) * nxy
                    if not solid[q] or used[q] do ok = false
                )
                if ok do j2 += 1
            )

            local k2 = k
            ok = true
            while ok and k2 < nz do
            (
                for jj = j to j2 while ok do
                    for ii = i to i2 while ok do
                    (
                        local q = ii + (jj - 1) * nx + k2 * nxy
                        if not solid[q] or used[q] do ok = false
                    )
                if ok do k2 += 1
            )

            for kk = k to k2 do for jj = j to j2 do for ii = i to i2 do
                used[ii + (jj - 1) * nx + (kk - 1) * nxy] = true
            append boxes #(i, i2, j, j2, k, k2)
        )
    )

    -- Kutuları objenin yönünde oluştur
    local result = #()
    for bx in boxes do
    (
        local x0 = lx[bx[1]], x1 = lx[bx[2] + 1]
        local y0 = ly[bx[3]], y1 = ly[bx[4] + 1]
        local z0 = lz[bx[5]], z1 = lz[bx[6] + 1]
        local b = Box width:(x1 - x0) length:(y1 - y0) height:(z1 - z0)
        b.transform = (transMatrix [(x0 + x1) / 2.0, (y0 + y1) / 2.0, z0]) * tm
        convertToMesh b
        append result b
    )
    result
)

-- colType: 1 convex, 2 parçalı, 3 box, 4 sphere
fn MT_Collision colType detail grid mergeParts =
(
    -- Collision seçiliyse kaynağına dön; önceki collision'lar silinip yeniden üretilir (çoğalmaz)
    local srcs = MT_SourcesOf "MT_ColSrc" MT_IsColSource
    -- Canlı güncelleme yalnızca collision'ı olan objeleri günceller
    if MT_LiveRun do srcs = for sn in srcs where (MT_Linked "MT_ColSrc" sn.inode.handle).count > 0 collect sn
    if srcs.count == 0 then MaxTools_Status "Collision  ·  Please select geometry." type:#warn
    else
    (
        local prefix = (#("UCX_", "UCX_", "UBX_", "USP_"))[colType]
        local created = #()
        local failed = 0
        MaxTools_Status "Collision  ·  Creating..." type:#busy
        windows.processPostedMessages()

        undo "Create Collision" on
        (
            for src in srcs do
            (
                delete (MT_Linked "MT_ColSrc" src.inode.handle)
                local parts = case colType of
                (
                    1: #(MT_MakeConvex src detail)
                    2: MT_MakeParts src grid
                    3: #(MT_MakeBox src)
                    4: #(MT_MakeSphere src)
                )
                parts = for c in parts where c != undefined collect c

                -- Kutuları tek objeye al (meshop.attach weld yapmaz, parçalar ayrık kalır)
                if colType == 2 and mergeParts and parts.count > 1 do
                (
                    for i = 2 to parts.count do meshop.attach parts[1] parts[i]
                    parts[1].pivot = src.pivot
                    parts = #(parts[1])
                )

                if parts.count == 0 then failed += 1
                else
                (
                    for c in parts do
                    (
                        c.name = MT_ColName prefix src
                        setUserProp c "MT_ColSrc" src.inode.handle
                        c.wirecolor = color 255 110 0
                        c.renderable = false
                        c.xray = true
                        append created c
                    )
                )
            )
            if created.count > 0 do select created
        )

        local msg = "Collision  ·  " + created.count as string + " collision mesh(es) created."
        if failed > 0 do msg += " " + failed as string + " objects skipped (flat/invalid)."
        MaxTools_Status msg type:(if failed > 0 then #warn else #ok)
    )
)

-- =========================================
-- ARAÇLAR: KABLO / BANT
-- Rota noktaları: yalnızca "CablePoint_R<rota>_<no>" adlı Dummy objeler (başka dummy'ler hiç alınmaz).
-- Ad oluşturulurken verilir ve değişmez; sıra noktadaki "MT_CableOrder" user property'sindedir.
-- Noktaya özel ayar: "MT_C_<anahtar>" user property. Rota ayarları: File Properties > Custom "MTCable_R<rota>".
-- Bir noktadaki ayar o noktadan sonraki aralığı belirler; karmaşa ve yayılma iki nokta arasında yumuşak geçer.
-- Üretilen kablolar "Cable_R<rota>_<no>" (+ "MT_CableRoute" user property); her Generate'te yeniden oluşturulur.
-- =========================================
global MT_CableKeys = #("cSag", "cStiff", "cTangle", "cTwist", "cSpread", "cSurf", "cCount", "cThick", "cSides", "cSect", "cSeed", "cDetail", "cPoly")
global MT_CableDefs = #("10", "30", "20", "0", "100", "1", "4", "1cm", "6", "1", "1", "4", "0")
global MT_CablePtKeys = #("cSag", "cStiff", "cTangle", "cTwist", "cSpread", "cSurf")

fn MT_IsDigits s =
(
    local ok = s.count > 0
    for i = 1 to s.count while ok do ok = (findString "0123456789" s[i]) != undefined
    ok
)

-- "CablePoint_R2_07" -> #(2, 7); kalıba tam uymuyorsa undefined
fn MT_CableParse nm =
(
    local tk = filterString nm "_" splitEmptyTokens:true
    if tk.count == 3 and tk[1] == "CablePoint" and tk[2].count > 1 and tk[2][1] == "R" and (MT_IsDigits (substring tk[2] 2 -1)) and (MT_IsDigits tk[3]) then
        #((substring tk[2] 2 -1) as integer, tk[3] as integer)
    else undefined
)

fn MT_CablePtName r n = "CablePoint_R" + r as string + "_" + (formattedPrint n format:"02d")
fn MT_CableIsPoint o = (classOf o == Dummy and (MT_CableParse o.name) != undefined)
fn MT_CableIsCable o = ((getUserProp o "MT_CableRoute") != undefined)
fn MT_CableCmp a b = (if a[1] < b[1] then -1 else if a[1] > b[1] then 1 else 0)

-- Rotanın sahnedeki noktaları, sıraya göre (sırası olmayanlar ad numarasıyla sona)
fn MT_CablePoints r =
(
    local items = #()
    for o in helpers where classOf o == Dummy do
    (
        local pr = MT_CableParse o.name
        if pr != undefined and pr[1] == r do
        (
            local ord = try ((getUserProp o "MT_CableOrder") as float) catch undefined
            local k = if ord == undefined then 1e6 + pr[2] else ord + pr[2] * 1e-5
            append items #(k, o)
        )
    )
    qsort items MT_CableCmp
    local res = #()
    for it in items do append res it[2]
    res
)

-- Yeni nokta numarası: rotadaki en büyük numara + 1 (silinen numara tekrar kullanılmaz)
fn MT_CableNextNum r =
(
    local mx = 0
    for o in helpers where classOf o == Dummy do
    (
        local pr = MT_CableParse o.name
        if pr != undefined and pr[1] == r and pr[2] > mx do mx = pr[2]
    )
    mx + 1
)

fn MT_CableWriteOrder pts = (for i = 1 to pts.count do setUserProp pts[i] "MT_CableOrder" i)

-- ----- Ayar saklama -----
fn MT_CablePropName r = "MTCable_R" + r as string

fn MT_CableRouteStr r =
(
    local i = fileProperties.findProperty #custom (MT_CablePropName r)
    if i > 0 then (fileProperties.getPropertyValue #custom i) as string else ""
)

-- "a=1;b=2" içinden anahtarın değeri (yoksa undefined)
fn MT_CableKV str key =
(
    local res = undefined
    for part in (filterString str ";") while res == undefined do
    (
        local kv = filterString part "="
        if kv.count == 2 and kv[1] == key do res = kv[2]
    )
    res
)

fn MT_CableDefault key = (local i = findItem MT_CableKeys key; if i > 0 then MT_CableDefs[i] else "0")

fn MT_CableRouteGet r key =
(
    local v = MT_CableKV (MT_CableRouteStr r) key
    if v == undefined then MT_CableDefault key else v
)

fn MT_CableRouteWrite r str =
(
    local nm = MT_CablePropName r
    if (fileProperties.findProperty #custom nm) > 0 do fileProperties.deleteProperty #custom nm
    fileProperties.addProperty #custom nm str
)

fn MT_CableRouteSet r key val =
(
    local s = ""
    for k in MT_CableKeys do s += k + "=" + (if k == key then val else MT_CableRouteGet r k) + ";"
    MT_CableRouteWrite r s
)

fn MT_CablePtGet o key =
(
    local v = getUserProp o ("MT_C_" + key)
    if v == undefined then undefined else v as string
)

-- Noktadaki geçerli değer: noktaya özel varsa o, yoksa rotanınki
fn MT_CableVal r o key =
(
    local v = MT_CablePtGet o key
    if v == undefined then MT_CableRouteGet r key else v
)

-- Metin değeri sayıya çevirir; geçersizse varsayılan
fn MT_CableNum v key =
(
    local x = try (v as float) catch undefined
    if x == undefined then (MT_CableDefault key) as float else x
)

fn MT_CableHasOv o =
(
    local f = false
    for k in MT_CablePtKeys while not f do f = (MT_CablePtGet o k) != undefined
    f
)

-- User property satırını siler
fn MT_CableDelProp o key =
(
    local out = ""
    for ln in (filterString (getUserPropBuffer o) "\r\n") do
    (
        local kv = filterString ln "="
        if not (kv.count > 0 and (trimLeft (trimRight kv[1])) == key) do out += ln + "\r\n"
    )
    setUserPropBuffer o out
)

-- ----- Arayüz eşitleme -----
fn MT_CableRoute =
(
    local r = if MT_UIAlive() then MT_UI.GetInt "cblRoute" else 1
    if r < 1 then 1 else r
)

-- Sahnedeki (noktası ya da kayıtlı ayarı olan) rotalar
fn MT_CableRoutes =
(
    local rs = #()
    for o in helpers where classOf o == Dummy do
    (
        local pr = MT_CableParse o.name
        if pr != undefined do appendIfUnique rs pr[1]
    )
    for i = 1 to (fileProperties.getNumProperties #custom) do
    (
        local nm = fileProperties.getPropertyName #custom i
        if matchPattern nm pattern:"MTCable_R*" do
        (
            local v = try ((substring nm 10 -1) as integer) catch undefined
            if v != undefined do appendIfUnique rs v
        )
    )
    sort rs
)

-- Listede seçili noktalar (sahnede hâlâ var olanlar)
fn MT_CableSelNodes =
(
    local res = #()
    if MT_UIAlive() do
        for nm in (filterString (MT_UI.CableSelNames()) "\n") do
        (
            local o = getNodeByName nm exact:true
            if o != undefined and (MT_CableIsPoint o) do append res o
        )
    res
)

-- Seçili noktalarda bir ayarın durumu: #(gösterilecek değer, bayrak) bayrak: 0 rotadan, 1 hepsinde aynı özel değer, 2 karışık
fn MT_CableOvState sel key rv =
(
    local ovs = #()
    for o in sel do
    (
        local v = MT_CablePtGet o key
        if v != undefined do append ovs v
    )
    if ovs.count == 0 then #(rv, 0)
    else
    (
        local same = ovs.count == sel.count
        for v in ovs while same do same = (v == ovs[1])
        #(ovs[1], if same then 1 else 2)
    )
)

fn MT_CableShowSettings =
(
    if MT_UIAlive() do
    (
        local r = MT_CableRoute()
        local sel = MT_CableSelNodes()
        local data = ""
        for k in MT_CableKeys do
        (
            local st = #(MT_CableRouteGet r k, 0)
            if sel.count > 0 and (findItem MT_CablePtKeys k) > 0 do st = MT_CableOvState sel k st[1]
            data += k + "=" + st[1] + "=" + (st[2] as string) + ";"
        )
        local lbl = if sel.count == 0 then ("Route " + r as string + " defaults  ·  select points to override") \
                    else (sel.count as string + " point(s) selected  ·  per-point overrides")
        MT_UI.CableShow data lbl (sel.count > 0)
    )
)

-- Rota listesini, nokta listesini ve ayarları panele gönderir
fn MT_CableRefreshUI =
(
    if MT_UIAlive() do
    (
        local r = MT_CableRoute()
        local rs = MT_CableRoutes()
        if (findItem rs r) == 0 do (append rs r; sort rs)
        local csv = ""
        for v in rs do csv += v as string + ","
        MT_UI.CableSetRoutes csv r
        local items = ""
        for o in (MT_CablePoints r) do items += o.name + "|" + (if MT_CableHasOv o then "1" else "0") + "\n"
        MT_UI.CableSetList items
        MT_CableShowSettings()
        try (MT_CableWatch()) catch()
    )
    OK
)

-- Ayar değişti: listede nokta seçiliyse ve ayar noktaya özel olabiliyorsa noktalara, değilse rotaya yazılır
fn MT_CableSet key val =
(
    local sel = MT_CableSelNodes()
    if sel.count > 0 and (findItem MT_CablePtKeys key) > 0 then
        for o in sel do setUserProp o ("MT_C_" + key) val
    else MT_CableRouteSet (MT_CableRoute()) key val
    MT_CableRefreshUI()
)

fn MT_CableClear keys =
(
    local sel = MT_CableSelNodes()
    if sel.count == 0 then MaxTools_Status "Cables  ·  Select points in the list first." type:#warn
    else
    (
        for o in sel do for k in keys do MT_CableDelProp o ("MT_C_" + k)
        MT_CableRefreshUI()
        MaxTools_Status ("Cables  ·  Overrides cleared on " + sel.count as string + " point(s).") type:#ok
    )
)

-- Rotayı varsayılan ayarlara döndürür; noktalarda özel ayar varsa onları da silmeyi sorar
fn MT_CableResetDefaults =
(
    local r = MT_CableRoute()
    local pts = MT_CablePoints r
    local nOv = 0
    for o in pts do if MT_CableHasOv o do nOv += 1
    local clearPts = false
    if nOv > 0 do
        clearPts = queryBox ("Route " + r as string + " settings will be reset to defaults.\n\n" + nOv as string + \
                             " point(s) also have their own settings. Clear those too?") title:"MaxTools"
    local s = ""
    for i = 1 to MT_CableKeys.count do s += MT_CableKeys[i] + "=" + MT_CableDefs[i] + ";"
    MT_CableRouteWrite r s
    if clearPts do for o in pts do for k in MT_CablePtKeys do MT_CableDelProp o ("MT_C_" + k)
    MT_CableRefreshUI()
    MaxTools_Status ("Cables  ·  Route " + r as string + " reset to defaults" + (if clearPts then " (point overrides cleared)." else ".")) type:#ok
)

fn MT_CableSelect =
(
    local sel = MT_CableSelNodes()
    if sel.count > 0 do
    (
        with undo off (select sel)
        redrawViews()
    )
    MT_CableShowSettings()
)

fn MT_CableZoom =
(
    local sel = MT_CableSelNodes()
    if sel.count > 0 do
    (
        select sel
        max zoomext sel
    )
)

-- ----- Nokta ekleme / silme / sıra -----
fn MT_CableDummySize =
(
    local s = try (units.decodeValue "10cm") catch undefined
    if s == undefined or s <= 0 then 10.0 else s
)

-- Işının sahnede çarptığı ilk yüzey (kablolar ve gizli objeler hariç); yoksa undefined
fn MT_CableSurfaceHit rr =
(
    local best = undefined, bestD = 1e30
    local hits = try (intersectRayScene rr) catch #()
    for hh in hits do
    (
        local nd = hh[1]
        if isValidNode nd and not nd.isHidden and not (MT_CableIsCable nd) do
        (
            local d = distance rr.pos hh[2].pos
            if d < bestD do (bestD = d; best = hh[2].pos)
        )
    )
    best
)

-- Etkin görünümde, tıklanan noktadan geçen görüş ışını
fn MT_CableViewRay p =
(
    local vtm = inverse (getViewTM())
    if viewport.IsPerspView() then
    (
        local eye = vtm.row4
        ray eye (normalize (p - eye))
    )
    else
    (
        local dir = -(normalize vtm.row3)
        ray (p - dir * 1e5) dir
    )
)

-- Görünümde tıklayarak art arda nokta koyar (sağ tık / Esc bitirir). Listede seçili nokta varsa arkasına eklenir.
fn MT_CableAddPoints =
(
    local r = MT_CableRoute()
    local pts = MT_CablePoints r
    local insertAt = pts.count + 1
    local selIdx = 0
    for o in MT_CableSelNodes() do
    (
        local i = findItem pts o
        if i > selIdx do selIdx = i
    )
    if selIdx > 0 do insertAt = selIdx + 1
    local sz = MT_CableDummySize()
    local added = 0, done = false
    MaxTools_Status "Cables  ·  Click in a viewport to place points (snaps work). Right-click or Esc to finish." type:#busy
    while not done do
    (
        local p = pickPoint snap:#3D
        if classOf p != Point3 then done = true
        else
        (
            -- Snap kapalıyken tıklanan yüzeyin üstüne koy (yoksa ızgaraya)
            if not snapMode.active do
            (
                local hit = MT_CableSurfaceHit (MT_CableViewRay p)
                if hit != undefined do p = hit
            )
            undo "Add Cable Point" on
            (
                local dm = Dummy name:(MT_CablePtName r (MT_CableNextNum r)) boxsize:[sz, sz, sz] wirecolor:(color 40 200 80)
                dm.pos = p
                insertItem dm pts insertAt
                MT_CableWriteOrder pts
            )
            insertAt += 1
            added += 1
            MT_CableRefreshUI()
            MaxTools_Status ("Cables  ·  " + added as string + " point(s) placed. Keep clicking, right-click or Esc to finish.") type:#busy
        )
    )
    MaxTools_Status ("Cables  ·  " + added as string + " point(s) added to route " + r as string + ".") type:(if added > 0 then #ok else #info)
)

fn MT_CableRemove =
(
    local sel = MT_CableSelNodes()
    if sel.count == 0 then MaxTools_Status "Cables  ·  Select points in the list first." type:#warn
    else
    (
        local n = sel.count
        undo "Remove Cable Points" on (delete sel)
        MT_CableRefreshUI()
        MaxTools_Status ("Cables  ·  " + n as string + " point(s) removed.") type:#ok
    )
)

-- Paneldeki liste sırasını noktalara yazar (Up / Down sonrası)
fn MT_CableApplyOrder =
(
    local pts = #()
    for nm in (filterString (MT_UI.CableNames()) "\n") do
    (
        local o = getNodeByName nm exact:true
        if o != undefined and (MT_CableIsPoint o) do append pts o
    )
    undo "Reorder Cable Points" on (MT_CableWriteOrder pts)
    MT_CableRefreshUI()
)

-- ----- Rotalar -----
fn MT_CableNewRoute =
(
    local cur = MT_CableRoute()
    local rs = MT_CableRoutes()
    local n = 1
    for v in rs do if v >= n do n = v + 1
    if cur >= n do n = cur + 1
    -- Yeni rota mevcut rotanın ayarlarını devralır
    local s = ""
    for k in MT_CableKeys do s += k + "=" + (MT_CableRouteGet cur k) + ";"
    MT_CableRouteWrite n s
    MT_UI.CableSetRoutes "" n
    MT_CableRefreshUI()
    MaxTools_Status ("Cables  ·  Route " + n as string + " created. Use Add Points to place its points.") type:#ok
)

fn MT_CableDeleteRoute =
(
    local r = MT_CableRoute()
    local pts = MT_CablePoints r
    local cabs = for o in objects where (getUserProp o "MT_CableRoute") == r collect o
    local msg = "Delete route " + r as string + "?\n" + pts.count as string + " point(s) and " + cabs.count as string + " cable object(s) will be deleted."
    if queryBox msg title:"MaxTools" do
    (
        undo "Delete Cable Route" on (delete pts; delete cabs)
        local nm = MT_CablePropName r
        if (fileProperties.findProperty #custom nm) > 0 do fileProperties.deleteProperty #custom nm
        local rs = MT_CableRoutes()
        MT_UI.CableSetRoutes "" (if rs.count > 0 then rs[1] else 1)
        MT_CableRefreshUI()
        MaxTools_Status ("Cables  ·  Route " + r as string + " deleted.") type:#ok
    )
)

-- ----- Kablo geometrisi -----
fn MT_Sinh x = (exp x - exp (-x)) / 2.0
fn MT_Asinh x = log (x + sqrt (x * x + 1.0))
fn MT_Smooth01 t = (local u = amax 0.0 (amin 1.0 t); u * u * (3.0 - 2.0 * u))

-- Zincir eğrisi (catenary) parametresi: yatay mesafe d, yükseklik farkı hh, kablo uzunluğu ln. Gergin ise undefined.
fn MT_CatenaryA d hh ln =
(
    local target = sqrt (amax 0.0 (ln * ln - hh * hh))
    if target <= d * 1.0001 then undefined
    else
    (
        local lo = log (d * 1e-3), hi = log (d * 1e4)
        for it = 1 to 60 do
        (
            local md = (lo + hi) / 2.0
            local a = exp md
            local x = d / (2.0 * a)
            local v = if x > 40.0 then 1e30 else 2.0 * a * (MT_Sinh x)
            if v > target then lo = md else hi = md
        )
        exp ((lo + hi) / 2.0)
    )
)

-- Catenary yüksekliği (y(0)=0, y(d)=hh); sayısal olarak kararlı biçim
fn MT_CatenaryY x a x0 = 2.0 * a * (MT_Sinh ((x - 2.0 * x0) / (2.0 * a))) * (MT_Sinh (x / (2.0 * a)))

-- org noktasından aşağı ışınla en yüksek yüzeyin Z'si; yoksa undefined
fn MT_CableFloorZ cands org =
(
    local best = undefined
    local rr = ray org [0, 0, -1]
    for o in cands do
    (
        local hh = try (intersectRay o rr) catch undefined
        if hh != undefined and hh.pos.z <= org.z and (best == undefined or hh.pos.z > best) do best = hh.pos.z
    )
    best
)

-- Değişken pencereli kutu ortalaması (uçlar sabit kalır). win[j]: örnek sayısı olarak yarı pencere
fn MT_CableBlur pts win =
(
    local n = pts.count
    local pre = #([0, 0, 0])
    for j = 1 to n do append pre (pre[j] + pts[j])
    local res = #()
    for j = 1 to n do
    (
        local m = win[j]
        if m > j - 1 do m = j - 1
        if m > n - j do m = n - j
        append res ((pre[j + m + 1] - pre[j - m]) / (2.0 * m + 1.0))
    )
    res
)

-- Zemine oturtma: zemin aralığında kablo yere yatar, havada zeminin altına inmez. Dönüş: örnek başına zeminde olma (0..1)
fn MT_CableClamp cl flz sIdx gspan cr =
(
    local gnd = #()
    for j = 1 to cl.count do
    (
        local p = cl[j]
        local g = if gspan[sIdx[j]] then 1.0 else 0.0
        if flz[j] != undefined do
        (
            local top = flz[j] + cr
            if gspan[sIdx[j]] then p.z = top
            else
            (
                if p.z < top do p.z = top
                g = 1.0 - (amin 1.0 ((p.z - top) / (cr * 4.0)))
            )
            cl[j] = p
        )
        append gnd g
    )
    gnd
)

-- Rotanın orta çizgisi. Dönüş: #(noktalar, aralık no, aralık içi oran, zemin z, zeminde olma, sarkma derinliği)
fn MT_CableCenterline r pts cr cands h pSag pStf pW =
(
    local nPts = pts.count
    local dsz = MT_CableDummySize()
    -- Uç noktalar: zemindeyse kablo yarıçapı kadar yukarıda
    local anc = #(), gpt = #()
    for i = 1 to nPts do
    (
        local p = pts[i].pos
        local mode = (MT_CableNum (MT_CableVal r pts[i] "cSurf") "cSurf") as integer
        local fz = if mode == 3 then undefined else MT_CableFloorZ cands (p + [0, 0, amax (cr * 0.5) (dsz * 0.05)])
        local onG = false
        if mode == 2 then onG = true
        else if mode == 1 and fz != undefined do onG = (p.z - fz) <= (amax (cr * 3.0) (dsz * 0.6))
        append gpt onG
        append anc (if onG then [p.x, p.y, (if fz != undefined then fz else p.z) + cr] else p)
    )

    -- Ham örnekler: zemin aralığı düz çizgi, hava aralığı zincir eğrisi
    local cl = #(), sIdx = #(), frc = #(), chz = #(), gspan = #(), droop = #(), spanLen = #()
    for i = 1 to nPts - 1 do
    (
        local a = anc[i], b = anc[i + 1]
        local onGround = gpt[i] and gpt[i + 1]
        local sag = if onGround then 0.0 else pSag[i]
        local dxy = [b.x - a.x, b.y - a.y, 0]
        local d = length dxy
        local hh = b.z - a.z
        local chord = distance a b
        local cat = undefined
        if sag > 0.2 and d > chord * 0.01 do cat = MT_CatenaryA d hh (chord * (1.0 + sag / 100.0))
        local m = amax 4 ((ceil (chord * (1.0 + sag / 100.0) / h)) as integer)
        local u = if d > 1e-6 then dxy / d else [1, 0, 0]
        local x0 = 0.0
        if cat != undefined do x0 = d / 2.0 - cat * (MT_Asinh (hh / (2.0 * cat * (MT_Sinh (d / (2.0 * cat))))))
        local dmax = 0.0
        local lastJ = if i == nPts - 1 then m else m - 1
        for j = 0 to lastJ do
        (
            local f = j as float / m
            local lin = a + (b - a) * f
            local q = lin
            if cat != undefined do q = a + u * (d * f) + [0, 0, MT_CatenaryY (d * f) cat x0]
            if lin.z - q.z > dmax do dmax = lin.z - q.z
            append cl q
            append sIdx i
            append frc f
            append chz lin.z
        )
        append gspan onGround
        append droop dmax
        append spanLen chord
    )

    -- Zemin yüksekliği: seyrek örneklerde aşağı ışın, aralar doğrusal
    local nS = cl.count
    local flz = #()
    for j = 1 to nS do append flz undefined
    local stepK = amax 1 ((ceil (nS / 300.0)) as integer)
    local lift = amax (cr * 4.0) (dsz * 0.5)
    local js = #()
    for j = 1 to nS by stepK do append js j
    if js[js.count] != nS do append js nS
    for j in js do flz[j] = MT_CableFloorZ cands [cl[j].x, cl[j].y, (amax chz[j] cl[j].z) + lift]
    for t = 1 to js.count - 1 do
    (
        local j0 = js[t], j1 = js[t + 1]
        local z0 = flz[j0], z1 = flz[j1]
        if z0 != undefined and z1 != undefined do
            for j = j0 + 1 to j1 - 1 do flz[j] = z0 + (z1 - z0) * (j - j0) / ((j1 - j0) as float)
    )
    MT_CableClamp cl flz sIdx gspan cr

    -- Sertlik: köşeleri yuvarlar, sert kablo daha geniş yay çizer ve daha az sarkar
    local win = #()
    for j = 1 to nS do
    (
        local i = sIdx[j]
        local st = (amax 0.0 (amin 100.0 pStf[i])) / 100.0
        local lmin = spanLen[i]
        if i > 1 do lmin = amin lmin spanLen[i - 1]
        if i < spanLen.count do lmin = amin lmin spanLen[i + 1]
        -- Dönüş en az demetin yarı genişliği kadar yumuşak olsun (yoksa içteki kablolar düğüm atar)
        local w = amax (cr * 2.0 + st * st * 0.5 * lmin) (amin (pW[i] * 1.2) (lmin * 0.5))
        append win ((w / h) as integer)
    )
    cl = MT_CableBlur cl win
    cl = MT_CableBlur cl win
    local gnd = MT_CableClamp cl flz sIdx gspan cr
    #(cl, sIdx, frc, flz, gnd, droop)
)

-- Rota kendini kestiğinde sonraki geçiş öncekinin üstüne çıkar (kablolar iç içe geçmez, üstüne düşmüş gibi durur).
-- hw: örnek başına demet yarı genişliği, hh: yarı yüksekliği. cl yerinde değişir.
fn MT_CableLiftCrossings cl sArr hw hh =
(
    local nS = cl.count
    local stepC = amax 1 ((ceil (nS / 400.0)) as integer)
    local idx = #()
    for j = 1 to nS by stepC do append idx j
    local lift = #()
    for j = 1 to nS do append lift 0.0
    local crossed = false
    for a = 2 to idx.count do
    (
        local j = idx[a]
        local pj = cl[j]
        for b = 1 to a - 1 do
        (
            local i = idx[b]
            local wsum = hw[i] + hw[j]
            if sArr[j] - sArr[i] > wsum * 3.0 do
            (
                local qi = cl[i]
                local dx = pj.x - qi.x, dy = pj.y - qi.y
                local dxy = sqrt (dx * dx + dy * dy)
                if dxy < wsum do
                (
                    local zi = qi.z + lift[i]
                    local need = hh[i] + hh[j]
                    if pj.z < zi + need and pj.z > zi - need do
                    (
                        local k = amin 1.0 ((wsum - dxy) / (wsum * 0.3))
                        local l = (zi + need - pj.z) * k
                        if l > lift[j] do (lift[j] = l; crossed = true)
                    )
                )
            )
        )
    )
    if crossed do
    (
        -- Kaba örneklerden doldur, sonra genişletip yumuşat (rampa)
        for a = 1 to idx.count do
        (
            local j = idx[a]
            local jEnd = if a < idx.count then idx[a + 1] - 1 else nS
            for t = j + 1 to jEnd do lift[t] = lift[j]
        )
        local hwMax = 0.0
        for v in hw do if v > hwMax do hwMax = v
        local ds = sArr[nS] / (amax 1 (nS - 1))
        local m = amax 1 (amin 60 ((hwMax * 2.5 / (amax ds 1e-6)) as integer))
        local dil = #(), win = #()
        for j = 1 to nS do
        (
            local mx = 0.0
            for t = (amax 1 (j - m)) to (amin nS (j + m)) do if lift[t] > mx do mx = lift[t]
            append dil [mx, 0, 0]
            append win m
        )
        local sm = MT_CableBlur dil win
        for j = 1 to nS do
        (
            local p = cl[j]
            p.z += amax sm[j].x lift[j]
            cl[j] = p
        )
    )
    crossed
)

fn MT_CableSetProp o p v = (try (setProperty o p v) catch ())

-- Bant açısını -90..90 aralığına indirir (180° dönmüş bant aynı düzlemdedir); yere inerken gereksiz dönmeyi önler
fn MT_CableBandAngle a =
(
    local x = mod a 180.0
    if x < 0 do x += 180.0
    if x > 90.0 do x -= 180.0
    x
)

-- Yuvarlak kablo: renderable spline (kalınlık / kenar sayısı sonradan da değiştirilebilir)
fn MT_CableSpline pts th sides =
(
    local sp = SplineShape()
    addNewSpline sp
    for p in pts do addKnot sp 1 #smooth #curve p
    updateShape sp
    MT_CableSetProp sp #render_renderable true
    MT_CableSetProp sp #render_displayRenderMesh true
    MT_CableSetProp sp #render_useViewportSettings false
    MT_CableSetProp sp #render_thickness th
    MT_CableSetProp sp #render_sides sides
    MT_CableSetProp sp #render_mapcoords true
    MT_CableSetProp sp #steps 2
    sp
)

-- Yassı bant: dikdörtgen kesitli mesh (genişlik wd yönünde, kalınlık nd yönünde), UV boyuna
fn MT_CableRibbon pts wd nd wdt tk =
(
    local np = pts.count
    local vs = #(), fs = #(), tfs = #(), sg = #(), hid = #()
    for j = 1 to np do
    (
        local a = wd[j] * (wdt / 2.0), b = nd[j] * (tk / 2.0)
        append vs (pts[j] - a - b)
        append vs (pts[j] + a - b)
        append vs (pts[j] + a + b)
        append vs (pts[j] - a + b)
    )
    for j = 1 to np - 1 do
    (
        local o0 = (j - 1) * 4, o1 = j * 4
        local t0 = (j - 1) * 5, t1 = j * 5
        for k = 1 to 4 do
        (
            local k2 = (mod k 4) as integer + 1
            local grp = if k == 1 or k == 3 then 1 else 2
            append fs [o0 + k, o1 + k2, o0 + k2]; append tfs [t0 + k, t1 + k + 1, t0 + k + 1]; append sg grp; append hid 1
            append fs [o0 + k, o1 + k, o1 + k2]; append tfs [t0 + k, t1 + k, t1 + k + 1]; append sg grp; append hid 3
        )
    )
    local lv = (np - 1) * 4, lt = (np - 1) * 5
    append fs [1, 2, 3]; append tfs [1, 2, 3]; append sg 4; append hid 3
    append fs [1, 3, 4]; append tfs [1, 3, 4]; append sg 4; append hid 1
    append fs [lv + 1, lv + 3, lv + 2]; append tfs [lt + 1, lt + 3, lt + 2]; append sg 4; append hid 1
    append fs [lv + 1, lv + 4, lv + 3]; append tfs [lt + 1, lt + 4, lt + 3]; append sg 4; append hid 3

    local m = mesh vertices:vs faces:fs
    local per = 2.0 * (wdt + tk)
    local us = #(0.0, wdt / per, (wdt + tk) / per, (2.0 * wdt + tk) / per, 1.0)
    setNumTVerts m (np * 5)
    local s = 0.0
    for j = 1 to np do
    (
        if j > 1 do s += distance pts[j] pts[j - 1]
        for k = 1 to 5 do setTVert m ((j - 1) * 5 + k) [us[k], s / per, 0]
    )
    buildTVFaces m
    for f = 1 to fs.count do
    (
        setTVFace m f tfs[f]
        setFaceSmoothGroup m f (bit.set 0 sg[f] true)
        setEdgeVis m f hid[f] false
    )
    update m
    -- Dörtgen poligonlara çevir (gizli köşegenler kalkar, görüntüde nokta/iz kalmaz)
    convertTo m Editable_Poly
    m
)

-- Rotadaki tüm kabloları üretir; oluşturulan objeleri döndürür
fn MT_CableBuild r pts th =
(
    local cr = th / 2.0
    local nPts = pts.count
    local nC = (amax 1 (amin 50 (MT_CableNum (MT_CableRouteGet r "cCount") "cCount"))) as integer
    local sides = (amax 3 (amin 24 (MT_CableNum (MT_CableRouteGet r "cSides") "cSides"))) as integer
    local flat = (MT_CableNum (MT_CableRouteGet r "cSect") "cSect") == 2
    local seedBase = (MT_CableNum (MT_CableRouteGet r "cSeed") "cSeed") as integer
    local det = amax 1.0 (amin 10.0 (MT_CableNum (MT_CableRouteGet r "cDetail") "cDetail"))
    local toPoly = (MT_CableRouteGet r "cPoly") == "1"

    -- Nokta başına ayarlar (noktaya özel ya da rotanın)
    local pSag = #(), pStf = #(), pTan = #(), pTw = #(), pSpr = #()
    for o in pts do
    (
        append pSag (MT_CableNum (MT_CableVal r o "cSag") "cSag")
        append pStf (MT_CableNum (MT_CableVal r o "cStiff") "cStiff")
        append pTan (MT_CableNum (MT_CableVal r o "cTangle") "cTangle")
        append pTw (MT_CableNum (MT_CableVal r o "cTwist") "cTwist")
        append pSpr (MT_CableNum (MT_CableVal r o "cSpread") "cSpread")
    )

    local chordTot = 0.0
    local bmin = [1e30, 1e30, 1e30], bmax = [-1e30, -1e30, -1e30]
    for i = 1 to nPts do
    (
        local p = pts[i].pos
        if i > 1 do chordTot += distance p pts[i - 1].pos
        bmin.x = amin bmin.x p.x; bmin.y = amin bmin.y p.y; bmin.z = amin bmin.z p.z
        bmax.x = amax bmax.x p.x; bmax.y = amax bmax.y p.y; bmax.z = amax bmax.z p.z
    )
    local h = amax (chordTot * 1.5 / 1500.0) cr
    local mg = chordTot * 0.05 + cr * 40.0
    -- Zemin ışınları için aday objeler (rotanın çevresindeki görünür geometri, kablolar hariç)
    local cands = for o in geometry where not o.isHidden and not (MT_CableIsCable o) and o.max.x >= bmin.x - mg and o.min.x <= bmax.x + mg and \
                  o.max.y >= bmin.y - mg and o.min.y <= bmax.y + mg and o.min.z <= bmax.z + mg collect o

    local ringBase = if nC > 1 then cr / (sin (180.0 / nC)) else 0.0
    -- Nokta başına demet yarı genişliği (dönüşleri en az bu kadar yumuşatmak için)
    local pW = #()
    for i = 1 to nPts do append pW ((amax ringBase ((nC - 1) * cr)) * (amax 0.0 pSpr[i]) / 100.0 + cr)

    MaxTools_Status "Cables  ·  Computing the path..." type:#busy
    local res = MT_CableCenterline r pts cr cands h pSag pStf pW
    local cl = res[1], sIdx = res[2], frc = res[3], flz = res[4], gnd = res[5], droop = res[6]
    local nS = cl.count

    -- Örnek başına ayarlar: karmaşa ve yayılma noktalar arasında yumuşak geçer
    local tanS = #(), sprS = #()
    for j = 1 to nS do
    (
        local i = sIdx[j]
        local i2 = amin nPts (i + 1)
        local f = MT_Smooth01 frc[j]
        append tanS (pTan[i] + (pTan[i2] - pTan[i]) * f)
        append sprS (pSpr[i] + (pSpr[i2] - pSpr[i]) * f)
    )

    -- Rota kendini kesiyorsa sonraki geçiş öncekinin üstüne çıkar
    local sArr = #(0.0)
    for j = 2 to nS do append sArr (sArr[j - 1] + distance cl[j] cl[j - 1])
    local hw = #(), hh = #()
    for j = 1 to nS do
    (
        local spr = (amax 0.0 sprS[j]) / 100.0
        local amp = (tanS[j] / 100.0) * (cr * 4.0 + ringBase * 1.5)
        append hw ((amax ringBase ((nC - 1) * cr)) * spr + cr + amp * 0.5)
        append hh (cr + (1.0 - gnd[j]) * ringBase * spr)
    )
    MT_CableLiftCrossings cl sArr hw hh

    -- Yay uzunluğu
    sArr = #(0.0)
    for j = 2 to nS do append sArr (sArr[j - 1] + distance cl[j] cl[j - 1])
    local ltot = sArr[nS]
    local spanArc = #()
    for i = 1 to nPts - 1 do append spanArc 0.0
    for j = 2 to nS do spanArc[sIdx[j]] += sArr[j] - sArr[j - 1]

    -- Yerçekimine göre çerçeve: yan (yatay) ve üst vektörler
    local sideA = #(), upA = #(), tgA = #()
    local prevSide = [0, -1, 0]
    for j = 1 to nS do
    (
        local tg = cl[amin nS (j + 1)] - cl[amax 1 (j - 1)]
        tg = if (length tg) < 1e-9 then [1, 0, 0] else normalize tg
        local sd = cross tg [0, 0, 1]
        if (length sd) < 0.15 then
        (
            sd = prevSide - tg * (dot prevSide tg)
            sd = if (length sd) < 1e-6 then [1, 0, 0] else normalize sd
        )
        else sd = normalize sd
        prevSide = sd
        append sideA sd
        append upA (cross sd tg)
        append tgA tg
    )

    -- Eğrilik: dönüşün iç yönü ve yarıçapı (iç taraftaki kablolar bu yarıçapı aşamaz)
    local nIn = #(), rCur = #()
    for j = 1 to nS do
    (
        local j0 = amax 1 (j - 2), j1 = amin nS (j + 2)
        local ds = sArr[j1] - sArr[j0]
        local kv = if ds > 1e-9 then (tgA[j1] - tgA[j0]) / ds else [0, 0, 0]
        local kl = length kv
        append nIn (if kl > 1e-9 then kv / kl else [0, 0, 0])
        append rCur (if kl > 1e-9 then 1.0 / kl else 1e30)
    )

    -- Burgu açısı birikir
    local twA = #()
    local ang = 0.0
    for j = 1 to nS do
    (
        local i = sIdx[j]
        if j > 1 and spanArc[i] > 0 do ang += 360.0 * pTw[i] * (sArr[j] - sArr[j - 1]) / spanArc[i]
        append twA ang
    )

    local lam = cr * 40.0 * (1.0 + nC * 0.1)
    local taper = amin (ltot * 0.15) (lam * 0.5)
    local hOut = amax (cr * 24.0 / det) (ltot / 800.0)
    -- Uyarlanır yoğunluk: dönüş bu açıyı geçince yeni nokta (keskin dönüşlerde daha sık)
    local cosTurn = cos (6.0 + 24.0 / det)

    local made = #()
    for ci = 1 to nC do
    (
        seed (seedBase * 7919 + ci * 104729 + r * 31)
        local phase = 360.0 * (ci - 1) / nC
        local jr = random 0.8 1.0
        local ox = random 0.0 500.0, oy = random 0.0 500.0
        local jd = random 0.0 1.0
        local flatU = (ci - 1) - (nC - 1) / 2.0
        local spts = #(), wds = #(), nds = #()
        local nextS = 0.0
        local prevTa = MT_CableBandAngle (phase + 90.0)
        local lastT = tgA[1]
        for j = 1 to nS do
        (
            local g = gnd[j]
            local spr = sprS[j] / 100.0
            local th2 = phase + twA[j]
            -- Havada daire şeklinde demet, yerde yan yana
            local ur = (cos th2) * ringBase * spr * jr
            local vr = (sin th2) * ringBase * spr * jr
            local u = ur + (flatU * cr * 2.0 * spr - ur) * g
            local v = vr * (1.0 - g)
            -- Karmaşa: uçlarda sıfır, yerde yana kıvrılır
            local edge = amin sArr[j] (ltot - sArr[j])
            local env = if taper > 0 then MT_Smooth01 (edge / taper) else 1.0
            local amp = (tanS[j] / 100.0) * (cr * 4.0 + ringBase * 1.5) * env
            if amp > 0 do
            (
                local tt = sArr[j] / lam
                u += amp * (noise3 [tt + ox, oy, 0.37]) * (1.0 + g)
                v += amp * (noise3 [ox, tt + oy, 1.91]) * (1.0 - g)
            )
            -- Her kablo biraz farklı sarksın
            local dp = droop[sIdx[j]]
            if dp > 0 do v -= (1.0 - g) * dp * jd * (0.05 + 0.25 * tanS[j] / 100.0) * (sin (180.0 * frc[j]))
            local ofs = sideA[j] * u + upA[j] * v
            -- Keskin dönüşte iç taraf: kablo dönüş merkezini geçmesin (geçerse düğüm/patlama olur), içeride sıkışsın
            local di = dot ofs nIn[j]
            local lim = rCur[j] * 0.85
            if di > lim do ofs -= nIn[j] * (di - lim)
            local q = cl[j] + ofs
            if flz[j] != undefined and q.z < flz[j] + cr do q.z = flz[j] + cr
            if j == 1 or j == nS or sArr[j] >= nextS or (dot tgA[j] lastT) < cosTurn do
            (
                lastT = tgA[j]
                -- Bant yönü: demette çembere teğet (bantlar birbirine yaslanır), yerde düz; tek bantta yalnızca burgu
                local ta = if nC > 1 then MT_CableBandAngle (th2 + 90.0) else twA[j]
                ta *= 1.0 - g
                -- 180° eşdeğerlerinden öncekine en yakını (bant aniden ters dönmesin)
                if nC > 1 do
                (
                    while ta - prevTa > 90.0 do ta -= 180.0
                    while ta - prevTa < -90.0 do ta += 180.0
                    prevTa = ta
                )
                append spts q
                append wds (sideA[j] * (cos ta) + upA[j] * (sin ta))
                append nds (upA[j] * (cos ta) - sideA[j] * (sin ta))
                nextS = sArr[j] + hOut
            )
        )
        local obj = if flat then MT_CableRibbon spts wds nds th (th * 0.15) else MT_CableSpline spts th sides
        obj.name = "Cable_R" + r as string + "_" + (formattedPrint ci format:"02d")
        local gv = random 38 70
        obj.wirecolor = color gv gv (gv + 8)
        centerPivot obj
        setUserProp obj "MT_CableRoute" r
        if toPoly do convertTo obj Editable_Poly
        append made obj
        MaxTools_Progress (100.0 * ci / nC)
    )
    made
)

fn MT_CableGenerateRun r =
(
    local pts = MT_CablePoints r
    -- Liste ile sahne tutuyor mu? (yalnızca panelde gösterilen rota için)
    local missing = 0, extra = 0
    if MT_UIAlive() and r == MT_CableRoute() do
    (
        local listNames = filterString (MT_UI.CableNames()) "\n"
        local sceneNames = #()
        for o in pts do append sceneNames o.name
        for nm in listNames do if (findItem sceneNames nm) == 0 do missing += 1
        for nm in sceneNames do if (findItem listNames nm) == 0 do extra += 1
    )
    local go = true
    if missing + extra > 0 do
    (
        MT_CableRefreshUI()
        go = MT_LiveRun or queryBox ("The point list was out of date:\n" + missing as string + " listed point(s) no longer exist in the scene, " + \
                       extra as string + " new point(s) were found.\n\nThe list has been refreshed. Generate with the current " + \
                       pts.count as string + " point(s)?") title:"MaxTools"
    )
    if go do
    (
        local th = MT_DecodeLen (MT_CableRouteGet r "cThick") undefined
        if pts.count < 2 then MaxTools_Status "Cables  ·  The route needs at least 2 points." type:#warn
        else if th == undefined or th <= 0 then MaxTools_Status "Cables  ·  Invalid thickness (examples: 1cm, 8mm, 0.5)." type:#warn
        else
        (
            MaxTools_Status "Cables  ·  Generating..." type:#busy
            local made = #()
            undo "Generate Cable" on
            (
                local old = for o in objects where (getUserProp o "MT_CableRoute") == r collect o
                delete old
                made = MT_CableBuild r pts th
            )
            MaxTools_Progress 100
            redrawViews()
            MaxTools_Status ("Cables  ·  " + made.count as string + " cable(s) generated along " + pts.count as string + " points (route " + r as string + ").") type:#ok
        )
    )
)

-- Canlı güncelleme yalnızca kablosu zaten üretilmiş rotayı günceller (ilk üretim Generate Cables ile)
fn MT_CableGenerate =
(
    if MT_LiveRun and (MT_Linked "MT_CableRoute" (MT_CableRoute())).count == 0 then
        MaxTools_Status "Cables  ·  Live update: press Generate Cables first." type:#info
    else MT_CableGenerateRun (MT_CableRoute())
)

-- ----- Nokta taşınınca canlı güncelleme -----
-- Kablo noktalarına transform change handler bağlanır; taşınan noktanın rotası "kirli" işaretlenir,
-- panel fare bırakılınca (C# zamanlayıcı) "cblMovedLive" gönderir ve kirli rotalar bir kez yeniden üretilir.
global MT_CableDirty = #()

fn MT_CableMoved obj =
(
    local pr = if isValidNode obj then MT_CableParse obj.name else undefined
    if pr != undefined and MT_UIAlive() do
    (
        appendIfUnique MT_CableDirty pr[1]
        try (MT_UI.CablePointMoved()) catch()
    )
)

-- Sahnedeki tüm kablo noktalarını izle (liste her yenilendiğinde yeniden bağlanır)
fn MT_CableWatch =
(
    deleteAllChangeHandlers id:#MTCablePts
    local pts = for o in helpers where MT_CableIsPoint o collect o
    if pts.count > 0 do
        when transform pts changes id:#MTCablePts handleAt:#redrawViews obj do MT_CableMoved obj
)

-- Taşınan noktaların rotaları (kablosu zaten üretilmişse) yeniden üretilir
fn MT_CableRegenMoved =
(
    local rs = MT_CableDirty
    MT_CableDirty = #()
    for r in rs where (MT_Linked "MT_CableRoute" r).count > 0 do MT_CableGenerateRun r
)

-- =========================================
-- ARAÇLAR: KAPLAMA (parke / seramik) — her yüzeyde
-- Kaynak objenin kopyasından (snapshot) aynı düzlemdeki bağlı yüzler bölgelere ayrılır (duvar, zemin, tavan...);
-- her bölgede desen kendi düzleminde üretilip bölgenin üçgenlerine göre kırpılır (boşluklar dahil).
-- Kaynak obje değiştirilmez. Kırpılan kenarlar düz (bevelsiz) kalır. Sonuç "<kaynak>_Tiles" (+ MT_TileSrc prop).
-- 2B koordinatlar düzlemin dünyaya bağlı eksenlerinde: duvarda U yatay, V yukarı (sıralar oda boyunca hizalı).
-- =========================================
-- c, a->b'nin solunda mı (>0)
fn MT_TlSide a b c = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)

fn MT_TlArea pts =
(
    local s = 0.0, n = pts.count
    for i = 1 to n do
    (
        local q = pts[(mod i n) as integer + 1]
        s += pts[i].x * q.y - q.x * pts[i].y
    )
    s / 2.0
)

-- Yarım düzlem kırpma (a->b'nin solu içeride). flags[i]: pts[i]->pts[i+1] kenarı gerçek kenar mı (bevel alır)
-- Dönüş #(noktalar, bayraklar); kırpma çizgisi üzerindeki yeni kenarlar "kesik" (false) olur
fn MT_TlClipHalf pts flags a b =
(
    local outP = #(), inF = #()
    local n = pts.count
    for i = 1 to n do
    (
        local p1 = pts[i], p2 = pts[(mod i n) as integer + 1], fl = flags[i]
        local d1 = MT_TlSide a b p1, d2 = MT_TlSide a b p2
        local in1 = d1 >= 0, in2 = d2 >= 0
        if in1 and in2 then (append outP p2; append inF fl)
        else if in1 then (append outP (p1 + (p2 - p1) * (d1 / (d1 - d2))); append inF fl)
        else if in2 do
        (
            append outP (p1 + (p2 - p1) * (d1 / (d1 - d2))); append inF false
            append outP p2; append inF fl
        )
    )
    local m = outP.count
    local outF = for i = 1 to m collect inF[(mod i m) as integer + 1]
    #(outP, outF)
)

-- Dışbükey çokgeni CCW üçgene göre kırpar
fn MT_TlClipTri pts flags tri =
(
    local r = #(pts, flags)
    for k = 1 to 3 while r[1].count >= 3 do r = MT_TlClipHalf r[1] r[2] tri[k] tri[(mod k 3) as integer + 1]
    r
)

-- Çok yakın ardışık noktaları atar (sıfır uzunluklu kenar kalmasın)
fn MT_TlClean pts flags eps =
(
    local op = #(), ofl = #()
    local n = pts.count
    for i = 1 to n do
    (
        local q = pts[(mod i n) as integer + 1]
        if (distance pts[i] q) > eps do (append op pts[i]; append ofl flags[i])
    )
    #(op, ofl)
)

-- Kenar başına içe öteleme: gerçek kenar d kadar, kesik kenar 0 (dışbükey CCW çokgen)
fn MT_TlInset pts flags d =
(
    local n = pts.count
    local res = #()
    for i = 1 to n do
    (
        local ip = if i == 1 then n else i - 1
        local pPrev = pts[ip], pCur = pts[i], pNext = pts[(mod i n) as integer + 1]
        local e1 = normalize (pCur - pPrev), e2 = normalize (pNext - pCur)
        local d1 = if flags[ip] then d else 0.0
        local d2 = if flags[i] then d else 0.0
        local a1 = pPrev + [-e1.y, e1.x, 0] * d1
        local a2 = pCur + [-e2.y, e2.x, 0] * d2
        local den = e1.x * e2.y - e1.y * e2.x
        local q = a2
        if (abs den) >= 1e-6 do
        (
            local w = a2 - a1
            q = a1 + e1 * ((w.x * e2.y - w.y * e2.x) / den)
        )
        -- Sivri köşede kesişim çok uzağa kaçar (dev yüz oluşur): köşe noktası en fazla 3*d kayabilir
        if (distance q pCur) > d * 3.0 do
        (
            local bis = [-e1.y, e1.x, 0] * d1 + [-e2.y, e2.x, 0] * d2
            q = if (length bis) > 1e-9 then pCur + (normalize bis) * d else pCur
        )
        append res q
    )
    res
)

-- Çokgenin yaklaşık iç yarıçapı (2*Alan / Çevre): bevel bu parçaya sığar mı
fn MT_TlInRadius pts =
(
    local per = 0.0
    for i = 1 to pts.count do per += distance pts[i] pts[(mod i pts.count) as integer + 1]
    if per > 0 then 2.0 * (abs (MT_TlArea pts)) / per else 0.0
)

-- Derz payı kadar küçültülmüş dikdörtgen taş: #(köşeler CCW, uv başlangıcı, taş ekseni)
fn MT_TlRect x0 y0 x1 y1 g vertical =
(
    local hg = g / 2.0
    if (x1 - x0) <= g or (y1 - y0) <= g then undefined
    else #(#([x0 + hg, y0 + hg, 0], [x1 - hg, y0 + hg, 0], [x1 - hg, y1 - hg, 0], [x0 + hg, y1 - hg, 0]), \
           [x0, y0, 0], (if vertical then [0, 1, 0] else [1, 0, 0]))
)

-- Desen üretimi (desen uzayında, bmin/bmax kutusunu kaplar)
-- pat: 1 Grid, 2 Brick, 3 Random Planks, 4 Herringbone, 5 Basket Weave
fn MT_TlPattern pat bmin bmax len wid g offPct minPct offMax minW =
(
    local tiles = #()
    case pat of
    (
        1:
        (
            for y = (floor (bmin.y / wid)) * wid to bmax.y by wid do
                for x = (floor (bmin.x / len)) * len to bmax.x by len do
                    append tiles (MT_TlRect x y (x + len) (y + wid) g false)
        )
        2:
        (
            for y = (floor (bmin.y / wid)) * wid to bmax.y by wid do
            (
                local row = (floor (y / wid + 0.5)) as integer
                local sh = mod (row * len * offPct / 100.0) len
                for x = (floor ((bmin.x - sh) / len)) * len + sh - len to bmax.x by len do
                    append tiles (MT_TlRect x y (x + len) (y + wid) g false)
            )
        )
        3:
        (
            -- Parke (Floor Generator "Standard" gibi): her sıra bir öncekine göre offPct..offMax % kayar;
            -- tahta boyu minPct..100 %, sıra genişliği minW..100 % arasında
            local mnL = (amax 5.0 (amin 100.0 minPct)) / 100.0
            local mnW = (amax 5.0 (amin 100.0 minW)) / 100.0
            local o1 = amin offPct offMax, o2 = amax offPct offMax
            local shift = random 0.0 len
            local y = (floor (bmin.y / wid)) * wid
            while y < bmax.y do
            (
                local rw = wid * (random mnW 1.0)
                shift += len * (random o1 o2) / 100.0
                local sh = mod shift len
                local x = (floor ((bmin.x - sh) / len)) * len + sh - len
                while x < bmax.x do
                (
                    local l = if mnL >= 0.999 then len else len * (random mnL 1.0)
                    append tiles (MT_TlRect x y (x + l) (y + rw) g false)
                    x += l
                )
                y += rw
            )
        )
        4:
        (
            -- Balıksırtı: s*(L,-L) + k*(W,W) kafesinde yatay + dikey tahta çifti
            local s0 = (floor ((bmin.x - bmax.y) / (2.0 * len))) as integer - 1
            local s1 = (ceil ((bmax.x - bmin.y) / (2.0 * len))) as integer + 1
            local k0 = (floor ((bmin.x + bmin.y) / (2.0 * wid))) as integer - (ceil (len / wid)) as integer - 2
            local k1 = (ceil ((bmax.x + bmax.y) / (2.0 * wid))) as integer + 2
            for s = s0 to s1 do for k = k0 to k1 do
            (
                local hx = s * len + k * wid, hy = -s * len + k * wid
                if hx <= bmax.x and hx + len >= bmin.x and hy <= bmax.y and hy + wid + len >= bmin.y do
                (
                    append tiles (MT_TlRect hx hy (hx + len) (hy + wid) g false)
                    append tiles (MT_TlRect hx (hy + wid) (hx + wid) (hy + wid + len) g true)
                )
            )
        )
        5:
        (
            -- Hasır: n tahtalık kare bloklar, dama tahtası gibi yön değiştirir
            local nb = amax 1 ((floor (len / wid + 0.5)) as integer)
            local bs = nb * wid
            for qy = (floor (bmin.y / bs)) * bs to bmax.y by bs do
                for qx = (floor (bmin.x / bs)) * bs to bmax.x by bs do
                (
                    local horiz = (mod ((floor (qx / bs + 0.5)) + (floor (qy / bs + 0.5))) 2) == 0
                    for t = 0 to nb - 1 do
                        append tiles (if horiz then MT_TlRect qx (qy + t * wid) (qx + bs) (qy + (t + 1) * wid) g false \
                                      else MT_TlRect (qx + t * wid) qy (qx + (t + 1) * wid) (qy + bs) g true)
                )
        )
    )
    for t in tiles where t != undefined collect t
)

fn MT_TlRot p ca sa = [p.x * ca - p.y * sa, p.x * sa + p.y * ca, 0]

-- Noktaları döndürüp kaydırır (döngü içindeki collect "Bad free thunk" vermesin diye ayrı fonksiyon)
fn MT_TlXform pts ca sa off2 = (for p in pts collect (MT_TlRot p ca sa) + off2)

-- Bir parçayı (dışbükey 2B çokgen) taş olarak hacimlendirir ve acc'ye ekler.
-- acc: #(vs, fs, tvs, ids, hid). frame: #(U, V, N, düzlem uzaklığı).
-- uvInfo: #(başlangıç, eksen, boyut, kaydırma, çevirme U, çevirme V, fit) fit: undefined (gerçek ölçü) ya da
-- #(eksen min, eksen max, dik min, dik max): tahtanın tamamı UV'de 0..1 (kesik parça dokunun kendi kısmını gösterir)
fn MT_TlEmit acc pts flags bev h frame uvInfo matId tiltInfo =
(
    local vs = acc[1], fs = acc[2], tvs = acc[3], ids = acc[4], hid = acc[5]
    local axU = frame[1], axV = frame[2], axN = frame[3], axD = frame[4]
    local uo = uvInfo[1], ua = uvInfo[2], usz = uvInfo[3], uoff = uvInfo[4], sgU = uvInfo[5], sgV = uvInfo[6]
    local fit = uvInfo[7]
    local tc = tiltInfo[1], tax = tiltInfo[2], slope = tiltInfo[3]
    local up = [-ua.y, ua.x, 0]
    local n = pts.count
    local rings = #(pts)
    local zs = #(0.0)
    if bev > 0 then
    (
        append rings pts; append zs (h - bev)
        append rings (MT_TlInset pts flags bev); append zs h
    )
    else (append rings pts; append zs h)
    local base = #()
    for r = 1 to rings.count do
    (
        append base vs.count
        for i = 1 to n do
        (
            local p = rings[r][i]
            -- Taban halkası (r=1) yüzeyde; üstteki halkalar eğime göre yükselir / alçalır
            local z = zs[r] + (if r > 1 then (dot (p - tc) tax) * slope else 0.0)
            append vs (axU * p.x + axV * p.y + axN * (axD + z))
            local lp = p - uo
            if fit == undefined then
                append tvs [sgU * (dot lp ua) / usz + uoff.x, sgV * (dot lp up) / usz + uoff.y, 0]
            else
            (
                local fu = ((dot lp ua) - fit[1]) / (fit[2] - fit[1])
                local fv = ((dot lp up) - fit[3]) / (fit[4] - fit[3])
                append tvs [(if sgU < 0 then 1.0 - fu else fu), (if sgV < 0 then 1.0 - fv else fv), 0]
            )
        )
    )
    -- Yan yüzler (halka r -> r+1), köşegenler gizli
    for r = 1 to rings.count - 1 do
        for i = 1 to n do
        (
            local i2 = (mod i n) as integer + 1
            local a = base[r] + i, b = base[r] + i2, c = base[r + 1] + i2, d = base[r + 1] + i
            append fs [a, b, c]; append ids matId; append hid 4
            append fs [a, c, d]; append ids matId; append hid 1
        )
    -- Üst yüz (yelpaze), iç kenarlar gizli
    local tb = base[rings.count]
    for i = 2 to n - 1 do
    (
        append fs [tb + 1, tb + i, tb + i + 1]; append ids matId
        append hid ((if i > 2 then 1 else 0) + (if i < n - 1 then 4 else 0))
    )
)

-- Dörtgenin (iki üçgen) köşe kümesi (sırasız) metin anahtarı; iki parçanın aynı duvarı farklı köşegenle bölünse de eşleşir
fn MT_TlQuadKey f1 f2 =
(
    local a = #(f1.x as integer, f1.y as integer, f1.z as integer)
    for v in #(f2.x as integer, f2.y as integer, f2.z as integer) do appendIfUnique a v
    sort a
    local k = ""
    for v in a do k += (v as string) + "_"
    k
)

-- Bir taşın kırpılmış parçaları ayrı ayrı üretilir; ortak (çakışan) köşeleri birleştirilmezse taş birden çok element
-- olur ve CoronaMultiMap (element başına) aynı tahtanın parçalarına farklı doku verir. v0: taştan önceki köşe sayısı,
-- f0: yüz sayısı. Aralık dizinin sonunda olduğu için tekrarlar silinip yüzler yeniden numaralanır (UV köşeye paralel).
fn MT_TlWeldRange acc v0 f0 eps =
(
    local vs = acc[1], fs = acc[2], tvs = acc[3]
    local nv = vs.count
    local keepV = #(), keepT = #(), newIdx = #()
    for i = v0 + 1 to nv do
    (
        local p = vs[i]
        local hit = 0
        for k = 1 to keepV.count while hit == 0 do
            if (abs (keepV[k].x - p.x)) < eps and (abs (keepV[k].y - p.y)) < eps and (abs (keepV[k].z - p.z)) < eps do hit = k
        if hit == 0 do (append keepV p; append keepT tvs[i]; hit = keepV.count)
        append newIdx (v0 + hit)
    )
    if keepV.count < nv - v0 do
    (
        vs.count = v0
        tvs.count = v0
        for k = 1 to keepV.count do (append vs keepV[k]; append tvs keepT[k])
        for k = f0 + 1 to fs.count do
        (
            local f = fs[k]
            fs[k] = [newIdx[f.x - v0], newIdx[f.y - v0], newIdx[f.z - v0]]
        )
        -- Parçalar arasındaki iç duvarlar artık aynı 4 köşeyi paylaşan dörtgen çiftleri: ikisi de silinir.
        -- Duvar dörtgeni = ardışık iki üçgen (gizli kenar bayrakları 4 ve 1; MT_TlEmit böyle ekler)
        local ids = acc[4], hid = acc[5]
        local qf = #(), qk = #()
        for k = f0 + 1 to fs.count - 1 where hid[k] == 4 and hid[k + 1] == 1 do
        (
            append qf k
            append qk (MT_TlQuadKey fs[k] fs[k + 1])
        )
        local drop = #{}
        for i = 1 to qk.count do
            for j = i + 1 to qk.count where qk[i] == qk[j] and (qk[i].count > 0) do
            (
                drop[qf[i] - f0] = true; drop[qf[i] - f0 + 1] = true
                drop[qf[j] - f0] = true; drop[qf[j] - f0 + 1] = true
            )
        if not drop.isEmpty do
        (
            local nf = #(), ni = #(), nh = #()
            for i = 1 to fs.count - f0 where not drop[i] do (append nf fs[f0 + i]; append ni ids[f0 + i]; append nh hid[f0 + i])
            fs.count = f0; ids.count = f0; hid.count = f0
            for i = 1 to nf.count do (append fs nf[i]; append ids ni[i]; append hid nh[i])
        )
    )
)

-- Bir kaynak objeyi kaplar; dönüş #(bölge sayısı, taş sayısı)
-- prm: #(desen, L, W, derz, bevel, yükseklik, sıra kayması %, parke min boy %, açı, offU, offV, yükseklik farkı %, ID sayısı,
--        rastgele UV, ters taraf, sıra kayması max %, min genişlik %, dönme sapması °, eğim °, rastgele UV çevirme,
--        UV fit (true: her taş UV'de 0..1))
-- fsel: undefined (tüm obje) ya da snapshot mesh yüzlerinin bitarray'i (yalnızca seçili poligonlar kaplanır)
fn MT_TileSurface src prm acc fsel =
(
    local tmp = undefined
    local m = undefined
    if superClassOf src == Shape then
    (
        -- Kapalı spline: dolu yüzeye çevrilmiş kopyası
        tmp = copy src
        convertToMesh tmp
        m = snapshotAsMesh tmp
    )
    else m = snapshotAsMesh src
    if tmp != undefined do delete tmp

    local pat = prm[1], len = prm[2], wid = prm[3], g = prm[4], bevel = prm[5], hgt = prm[6]
    local ang = prm[9], offU = prm[10], offV = prm[11], hVar = prm[12], nIDs = prm[13], randUV = prm[14]
    local nf = m.numfaces
    local nTiles = 0, nRegions = 0
    -- Elle yapılmış duvarlar tam düz olmayabilir (bir köşe birkaç mm oynamış): iki üçgeni ayrı bölge sayıp
    -- taşları köşegen boyunca kesiyordu. Tolerans: 3° ve boyutun %0.2'si; bölge ortalama düzleme oturur.
    local cosTol = cos 3.0
    local planeTol = (distance src.min src.max) * 0.002 + 1e-3

    -- Yüz normalleri / merkezleri ve kenar komşuluğu
    local faceN = #(), faceC = #(), faceV = #()
    -- Seçili poligonlar: diğer yüzler hiçbir bölgeye girmez
    local inSel = #{}
    if fsel != undefined do inSel = fsel
    for f = 1 to nf do
    (
        local fc = getFace m f
        local ia = #(fc.x as integer, fc.y as integer, fc.z as integer)
        append faceV ia
        append faceN (getFaceNormal m f)
        append faceC ((getVert m ia[1] + getVert m ia[2] + getVert m ia[3]) / 3.0)
    )
    local edgeMap = Dictionary #string
    for f = 1 to nf do
        for k = 1 to 3 do
        (
            local a = faceV[f][k], b = faceV[f][(mod k 3) as integer + 1]
            local key = if a < b then (a as string + "_" + b as string) else (b as string + "_" + a as string)
            if hasDictValue edgeMap key then append edgeMap[key] f else edgeMap[key] = #(f)
        )

    -- Düz bölgeler: aynı düzlemde ve kenardan bağlı yüzler
    local regionOf = #()
    for f = 1 to nf do append regionOf (if fsel != undefined and not inSel[f] then -1 else 0)
    local regions = #()
    for f = 1 to nf where regionOf[f] == 0 and (length faceN[f]) > 0.5 do
    (
        local rid = regions.count + 1
        local members = #(f)
        regionOf[f] = rid
        local n0 = faceN[f], d0 = dot faceN[f] faceC[f]
        local qi = 1
        while qi <= members.count do
        (
            local cf = members[qi]
            qi += 1
            for k = 1 to 3 do
            (
                local a = faceV[cf][k], b = faceV[cf][(mod k 3) as integer + 1]
                local key = if a < b then (a as string + "_" + b as string) else (b as string + "_" + a as string)
                for nb in edgeMap[key] where regionOf[nb] == 0 and (dot faceN[nb] n0) > cosTol and (abs ((dot n0 faceC[nb]) - d0)) < planeTol do
                (
                    regionOf[nb] = rid
                    append members nb
                )
            )
        )
        -- Alan ağırlıklı ortalama düzlem (hafif eğik yüzlerde taşlar en iyi düzleme oturur)
        local nAvg = [0, 0, 0], aSum = 0.0, dSum = 0.0
        for mf in members do
        (
            local fa = meshop.getFaceArea m #{mf}
            nAvg += faceN[mf] * fa
            aSum += fa
        )
        if (length nAvg) > 1e-9 do n0 = normalize nAvg
        for mf in members do dSum += (dot n0 faceC[mf]) * (meshop.getFaceArea m #{mf})
        if aSum > 1e-12 do d0 = dSum / aSum
        append regions #(n0, d0, members)
    )

    local ca = cos ang, sa = sin ang
    local off2 = [offU, offV, 0]
    local flipSide = prm[15]
    local rotJit = prm[18], tiltMax = prm[19], uvFlip = prm[20]
    local uvFit = prm.count >= 21 and prm[21] == true
    for ri = 1 to regions.count do
    (
        local nr = normalize regions[ri][1]
        local d0 = regions[ri][2]
        -- Flip: taşlar yüzeyin öbür tarafına (ör. içi kaplanacak oda, normali dışa bakan duvar)
        if flipSide do (nr = -nr; d0 = -d0)
        local axU = if (abs nr.z) > 0.9 then normalize ([1, 0, 0] - nr * nr.x) else normalize (cross [0, 0, 1] nr)
        local axV = cross nr axU
        local frame = #(axU, axV, nr, d0)

        -- Bölgenin 2B üçgenleri (CCW) ve kutuları
        local tris = #(), tmin = #(), tmax = #()
        local bmin = [1e30, 1e30, 0], bmax = [-1e30, -1e30, 0]
        for f in regions[ri][3] do
        (
            local tri = #()
            for k = 1 to 3 do
            (
                local p = getVert m faceV[f][k]
                append tri [dot p axU, dot p axV, 0]
            )
            if (MT_TlArea tri) < 0 do tri = #(tri[1], tri[3], tri[2])
            if (abs (MT_TlArea tri)) > 1e-9 do
            (
                append tris tri
                local lo = [amin tri[1].x tri[2].x tri[3].x, amin tri[1].y tri[2].y tri[3].y, 0]
                local hi = [amax tri[1].x tri[2].x tri[3].x, amax tri[1].y tri[2].y tri[3].y, 0]
                append tmin lo; append tmax hi
                bmin.x = amin bmin.x lo.x; bmin.y = amin bmin.y lo.y
                bmax.x = amax bmax.x hi.x; bmax.y = amax bmax.y hi.y
            )
        )
        if tris.count > 0 do
        (
            nRegions += 1
            -- Desen uzayındaki kapsama kutusu (döndürme + kaydırmanın tersi)
            local pmin = [1e30, 1e30, 0], pmax = [-1e30, -1e30, 0]
            for c in #(bmin, [bmax.x, bmin.y, 0], bmax, [bmin.x, bmax.y, 0]) do
            (
                local q = MT_TlRot (c - off2) ca (-sa)
                pmin.x = amin pmin.x q.x; pmin.y = amin pmin.y q.y
                pmax.x = amax pmax.x q.x; pmax.y = amax pmax.y q.y
            )
            local tiles = MT_TlPattern pat pmin pmax len wid g prm[7] prm[8] prm[16] prm[17]
            for t in tiles do
            (
                local tp = MT_TlXform t[1] ca sa off2
                local tAxis = MT_TlRot t[3] ca sa
                local tCen = (tp[1] + tp[2] + tp[3] + tp[4]) / 4.0
                -- Tahta başına küçük rastgele dönme (merkezi etrafında)
                if rotJit > 0 do
                (
                    local ja = random (-rotJit) rotJit
                    tp = MT_TlXform (MT_TlXform tp 1.0 0.0 (-tCen)) (cos ja) (sin ja) tCen
                    tAxis = MT_TlRot tAxis (cos ja) (sin ja)
                )
                local tlo = [amin tp[1].x tp[2].x tp[3].x tp[4].x, amin tp[1].y tp[2].y tp[3].y tp[4].y, 0]
                local thi = [amax tp[1].x tp[2].x tp[3].x tp[4].x, amax tp[1].y tp[2].y tp[3].y tp[4].y, 0]
                if not (thi.x < bmin.x or tlo.x > bmax.x or thi.y < bmin.y or tlo.y > bmax.y) do
                (
                    local tArea = abs (MT_TlArea tp)
                    local pieces = #()
                    local covered = 0.0
                    for j = 1 to tris.count do
                        if not (thi.x < tmin[j].x or tlo.x > tmax[j].x or thi.y < tmin[j].y or tlo.y > tmax[j].y) do
                        (
                            local r = MT_TlClipTri tp #(true, true, true, true) tris[j]
                            if r[1].count >= 3 do
                            (
                                local a = MT_TlArea r[1]
                                if a > tArea * 1e-5 do (append pieces r; covered += a)
                            )
                        )
                    if covered > 0 do
                    (
                        -- Taşın tamamı yüzeydeyse bölünmüş parçalar yerine tek parça
                        if covered >= tArea * 0.9999 do pieces = #(#(tp, #(true, true, true, true)))
                        local th = hgt * (1.0 + (random -1.0 1.0) * hVar / 100.0)
                        local bev = amin bevel (amin (0.45 * (amin len wid)) (0.9 * th))
                        local mid = random 1 (amax 1 nIDs)
                        local uoff = if randUV then [random 0.0 1.0, random 0.0 1.0, 0] else [0, 0, 0]
                        local flU = if uvFlip and (random 0 1) == 1 then -1.0 else 1.0
                        local flV = if uvFlip and (random 0 1) == 1 then -1.0 else 1.0
                        -- Fit: tahtanın (derz düşülmüş) kendi boy / en aralığı UV 0..1 olur; rastgele kaydırma uygulanmaz
                        local fit = undefined
                        if uvFit do
                        (
                            local tUp = [-tAxis.y, tAxis.x, 0]
                            fit = #(1e30, -1e30, 1e30, -1e30)
                            for q in tp do
                            (
                                local da = dot (q - tCen) tAxis, dp = dot (q - tCen) tUp
                                fit[1] = amin fit[1] da; fit[2] = amax fit[2] da
                                fit[3] = amin fit[3] dp; fit[4] = amax fit[4] dp
                            )
                            if fit[2] - fit[1] < 1e-6 or fit[4] - fit[3] < 1e-6 do fit = undefined
                        )
                        local uvInfo = #(tCen, tAxis, len, uoff, flU, flV, fit)
                        -- Eğim: üst yüz tahta boyunca hafifçe eğilir (taban yüzeyde kalır)
                        local slope = if tiltMax > 0 then tan (random (-tiltMax) tiltMax) else 0.0
                        local tiltInfo = #(tCen, tAxis, slope)
                        local v0 = acc[1].count, f0 = acc[2].count
                        for pc in pieces do
                        (
                            local cl = MT_TlClean pc[1] pc[2] ((amin len wid) * 1e-4)
                            -- Bevel'den dar parçaya (ince kesik şeritler) bevel uygulanmaz
                            local pbev = if (MT_TlInRadius cl[1]) < bev * 1.5 then 0.0 else bev
                            if cl[1].count >= 3 do MT_TlEmit acc cl[1] cl[2] pbev th frame uvInfo mid tiltInfo
                        )
                        if pieces.count > 1 do MT_TlWeldRange acc v0 f0 ((amin len wid) * 1e-4)
                        nTiles += 1
                    )
                )
            )
        )
        MaxTools_Progress (100.0 * ri / regions.count)
    )
    delete m
    #(nRegions, nTiles)
)

-- acc dizilerinden mesh objesi kurar
fn MT_TlBuildMesh acc =
(
    local vs = acc[1], fs = acc[2], tvs = acc[3], ids = acc[4], hid = acc[5]
    local tm = mesh vertices:vs faces:fs materialIDs:ids
    setNumTVerts tm tvs.count
    for i = 1 to tvs.count do setTVert tm i tvs[i]
    buildTVFaces tm
    for f = 1 to fs.count do
    (
        setTVFace tm f fs[f]
        setFaceSmoothGroup tm f 0
        local hm = hid[f]
        if (bit.and hm 1) != 0 do setEdgeVis tm f 1 false
        if (bit.and hm 2) != 0 do setEdgeVis tm f 2 false
        if (bit.and hm 4) != 0 do setEdgeVis tm f 3 false
    )
    update tm
    tm
)

fn MT_TlOldResults h = (for s in objects where (getUserProp s "MT_TileSrc") == h collect s)

-- Kaynak, Modify panelinde poligon / element (mesh'te face) alt nesne modundaysa seçili yüzlerin anahtarı, yoksa ""
fn MT_TlSelKey src =
(
    local key = ""
    try
    (
        if selection.count == 1 and selection[1] == src and (getCommandPanelTaskMode()) == #modify and superClassOf src == GeometryClass do
        (
            local lvl = subObjectLevel
            local cur = modPanel.getCurrentObject()
            local minLvl = if (classOf cur == Editable_Poly or classOf cur == Edit_Poly or classOf cur == Poly_Select) then 4 else 3
            if lvl != undefined and lvl >= minLvl do
            (
                local sel = getFaceSelection (snapshotAsMesh src)
                if not sel.isEmpty do key = sel as string
            )
        )
    )
    catch (key = "")
    key
)

-- Hedef listesine (kaynak, anahtar) çifti; aynısı varsa eklenmez
fn MT_TlAddTarget lst src key =
(
    local dup = false
    for t in lst where t[1] == src and t[2] == key do dup = true
    if not dup do append lst #(src, key)
)

fn MT_TlFaceKeyOf r =
(
    local k = getUserProp r "MT_TileFaces"
    if k == undefined then "" else k as string
)

-- İki yüz anahtarı çakışıyor mu ("" = tüm obje, her şeyle çakışır)
fn MT_TlKeysOverlap a b =
(
    if a == "" or b == "" then true
    else
    (
        local ba = try (execute a) catch undefined
        local bb = try (execute b) catch undefined
        if classOf ba != BitArray or classOf bb != BitArray then true else not (ba * bb).isEmpty
    )
)

-- Kaynağın, verilen yüzlerle çakışan eski sonuçları (bağı koparılmış sonuçlar dahil değil)
fn MT_TlOverlapping src key =
(
    local h = src.inode.handle
    for r in (MT_TlOldResults h) where (MT_TlKeysOverlap key (MT_TlFaceKeyOf r)) collect r
)

-- Kaynağın tam olarak bu yüzlerden üretilmiş sonuçları
fn MT_TlExact src key = (for r in (MT_TlOldResults src.inode.handle) where (MT_TlFaceKeyOf r) == key collect r)

-- Panelin o anki Tiles ayarları ("ad:değer|..."); panel yoksa ""
fn MT_TlSettingsStr = (if MT_UIAlive() then (try (MT_UI.TileSettings()) catch "") else "")

-- Seçili taş sonucunun kayıtlı ayarlarını panele yükler (hiçbir şey yeniden üretilmez)
fn MT_TlLoad =
(
    local src = undefined
    for s in selection where src == undefined and (getUserProp s "MT_TileSet") != undefined do src = s
    if src == undefined then
    (
        local any = false
        for s in selection where (getUserProp s "MT_TileSrc") != undefined do any = true
        if any then MaxTools_Status "Tiles  ·  These tiles were made with an older version (no saved settings). Generate them once to store them." type:#warn
        else MaxTools_Status "Tiles  ·  Select tiles made with Tiles to load their settings." type:#warn
    )
    else if MT_UIAlive() do
    (
        local n = MT_UI.ApplyTileSettings ((getUserProp src "MT_TileSet") as string)
        local tail = if (getUserProp src "MT_TileSrc") != undefined then ". Changes now update only the selected tiles." \
                     else " (released tiles: select a surface and Generate to use these settings)."
        MaxTools_Status ("Tiles  ·  Loaded " + n as string + " setting(s) from " + src.name + tail) type:#ok
    )
)

-- Seçili taş sonuçlarının MaxTools bağını koparır: bir daha güncellenmez / silinmez
fn MT_TlRelease =
(
    local n = 0
    undo "Release Tiles" on
        for s in selection where (getUserProp s "MT_TileSrc") != undefined do
        (
            deleteUserProp s "MT_TileSrc"
            deleteUserProp s "MT_TileFaces"
            n += 1
        )
    if n == 0 then MaxTools_Status "Tiles  ·  Select generated tiles to release." type:#warn
    else MaxTools_Status ("Tiles  ·  " + n as string + " result(s) released: now normal objects, Tiles will not change them.") type:#ok
)

fn MT_TlDecode s def = MT_DecodeLen s def

-- Birimsiz ondalık sayı ("0.5", "0,5"); geçersizse 0
fn MT_TlFloat s =
(
    local v = (substituteString (trimLeft (trimRight (s as string))) "," ".") as float
    if v == undefined then 0.0 else v
)

-- Seçili yüzey(ler)i kaplar. o: panel değerleri (MT_Action toplar):
-- #(desen, uzunluk, genişlik, derz, bevel, yükseklik, offU, offV [metin], brick %, parke min %, açı, yükseklik farkı %,
--   ID sayısı, seed, rastgele UV, poly'ye çevir, kaynağı gizle, ters taraf,
--   sıra kayması max %, min genişlik %, dönme sapması °, eğim °, rastgele UV çevirme, ölçek %, UV modu (1 fit / 2 gerçek))
fn MT_TileGenerate o =
(
    -- Hedefler: #(kaynak, yüz anahtarı). Anahtar "" = tüm obje, "#{...}" = seçili poligonların (snapshot) yüzleri.
    -- Seçili taş sonucu -> kendi kaynağı + kendi yüzleri (ayar değiştirip tekrar basmak için; kaynak gizli olsa da).
    -- Kaynak alt nesne (poligon) modunda seçiliyse yalnızca seçili poligonlar kaplanır: aynı objenin başka duvarı
    -- ayrı bir sonuç olur, eskisini silmez.
    local srcs = #()
    for s in selection do
    (
        local th = getUserProp s "MT_TileSrc"
        if th != undefined then
        (
            local sn = maxOps.getNodeByHandle th
            local fk = getUserProp s "MT_TileFaces"
            if fk == undefined or fk == "" do fk = ""
            if sn != undefined and isValidNode sn do MT_TlAddTarget srcs sn (fk as string)
        )
        else if (superClassOf s == GeometryClass or superClassOf s == Shape) and not (isGroupHead s) do
            MT_TlAddTarget srcs s (MT_TlSelKey s)
    )
    -- Canlı güncelleme yalnızca SEÇİLİ ve zaten kaplanmış hedefleri günceller (seçili olmayan eski işlere dokunmaz)
    if MT_LiveRun do srcs = for t in srcs where (MT_TlExact t[1] t[2]).count > 0 collect t
    -- Scale %: uzunluk ve genişlik birlikte (oran korunur); derz / bevel / kalınlık ölçeklenmez
    local scl = (amax 1 o[24]) / 100.0
    local len = (MT_TlDecode o[2] 0) * scl
    local wid = (MT_TlDecode o[3] 0) * scl
    local g = MT_TlDecode o[4] 0
    local bevel = MT_TlDecode o[5] 0
    local hgt = MT_TlDecode o[6] 0
    local offU = MT_TlDecode o[7] 0
    local offV = MT_TlDecode o[8] 0
    if srcs.count == 0 and MT_LiveRun then
        MaxTools_Status "Tiles  ·  Live update: select generated tiles (or press Generate Tiles first)." type:#info
    else if srcs.count == 0 then MaxTools_Status "Tiles  ·  Select planes, walls, floors or closed splines." type:#warn
    else if len <= 0 or wid <= 0 or hgt <= 0 then MaxTools_Status "Tiles  ·  Length, width and height must be greater than 0 (e.g. 60cm)." type:#warn
    else if g < 0 or g >= (amin len wid) * 0.5 then MaxTools_Status "Tiles  ·  Grout must be smaller than half of the tile size." type:#warn
    else
    (
        local prm = #(o[1], len, wid, g, (amax 0 bevel), hgt, o[9], o[10], o[11], offU, offV, o[12], o[13], o[15], o[18], \
                     o[19], o[20], (abs (MT_TlFloat o[21])), (abs (MT_TlFloat o[22])), o[23], \
                     (o.count >= 25 and o[25] == 1))
        -- Kabaca taş sayısı tahmini: çok ağırsa sor
        local area = 0.0
        for t in srcs do
        (
            local s = t[1]
            local sm = if superClassOf s == Shape then undefined else snapshotAsMesh s
            if sm != undefined do (area += meshop.getFaceArea sm #{1..sm.numfaces}; delete sm)
        )
        local est = (area / (len * wid)) as integer
        local go = true
        if est > 20000 do
        (
            if MT_LiveRun then
            (
                go = false
                MaxTools_Status ("Tiles  ·  Live update skipped: about " + est as string + " tiles. Press Generate Tiles to build it.") type:#warn
            )
            else go = queryBox ("This will create about " + est as string + " tiles and may take a while.\nContinue?") title:"MaxTools"
        )
        -- Başka yüzeylerden üretilmiş sonuçlar da silinecekse (ör. poligon yerine tüm obje seçildi) sor
        if go and not MT_LiveRun do
        (
            local other = 0
            for t in srcs do other += (MT_TlOverlapping t[1] t[2]).count - (MT_TlExact t[1] t[2]).count
            if other > 0 do go = queryBox ("This replaces " + other as string + " tile result(s) made on other polygons of " + \
                "the same object.\nContinue?\n\n(To keep them: Release Selected, or tile only selected polygons.)") title:"MaxTools"
        )
        if go do
        (
            MaxTools_Status (if MT_LiveRun then "Tiles  ·  Live update..." else "Tiles  ·  Generating...") type:#busy
            seed o[14]
            local made = #(), nReg = 0, nTil = 0
            undo "Generate Tiles" on
            (
                for t in srcs do
                (
                    local src = t[1], fk = t[2]
                    local h = src.inode.handle
                    -- Aynı yüzeyleri kaplayan önceki sonuç(lar) silinir; malzeme, ad ve layer yenisine geçer
                    local old = MT_TlOverlapping src fk
                    local keep = if old.count > 0 then #(old[1].material, old[1].name, old[1].layer) else undefined
                    delete old
                    local acc = #(#(), #(), #(), #(), #())
                    local res = MT_TileSurface src prm acc (if fk == "" then undefined else (execute fk))
                    nReg += res[1]
                    nTil += res[2]
                    if acc[2].count > 0 do
                    (
                        local tm = MT_TlBuildMesh acc
                        tm.name = if keep != undefined then keep[2] else uniqueName (src.name + "_Tiles")
                        tm.wirecolor = color 196 172 140
                        centerPivot tm
                        setUserProp tm "MT_TileSrc" h
                        setUserProp tm "MT_TileFaces" fk
                        -- Panel ayarları sonuca yazılır: "Load from Selected" ile geri yüklenir
                        local tset = MT_TlSettingsStr()
                        if tset != "" do setUserProp tm "MT_TileSet" tset
                        if keep != undefined do
                        (
                            if keep[1] != undefined do tm.material = keep[1]
                            try (keep[3].addNode tm) catch()
                        )
                        if o[16] do convertTo tm Editable_Poly
                        -- Kaynağı gizle yalnızca tüm obje kaplandıysa (seçili poligonlarda diğer duvarlar görünür kalmalı)
                        if o[17] and fk == "" do hide src
                        append made tm
                    )
                )
                if made.count > 0 do select made
            )
            MaxTools_Progress 100
            redrawViews()
            if made.count == 0 then MaxTools_Status "Tiles  ·  No flat surface found in the selection." type:#warn
            else MaxTools_Status ("Tiles  ·  " + nTil as string + " tile(s) on " + nReg as string + " surface(s), " + made.count as string + " result(s).") type:#ok
        )
    )
)

-- =========================================
-- MULTITEXTURE (7. sayfa): kanal başına birden çok görselle CoronaLegacyMtl
-- Bir kanalda birden çok görsel varsa CoronaMultiMap kullanılır. Tüm kanalların MultiMap'leri AYNI öğe sayısı,
-- seed ve rastgeleleme moduyla kurulur: Corona seçimi yalnızca (seed, element/ID, öğe sayısı) ile yaptığı için
-- varyasyon k her kanalda aynı yere düşer (Diffuse_2 + Gloss_2 + Normal_2). Max 2024 + Corona render ile doğrulandı.
-- Görsel sayısı az olan kanal sırayla tekrarlanarak öğe sayısına tamamlanır.
-- Her Generate YENİ bir materyal üretip seçime atar; sonra panelle bağı yoktur (ayrıntı Material Editor'de, damlalıkla).
-- =========================================

-- "a|b|c" -> var olan dosyalar
fn MT_MtxSplit s =
(
    if s == undefined or s == "" then #()
    else for f in (filterString s "|") where doesFileExist f collect f
)

fn MT_MtxFilesOf ch = (if MT_UIAlive() then MT_MtxSplit (MT_UI.MtxFiles ch) else #())

-- Ondalık sayı ("0,8" / "0.8"); okunamazsa def
fn MT_MtxNum s def =
(
    local str = trimLeft (trimRight (substituteString (s as string) "," "."))
    local i = 1
    while i <= str.count and (findString "0123456789.-+" str[i]) != undefined do i += 1
    local v = if i > 1 then (substring str 1 (i - 1)) as float else undefined
    if v == undefined then def else v
)

-- Tek görsel: CoronaBitmap. Veri haritaları (gloss / refl / bump / normal) doğrusal (raw) okunur.
-- pl = #(UV tiling, döndürme derecesi); wAngle derece, UV'de saat yönünde döndürür
fn MT_MtxBitmap f isData inv pl =
(
    local b = CoronaBitmap()
    b.filename = f
    b.name = getFilenameFile f
    if isData do
    (
        try (b.colorSpaceStr = ColorPipelineMgr.DataColorSpace) catch()
        try (b.gamma = 1.0) catch()
    )
    if inv do try (b.output.invert = true) catch()
    if pl[1] != 1.0 do try (b.uvwScale = [pl[1], pl[1], 1]) catch()
    if pl[2] != 0 do try (b.wAngle = pl[2]) catch()
    b
)

-- Kanal haritası: görsel yok -> undefined, tek görsel -> bitmap, çok görsel -> n öğeli CoronaMultiMap
fn MT_MtxChannel fl n isData inv pl rmode sd lbl =
(
    if fl.count == 0 then undefined
    else if fl.count == 1 or n < 2 then MT_MtxBitmap fl[1] isData inv pl
    else
    (
        local bms = for f in fl collect MT_MtxBitmap f isData inv pl
        local mm = CoronaMultiMap()
        mm.name = "MT " + lbl + " Multi"
        mm.items = n
        local tx = mm.texmaps
        for k = 1 to n do tx[k] = bms[(mod (k - 1) bms.count) as integer + 1]
        mm.texmaps = tx
        mm.seed = sd
        mm.randomizeInstance = (rmode == 3)
        mm.randomizeMeshElement = (rmode == 1)
        mm.randomizeMaterialId = (rmode == 2)
        mm
    )
)

-- Dosya adından materyal adı: kanal sözcükleri, sayılar ve çözünürlük (2k/4k) atılır
fn MT_MtxNameFrom f =
(
    local skip = #("diff", "diffuse", "albedo", "basecolor", "base", "color", "col", "dif", "alb", "gloss", "glossiness", "gls", \
                   "rough", "roughness", "rgh", "refl", "reflection", "spec", "specular", "normal", "nrm", "nor", "nml", "bump", \
                   "height", "hgt", "disp", "gl", "dx", "opengl", "directx", "ao", "map", "tex", "texture", "jpg", "png")
    local parts = filterString (getFilenameFile f) "_-. "
    local keep = #()
    for p in parts do
    (
        local lp = toLower p
        local digits = 0
        for k = 1 to lp.count where (findString "0123456789" lp[k]) != undefined do digits += 1
        local isNum = digits == lp.count
        local isRes = lp.count >= 2 and lp.count <= 3 and lp[lp.count] == "k" and digits == lp.count - 1
        if not isNum and not isRes and (findItem skip lp) == 0 do append keep p
    )
    local s = ""
    for i = 1 to keep.count do s += (if i > 1 then "_" else "") + keep[i]
    if s == "" then "MT_MultiTexture" else s
)

-- a: #(diffFiles, reflFiles, glossFiles, bumpFiles, dAmt, rLvl, ior, rAmt, gloss, gAmt, gInv, bType(1 normal/2 bump),
--      bStr, bFlip, rmode(1 element/2 mat ID/3 object), seed, tiling, matName, showInViewport, rotation 0/90/180/270,
--      genGloss, genBump)
-- genGloss / genBump: o kanala görsel yüklenmemişse diffuse haritasından türetilir: diffuse -> Max'in Color Correction
-- haritası (saturation -100 = siyah beyaz, contrast 15; CoronaColorCorrect'in contrast'ı farklı çalışıyor, kullanıcı
-- Max'inkini istedi) -> gloss ve bump yuvalarına AYNI color correction bağlanır.
fn MT_MtxGenerate a =
(
    if CoronaLegacyMtl == undefined or CoronaMultiMap == undefined then
    (
        MaxTools_Status "MultiTexture  ·  Corona Renderer is required (CoronaLegacyMtl not found)." type:#error
        return undefined
    )
    local sel = for o in selection where superclassOf o == GeometryClass and not (isGroupHead o) collect o
    if sel.count == 0 then
    (
        MaxTools_Status "MultiTexture  ·  Select the objects that should get the material." type:#warn
        return undefined
    )
    local fl = #(a[1], a[2], a[3], a[4])
    local n = 1
    for f in fl do n = amax n f.count
    n = amin n 100
    local rmode = a[15], sd = a[16], tl = a[17]
    if tl <= 0 do tl = 1.0
    local rot = if a.count >= 20 then a[20] else 0
    local genGloss = a.count >= 21 and a[21] == true
    local genBump = a.count >= 22 and a[22] == true
    local pl = #(tl, rot)
    local mat = undefined
    local derived = #()
    undo "MaxTools MultiTexture" on
    (
        mat = CoronaLegacyMtl()
        local nm = trimLeft (trimRight a[18])
        if nm == "" do
        (
            local first = undefined
            for f in fl where first == undefined and f.count > 0 do first = f[1]
            nm = if first == undefined then "MT_MultiTexture" else MT_MtxNameFrom first
        )
        mat.name = nm
        -- Diffuse
        mat.texmapDiffuse = MT_MtxChannel fl[1] n false false pl rmode sd "Diffuse"
        mat.mapAmountDiffuse = a[5]
        -- Diffuse'tan türetilen siyah beyaz harita (gloss ve bump ortak kullanır)
        local cc = undefined
        if mat.texmapDiffuse != undefined and ((genGloss and fl[3].count == 0) or (genBump and fl[4].count == 0)) do
        (
            cc = ColorCorrection()
            cc.name = "MT Gloss/Bump from Diffuse"
            cc.map = mat.texmapDiffuse
            cc.saturation = -100.0
            cc.contrast = 15.0
        )
        -- Reflection
        mat.levelReflect = amax 0.0 (amin 1.0 a[6])
        mat.fresnelIor = amax 1.0 (amin 999.0 a[7])
        mat.texmapReflect = MT_MtxChannel fl[2] n true false pl rmode sd "Reflection"
        mat.mapamountReflect = a[8]
        -- Glossiness (roughness haritası tersine çevrilir)
        mat.reflectGlossiness = amax 0.0 (amin 1.0 a[9])
        local gm = MT_MtxChannel fl[3] n true a[11] pl rmode sd "Glossiness"
        if gm == undefined and genGloss and cc != undefined do (gm = cc; append derived "glossiness")
        mat.texmapReflectGlossiness = gm
        mat.mapamountReflectGlossiness = a[10]
        -- Bump: Normal -> CoronaNormal, B&W -> görsel doğrudan; türetilen her zaman B&W
        local bm = MT_MtxChannel fl[4] n true false pl rmode sd "Bump"
        if bm != undefined and a[12] == 1 do
        (
            local cn = CoronaNormal()
            cn.name = "MT Normal"
            cn.normalMap = bm
            -- Corona görseli döndürünce normal yönlerini çevirmiyor: R/G burada döndürülür (2024 render ile ölçüldü).
            -- CoronaNormal önce flip, sonra swap uygular. Saat yönünde 90: (x,y)->(y,-x) = swap + flip red;
            -- 180: flip red + green; 270: swap + flip green. DirectX haritada green ayrıca bir kez çevrilir.
            local fr = rot == 90 or rot == 180
            local fg = rot == 180 or rot == 270
            cn.swapRedGreen = rot == 90 or rot == 270
            cn.flipred = fr
            cn.flipgreen = (fg != a[14])
            bm = cn
        )
        if bm == undefined and genBump and cc != undefined do (bm = cc; append derived "bump")
        mat.texmapBump = bm
        mat.mapamountBump = a[13]
        for o in sel do o.material = mat
        if a[19] and mat.texmapDiffuse != undefined do try (showTextureMap mat mat.texmapDiffuse on) catch()
    )
    redrawViews()

    local modeTxt = (#("per element", "per material ID", "per object"))[rmode]
    local msg = "MultiTexture  ·  Created '" + mat.name + "'"
    if n > 1 then msg += " (" + n as string + " variations, " + modeTxt + ")" else msg += " (single maps)"
    msg += ", assigned to " + sel.count as string + " object(s)."
    if derived.count > 0 do
    (
        msg += "  From diffuse: "
        for i = 1 to derived.count do msg += (if i > 1 then " + " else "") + derived[i]
        msg += " (Color Correction in the material)."
    )
    -- Kanal sayıları farklıysa uyar: az olan kanal sırayla tekrarlanır
    local uneven = false
    for f in fl where f.count > 1 and f.count != n do uneven = true
    if uneven then MaxTools_Status (msg + "  Channels have different image counts: shorter ones repeat in order.") type:#warn
    else MaxTools_Status msg type:#ok
    mat
)

-- =========================================
-- UV'DEN DÜZ MESH (UV sayfası, "UV to Flat Mesh")
-- UV yerleşimi düz bir mesh olur (<obje>_UVFlat). UV dikişleri geometri noktalarını böldüğü için orijinal obje Morpher
-- hedefi olamaz (nokta sayısı / sırası farklı): aynı (bölünmüş) topolojide, orijinal şekildeki gizli ikiz
-- (<obje>_UVFlat_3D) hedef olur. Düz mesh'te Morpher %0 = düz, %100 = orijinal şekil. Kullanıcı düz mesh üzerinde detay
-- modelleyip Skin Wrap (kontrol = düz mesh) ile bağlar, Morpher'ı %100 yapınca detay şeklin üzerine oturur.
-- =========================================

-- Ortak topoloji ile mesh kurar: vs köşeler, fs yüzler, uvs (her köşenin UV'si), src kaynak snapshot (yüz özellikleri)
fn MT_UVFlatBuild vs fs uvs src =
(
    local tm = mesh vertices:vs faces:fs
    setNumTVerts tm uvs.count
    for i = 1 to uvs.count do setTVert tm i uvs[i]
    buildTVFaces tm
    for f = 1 to fs.count do
    (
        setTVFace tm f fs[f]
        setFaceMatID tm f (getFaceMatID src f)
        setFaceSmoothGroup tm f (getFaceSmoothGroup src f)
        for k = 1 to 3 do setEdgeVis tm f k (getEdgeVis src f k)
    )
    update tm
    tm
)

-- Tek obje; dönüş: düz mesh düğümü ya da hata metni
fn MT_UVFlatOne obj ch realSize addMorph =
(
    local m = snapshotAsMesh obj
    if not (meshop.getMapSupport m ch) then "no UVs on map channel " + ch as string
    else
    (
        local nf = m.numfaces
        local nmv = meshop.getNumMapVerts m ch
        local newIdx = for i = 1 to nmv collect 0
        local order = #(), geoOf = #(), fs = #()
        for f = 1 to nf do
        (
            local mf = meshop.getMapFace m ch f
            local gf = getFace m f
            local ta = #(mf.x as integer, mf.y as integer, mf.z as integer)
            local ga = #(gf.x as integer, gf.y as integer, gf.z as integer)
            for k = 1 to 3 where newIdx[ta[k]] == 0 do
            (
                append order ta[k]
                append geoOf ga[k]
                newIdx[ta[k]] = order.count
            )
            append fs [newIdx[ta[1]], newIdx[ta[2]], newIdx[ta[3]]]
        )
        -- Gerçek ölçü: UV alanı 3B yüzey alanına eşitlenir
        local a3 = 0.0, auv = 0.0
        for f = 1 to nf do
        (
            a3 += meshop.getFaceArea m f
            local mf = meshop.getMapFace m ch f
            local p1 = meshop.getMapVert m ch mf.x, p2 = meshop.getMapVert m ch mf.y, p3 = meshop.getMapVert m ch mf.z
            auv += abs (((p2.x - p1.x) * (p3.y - p1.y) - (p3.x - p1.x) * (p2.y - p1.y)) / 2.0)
        )
        if auv < 1e-12 then "UVs have no area (not unwrapped?)"
        else
        (
            local sc = if realSize then sqrt (a3 / auv) else 100.0
            local uvs = for t in order collect (meshop.getMapVert m ch t)
            local flatV = for u in uvs collect [u.x * sc, u.y * sc, 0]
            local twinV = for g in geoOf collect (getVert m g)
            -- Her iki mesh de kendi taban-merkezine göre (düğümler aynı yerde durur, Morpher yerinde dönüşür)
            local fmin = [1e30, 1e30, 0], fmax = [-1e30, -1e30, 0]
            for p in flatV do (fmin.x = amin fmin.x p.x; fmin.y = amin fmin.y p.y; fmax.x = amax fmax.x p.x; fmax.y = amax fmax.y p.y)
            local fRef = [(fmin.x + fmax.x) / 2.0, (fmin.y + fmax.y) / 2.0, 0]
            local tRef = [(obj.min.x + obj.max.x) / 2.0, (obj.min.y + obj.max.y) / 2.0, obj.min.z]
            flatV = for p in flatV collect (p - fRef)
            twinV = for p in twinV collect (p - tRef)
            local flat = MT_UVFlatBuild flatV fs uvs m
            local twin = MT_UVFlatBuild twinV fs uvs m
            -- Orijinalin yanına: gerçek ölçü genişliğin yarısı + boşluk
            local gap = 0.15 * (amax (obj.max.x - obj.min.x) (amax (obj.max.y - obj.min.y) (obj.max.z - obj.min.z)))
            local pos = [obj.max.x + gap + (fmax.x - fmin.x) / 2.0, tRef.y, obj.min.z]
            flat.pos = pos
            twin.pos = pos
            flat.name = if (getNodeByName (obj.name + "_UVFlat")) == undefined then obj.name + "_UVFlat" else uniqueName (obj.name + "_UVFlat")
            twin.name = flat.name + "_3D"
            flat.material = obj.material
            twin.material = obj.material
            flat.wirecolor = obj.wirecolor
            twin.wirecolor = obj.wirecolor
            convertToPoly flat
            convertToPoly twin
            twin.parent = flat
            if addMorph do
            (
                local mo = Morpher()
                addModifier flat mo
                try (WM3_MC_BuildFromNode mo 1 twin) catch()
            )
            hide twin
            flat
        )
    )
)

fn MT_UVFlat ch realSize addMorph =
(
    local objs = for o in selection where superClassOf o == GeometryClass and not (isGroupHead o) collect o
    if objs.count == 0 then MaxTools_Status "UV to Flat Mesh  ·  Select unwrapped objects." type:#warn
    else
    (
        local made = #(), errs = #()
        undo "UV to Flat Mesh" on
        (
            for o in objs do
            (
                local r = MT_UVFlatOne o ch realSize addMorph
                if isValidNode r then append made r else append errs (o.name + ": " + r as string)
            )
            if made.count > 0 do select made
        )
        redrawViews()
        if made.count == 0 then MaxTools_Status ("UV to Flat Mesh  ·  " + errs[1]) type:#warn
        else
        (
            local msg = "UV to Flat Mesh  ·  " + made.count as string + " flat mesh(es) created" + \
                        (if addMorph then " (Morpher: 0% flat, 100% original shape)." else ".")
            if errs.count > 0 do msg += "  Skipped " + errs[1] + (if errs.count > 1 then " ..." else "")
            MaxTools_Status msg type:(if errs.count > 0 then #warn else #ok)
        )
    )
)

-- =========================================
-- RIZOMUV KÖPRÜSÜ (UV sayfası)
-- Send: seçili objelerin değerlendirilmiş hali (stack sonucu, geçici kopya + convertToPoly) tek OBJ'ye yazılır
-- (Y yukarı, cm), MaxTools_Rizom.py RizomUVLink ile Rizom'u başlatıp / çalışanı kullanıp yükler.
-- Get: Rizom'a aynı OBJ kaydettirilir, vt + f okunup Send'deki kanala (yan dosyada "channel N") ORİJİNAL objenin
-- üstüne yazılır (konum değişmez). Kanal 1 normal UV (0..1 dışına taşabilir), 2 genelde lightmap.
-- Rizom OBJ kaydında vertex / yüz / köşe sırasını aynen koruyor (2024.1 ile doğrulandı, tek kalan vertex dahil);
-- yine de köşeler vertex numarasıyla eşlenir. Obje sınırları yan dosyada: "handle vertexSayısı yüzSayısı".
-- Bağlantı yoksa (Python / RizomUVLink yok) Rizom OBJ ile açılır, kullanıcı Ctrl+S yapıp Get'e basar.
-- =========================================
global MT_RzStamp = ""   -- Send sonrası OBJ'nin tarihi (bağlantısız Get'te elle kaydedildi mi?)

fn MT_RzDir =
(
    local d = getDir #temp + "\\MaxTools_Rizom\\"
    makeDir d all:true
    d
)
fn MT_RzObjFile = MT_RzDir() + "MaxTools_Rizom.obj"

fn MT_RzExe =
(
    local e = getINISetting (MT_Ini()) "Rizom" "Exe"
    if e != "" and doesFileExist e then e
    else
    (
        local found = ""
        for root in #("C:\\Program Files\\Rizom Lab\\", "C:\\Program Files (x86)\\Rizom Lab\\") do
            for d in (sort (getDirectories (root + "RizomUV*"))) where doesFileExist (d + "rizomuv.exe") do
                found = d + "rizomuv.exe"
        found
    )
)

fn MT_RzSetExe =
(
    local f = getOpenFileName caption:"Locate rizomuv.exe" types:"RizomUV (rizomuv.exe)|rizomuv.exe|All (*.exe)|*.exe"
    if f != undefined do
    (
        setINISetting (MT_Ini()) "Rizom" "Exe" f
        MaxTools_Status ("RizomUV  ·  Path set: " + f) type:#ok
    )
)

-- Sistem biriminden cm'ye (Rizom texel density cm ile gösteriyor)
fn MT_RzCm =
(
    local k = case units.SystemType of
    (
        #inches: 2.54
        #feet: 30.48
        #miles: 160934.4
        #millimeters: 0.1
        #meters: 100.0
        #kilometers: 100000.0
        default: 1.0
    )
    k * units.SystemScale
)

-- Python köprüsünü çağırır (modül her seferinde yeniden yüklenir; Rizom bağlantısı sys'te kalır)
fn MT_RzPy fnName a1 a2 =
(
    try
    (
        local d = trimRight MT_ScriptDir "\\/"
        python.execute ("import sys\nif r'" + d + "' not in sys.path: sys.path.insert(0, r'" + d + "')")
        local m = python.import "MaxTools_Rizom"
        (python.import "importlib").reload m
        m = python.import "MaxTools_Rizom"
        local r = if fnName == "send" then m.send a1 a2 else m.get a1
        r as string
    )
    catch ("error: " + (getCurrentException()))
)

fn MT_RzWrite objs fp ch =
(
    local f = createFile fp
    if f == undefined do return #()
    local recs = #()
    local vOff = 0, tOff = 0, k = MT_RzCm()
    format "# MaxTools -> RizomUV\n" to:f
    for o in objs do
    (
        local tmp = copy o
        convertToPoly tmp
        -- UV'siz obje UV'siz gider ("f v"): Rizom kendi yaptığı gibi 3B şekli UV'ye koyar, kullanıcı sıfırdan açar
        -- (kullanıcı kararı: otomatik izdüşüm UV'si atılmasın). Rizom kaydederken her yüze vt yazıyor.
        local hasUV = polyop.getMapSupport tmp ch
        local nv = polyop.getNumVerts tmp, nf = polyop.getNumFaces tmp
        local nt = if hasUV then polyop.getNumMapVerts tmp ch else 0
        format "o %\n" o.name to:f
        for i = 1 to nv do
        (
            local p = (polyop.getVert tmp i) * k
            format "v % % %\n" p.x p.z (-p.y) to:f
        )
        for i = 1 to nt do
        (
            local uv = polyop.getMapVert tmp ch i
            format "vt % %\n" uv.x uv.y to:f
        )
        for i = 1 to nf do
        (
            local fv = polyop.getFaceVerts tmp i
            format "f" to:f
            if hasUV then
            (
                local ft = polyop.getMapFace tmp ch i
                for j = 1 to fv.count do format " %/%" (fv[j] + vOff) (ft[j] + tOff) to:f
            )
            else for j = 1 to fv.count do format " %" (fv[j] + vOff) to:f
            format "\n" to:f
        )
        append recs #(o.inode.handle, nv, nf)
        vOff += nv
        tOff += nt
        delete tmp
    )
    close f
    recs
)

fn MT_RzSend ch =
(
    local objs = for o in selection where superClassOf o == GeometryClass and not (isGroupHead o) and \
                     canConvertTo o Editable_Poly collect o
    if objs.count == 0 do return (MaxTools_Status "RizomUV  ·  Select mesh objects." type:#warn)
    MaxTools_Status "RizomUV  ·  Sending..." type:#busy
    local fp = MT_RzObjFile()
    local recs = #()
    undo off (with redraw off (recs = MT_RzWrite objs fp ch))
    if recs.count == 0 do return (MaxTools_Status "RizomUV  ·  Could not write the temp file." type:#error)
    local sf = createFile (MT_RzDir() + "MaxTools_Rizom.txt")
    format "channel %\n" ch to:sf
    for r in recs do format "% % %\n" r[1] r[2] r[3] to:sf
    close sf
    MT_RzStamp = getFileModDate fp
    local exe = MT_RzExe()
    MaxTools_Status "RizomUV  ·  Starting RizomUV..." type:#busy
    local res = MT_RzPy "send" (substituteString fp "\\" "/") exe
    if res == "ok" then
        MaxTools_Status ("RizomUV  ·  " + objs.count as string + " object(s) sent (map channel " + ch as string + "). Unwrap in RizomUV, then click Get from RizomUV.") type:#ok
    else if (matchPattern res pattern:"busy:*") then
        MaxTools_Status ("RizomUV  ·  " + (substring res 7 -1)) type:#warn
    else if exe != "" then
    (
        MT_DiagWrite ("RizomUV link: " + res)
        ShellLaunch exe ("\"" + fp + "\"")
        MaxTools_Status "RizomUV  ·  Opened without live link: save in RizomUV (Ctrl+S), then click Get from RizomUV." type:#warn
    )
    else
        MaxTools_Status "RizomUV  ·  RizomUV not found. Set rizomuv.exe with the RizomUV Path button." type:#error
)

-- Rizom'un kaydettiği OBJ: #(u dizisi, v dizisi, yüz vertexleri, yüz vt'leri)
fn MT_RzReadObj fp =
(
    local f = openFile fp mode:"r"
    if f == undefined do return undefined
    local us = #(), vs = #(), fV = #(), fT = #()
    while not eof f do
    (
        local ln = readLine f
        if ln.count > 2 do
        (
            if ln[1] == "v" and ln[2] == "t" then
            (
                local tkT = filterString ln " \t"
                append us (tkT[2] as float)
                append vs (tkT[3] as float)
            )
            else if ln[1] == "f" and (ln[2] == " " or ln[2] == "\t") do
            (
                local tkF = filterString ln " \t"
                local a = #(), b = #()
                for j = 2 to tkF.count do
                (
                    local pr = filterString tkF[j] "/"
                    append a (pr[1] as integer)
                    append b (if pr.count > 1 then pr[2] as integer else 0)
                )
                append fV a
                append fT b
            )
        )
    )
    close f
    #(us, vs, fV, fT)
)

-- Bir objenin yüzlerine (OBJ'de fOff'tan sonraki nf yüz) UV yazar. "" = tamam, yoksa hata metni
fn MT_RzApply nd rec data fOff vOff ch =
(
    local nv = rec[2], nf = rec[3]
    if polyop.getNumFaces nd != nf or polyop.getNumVerts nd != nv do return "topology changed since Send"
    local us = data[1], vs = data[2], fV = data[3], fT = data[4]
    local remap = for i = 1 to us.count collect 0
    local mapCount = 0, mFaces = #()
    for i = 1 to nf do
    (
        local gv = fV[fOff + i], gt = fT[fOff + i]
        local pv = polyop.getFaceVerts nd i
        if gv.count != pv.count do return ("face " + i as string + " changed")
        local mf = #()
        for j = 1 to pv.count do
        (
            local c = 0
            if gv[j] - vOff == pv[j] then c = j
            else for q = 1 to gv.count where gv[q] - vOff == pv[j] do c = q
            if c == 0 or gt[c] < 1 or gt[c] > us.count do return ("face " + i as string + " changed")
            local t = gt[c]
            if remap[t] == 0 do
            (
                mapCount += 1
                remap[t] = mapCount
            )
            append mf remap[t]
        )
        append mFaces mf
    )
    polyop.setMapSupport nd ch true
    polyop.setNumMapVerts nd ch mapCount keep:false
    for t = 1 to remap.count where remap[t] > 0 do polyop.setMapVert nd ch remap[t] [us[t], vs[t], 0]
    for i = 1 to nf do polyop.setMapFace nd ch i mFaces[i]
    ""
)

fn MT_RzGet =
(
    local fp = MT_RzObjFile(), sideF = MT_RzDir() + "MaxTools_Rizom.txt"
    if not (doesFileExist fp and doesFileExist sideF) do
        return (MaxTools_Status "RizomUV  ·  Send objects to RizomUV first." type:#warn)
    MaxTools_Status "RizomUV  ·  Getting UVs..." type:#busy
    local res = MT_RzPy "get" (substituteString fp "\\" "/") ""
    -- Python / RizomUVLink yoksa: kullanıcının Rizom'da elle kaydettiği dosya okunur
    if matchPattern res pattern:"error:*" do
    (
        MT_DiagWrite ("RizomUV get: " + res)
        res = "nolink"
    )
    if res == "nolink" and MT_RzStamp != "" and (getFileModDate fp) == MT_RzStamp do
        return (MaxTools_Status "RizomUV  ·  No live link to RizomUV: save there (Ctrl+S) first, then click Get." type:#warn)
    if res != "ok" and res != "nolink" do
    (
        MT_DiagWrite ("RizomUV get: " + res)
        return (MaxTools_Status ("RizomUV  ·  " + (if matchPattern res pattern:"busy:*" then substring res 7 -1 else res)) type:#warn)
    )
    local recs = #(), ch = 1
    local sf = openFile sideF mode:"r"
    while not eof sf do
    (
        local tk = filterString (readLine sf) " "
        if tk.count == 3 do append recs #(tk[1] as integer, tk[2] as integer, tk[3] as integer)
        if tk.count == 2 and tk[1] == "channel" do ch = amax 1 (tk[2] as integer)
    )
    close sf
    local data = MT_RzReadObj fp
    local totalF = 0
    for r in recs do totalF += r[3]
    if data == undefined or data[3].count != totalF do
        return (MaxTools_Status "RizomUV  ·  Face count changed in RizomUV: edit only UVs there." type:#error)
    local nodes = for r in recs collect (maxOps.getNodeByHandle r[1])
    local needCol = for n in nodes where isValidNode n and \
                        not (classOf n.baseObject == Editable_Poly and n.modifiers.count == 0) collect n
    local doCol = needCol.count == 0 or \
        queryBox (needCol.count as string + " object(s) have modifiers or are not Editable Poly.\n\n" + \
                  "Collapse them to Editable Poly to write the UVs?") title:"MaxTools"
    local done = 0, errs = #(), fOff = 0, vOff = 0
    undo "Get from RizomUV" on
    (
        for i = 1 to recs.count do
        (
            local n = nodes[i]
            if not isValidNode n then append errs "object deleted"
            else if (findItem needCol n) > 0 and not doCol then append errs (n.name + ": not collapsed")
            else
            (
                if (findItem needCol n) > 0 do convertToPoly n
                local e = MT_RzApply n recs[i] data fOff vOff ch
                if e == "" then done += 1 else append errs (n.name + ": " + e)
            )
            fOff += recs[i][3]
            vOff += recs[i][2]
        )
    )
    redrawViews()
    if done == 0 then MaxTools_Status ("RizomUV  ·  " + (if errs.count > 0 then errs[1] else "Nothing updated.")) type:#warn
    else
    (
        local msg = "RizomUV  ·  UVs written to map channel " + ch as string + " of " + done as string + " object(s)."
        if errs.count > 0 do msg += "  Skipped " + errs[1] + (if errs.count > 1 then " ..." else "")
        MaxTools_Status msg type:(if errs.count > 0 then #warn else #ok)
    )
)

-- =========================================
-- LIGHTMAP UV (UV sayfası)
-- Kanal 1'in adaları (kullanıcının açtığı normal UV, 0..1 dışına taşabilir) lightmap kanalına kopyalanır
-- (Channel Info: UVW Mapping Paste), üstüne o kanalda Unwrap UVW eklenir ve MaxTools paketleyicisi texel eşitleyip
-- 0..1'e çakışmasız sığdırır (padding lightmap çözünürlüğünde piksel). Tekrar basınca eski kopyalar silinip yeniden kurulur.
-- RizomUV'de pack bu iş için kullanılamadı: bazı modellerde Pack hiçbir şey yapmadan dönüyor (2024.1, link API).
-- =========================================
fn MT_LightmapUV ch res padPx =
(
    local objs = for o in selection where superClassOf o == GeometryClass and not (isGroupHead o) collect o
    if objs.count == 0 do return (MaxTools_Status "Lightmap UV  ·  Select objects with UVs (map channel 1)." type:#warn)
    if ch < 2 do return (MaxTools_Status "Lightmap UV  ·  Lightmap channel must be 2 or higher." type:#warn)
    local done = #(), errs = #()
    for o in objs do
    (
        local m = snapshotAsMesh o
        local hasUV = meshop.getMapSupport m 1
        free m
        if not hasUV then append errs (o.name + ": no UVs on channel 1")
        else
        (
            -- Önceki Lightmap UV denemesinin modifier'larını kaldır (adı ile işaretli)
            for i = o.modifiers.count to 1 by -1 where matchPattern o.modifiers[i].name pattern:"MT Lightmap*" do
                deleteModifier o i
            channelInfo.CopyChannel o 3 1
            channelInfo.PasteChannel o 3 ch
            if o.modifiers.count > 0 do o.modifiers[1].name = "MT Lightmap Copy"
            local um = Unwrap_UVW()
            addModifier o um
            um.setMapChannel ch
            um.name = "MT Lightmap UV"
            select o
            MT_UV_PackMax res padPx 2 true
            append done o
        )
    )
    if done.count > 0 do select done
    redrawViews()
    if done.count == 0 then MaxTools_Status ("Lightmap UV  ·  " + errs[1]) type:#warn
    else
    (
        local msg = "Lightmap UV  ·  Channel " + ch as string + " packed into 0..1 on " + done.count as string + \
                    " object(s) (" + res as string + " px, " + padPx as string + " px padding)."
        if errs.count > 0 do msg += "  Skipped " + errs[1] + (if errs.count > 1 then " ..." else "")
        MaxTools_Status msg type:(if errs.count > 0 then #warn else #ok)
    )
)

-- =========================================
-- QUAD CHAMFER (Modeling > Edges)
-- Tek seferde düz pah (0 segment) 3 pahın buluştuğu köşeye üçgen koyar. Kullanıcının elle yaptığı iki aşamalı yöntem
-- köşeyi TEK dörtgen yapar: 1) üst / alt yüzlere bakan keskin kenarlar pahlanır, 2) dikey (iki yan yüz arasındaki)
-- keskin kenarlar + 1. aşama şeritlerinin köşedeki ek kenarları (iki şerit yüzü arasındaki kenar, dikey kenarın ucunda)
-- pahlanır. Seçim gerekmez, bütün obje; yalnızca Min angle'dan keskin kenarlar. "Yukarı" = objenin kendi Z ekseni.
-- Pah yüzleri geçici malzeme ID'si alır (yeni yüzleri bulmak için), sonunda komşu yüzün ID'sine döner.
-- Chamfer modifier: selectionoption 1 (stack seçimi), segments 0, chamfertype 1 (standart), açı filtresi kapalı.
-- =========================================
global MT_QchTag1 = 9991
global MT_QchTag2 = 9992

-- Yüz normalinin objenin kendi eksenlerindeki Z bileşeni (polyop normalleri dünya uzayında)
fn MT_QchLocalNz o f = (((polyop.getFaceNormal o f) * (inverse (o.transform.rotationpart as matrix3))).z)

-- Kenar keskin mi (iki yüzü arasındaki açı > minimum); açık kenar sayılmaz
fn MT_QchHard o e cosLim =
(
    local fs = (polyop.getFacesUsingEdge o e) as array
    fs.count == 2 and (dot (polyop.getFaceNormal o fs[1]) (polyop.getFaceNormal o fs[2])) < cosLim
)

fn MT_QchApply o es amt tag =
(
    polyop.setEdgeSelection o es
    local m = Chamfer()
    addModifier o m
    m.selectionoption = 1
    m.amount = amt
    m.segments = 0
    m.chamfertype = 1
    try (m.limiteffect = false; m.useminangle = false; m.usemaxangle = false) catch()
    m.setmaterial = true
    m.materialID = tag
    maxOps.CollapseNodeTo o 1 true
)

-- Geçici ID'li yüzlere komşu (gerçek ID'li) yüzün ID'si verilir; komşusu da geçiciyse sonraki turda
fn MT_QchRestoreIDs o =
(
    local todo = #()
    for f = 1 to polyop.getNumFaces o do
    (
        local fid = polyop.getFaceMatID o f
        if fid == MT_QchTag1 or fid == MT_QchTag2 do append todo f
    )
    local guard = 0
    while todo.count > 0 and guard < 20 do
    (
        local rest = #()
        for f in todo do
        (
            local got = 0
            for e in (polyop.getEdgesUsingFace o f) while got == 0 do
                for g in (polyop.getFacesUsingEdge o e) where g != f do
                (
                    local id = polyop.getFaceMatID o g
                    if id != MT_QchTag1 and id != MT_QchTag2 do got = id
                )
            if got > 0 then polyop.setFaceMatID o f got else append rest f
        )
        todo = rest
        guard += 1
    )
    for f in todo do polyop.setFaceMatID o f 1
)

-- Obje Modify panelinde Edge / Border modundaysa seçili kenarlar, değilse undefined (tüm obje)
fn MT_QchSelEdges o =
(
    local res = undefined
    try
    (
        if selection.count == 1 and selection[1] == o and (getCommandPanelTaskMode()) == #modify and \
           (subObjectLevel == 2 or subObjectLevel == 3) do
        (
            local es = polyop.getEdgeSelection o
            if not es.isEmpty do res = es
        )
    )
    catch (res = undefined)
    res
)

-- p, a-b doğru parçası üzerinde mi (pah kenarı kısaltır ama doğrusu aynı kalır)
fn MT_QchOnSeg p a b tol =
(
    local ab = b - a
    local L2 = dot ab ab
    if L2 < 1e-12 then false
    else
    (
        local t = (dot (p - a) ab) / L2
        t > -0.001 and t < 1.001 and (length (p - (a + ab * t))) < tol
    )
)

-- Tek obje: selEs undefined = tüm objenin keskin kenarları, bitarray = yalnızca seçili kenarlar. Dönüş: pahlanan kenar sayısı
fn MT_QchObject o amt cosLim selEs =
(
    -- 1) üst / alt yüzlere bakan kenarlar
    local es1 = #{}
    local segs = #()   -- seçili modda 2. aşamanın dikey kenarları: uç konumları (pahtan sonra numaralar değişir)
    if selEs == undefined then
    (
        for f = 1 to polyop.getNumFaces o where abs (MT_QchLocalNz o f) > 0.5 do
            for e in (polyop.getEdgesUsingFace o f) where MT_QchHard o e cosLim do es1[e] = true
    )
    else
    (
        for e in selEs do
        (
            local tb = false
            for f in (polyop.getFacesUsingEdge o e) where abs (MT_QchLocalNz o f) > 0.5 do tb = true
            if tb then es1[e] = true
            else
            (
                local ev = polyop.getEdgeVerts o e
                append segs #(polyop.getVert o ev[1], polyop.getVert o ev[2])
            )
        )
    )
    local n1 = es1.numberSet
    if n1 > 0 do MT_QchApply o es1 amt MT_QchTag1
    -- 2) dikey kenarlar + köşedeki şerit ek kenarları
    local es2 = #{}
    if selEs == undefined then
    (
        for e = 1 to polyop.getNumEdges o do
        (
            local fs = (polyop.getFacesUsingEdge o e) as array
            if fs.count == 2 and (polyop.getFaceMatID o fs[1]) != MT_QchTag1 and (polyop.getFaceMatID o fs[2]) != MT_QchTag1 and \
               abs (MT_QchLocalNz o fs[1]) <= 0.5 and abs (MT_QchLocalNz o fs[2]) <= 0.5 and MT_QchHard o e cosLim do es2[e] = true
        )
    )
    else if segs.count > 0 do
    (
        local tol = amt * 0.01 + 0.0001
        for e = 1 to polyop.getNumEdges o do
        (
            local ev = polyop.getEdgeVerts o e
            local p1 = polyop.getVert o ev[1], p2 = polyop.getVert o ev[2]
            for s in segs where not es2[e] and (MT_QchOnSeg p1 s[1] s[2] tol) and (MT_QchOnSeg p2 s[1] s[2] tol) do es2[e] = true
        )
    )
    if not es2.isEmpty do
    (
        local ends = polyop.getVertsUsingEdge o es2
        for e in (polyop.getEdgesUsingVert o ends) where not es2[e] do
        (
            local fs = (polyop.getFacesUsingEdge o e) as array
            if fs.count == 2 and (polyop.getFaceMatID o fs[1]) == MT_QchTag1 and (polyop.getFaceMatID o fs[2]) == MT_QchTag1 do es2[e] = true
        )
    )
    local n2 = es2.numberSet
    if n2 > 0 do MT_QchApply o es2 amt MT_QchTag2
    MT_QchRestoreIDs o
    polyop.setEdgeSelection o #{}
    n1 + n2
)

fn MT_QuadChamfer amtStr minAng =
(
    local amt = MT_DecodeLen amtStr 0
    local cosLim = cos (amax 1.0 (amin 179.0 minAng))
    local objs = for o in selection where superClassOf o == GeometryClass and not (isGroupHead o) collect o
    if amt <= 0 then MaxTools_Status "Quad Chamfer  ·  Amount must be greater than 0 (e.g. 0.5cm)." type:#warn
    else if objs.count == 0 then MaxTools_Status "Quad Chamfer  ·  Select Editable Poly objects." type:#warn
    else
    (
        local done = 0, skipped = #(), selMode = false
        undo "Quad Chamfer" on
        (
            for o in objs do
            (
                if classOf o.baseObject != Editable_Poly or o.modifiers.count > 0 then append skipped o.name
                else
                (
                    local selEs = MT_QchSelEdges o
                    if selEs != undefined do selMode = true
                    if (MT_QchObject o amt cosLim selEs) > 0 do done += 1
                )
            )
        )
        -- Seçili kenarlarla çalışıldıysa Edge moduna geri dön
        if selMode do try (subObjectLevel = 2) catch()
        redrawViews()
        if done == 0 and skipped.count > 0 then
            MaxTools_Status ("Quad Chamfer  ·  Needs Editable Poly without modifiers (collapse first): " + skipped[1] + ".") type:#warn
        else if done == 0 then MaxTools_Status "Quad Chamfer  ·  No sharp edges found (lower Min angle)." type:#warn
        else MaxTools_Status ("Quad Chamfer  ·  " + (if selMode then "Selected edges chamfered" else done as string + " object(s) chamfered") + \
            ", corners are quads." + (if skipped.count > 0 then "  Skipped (not Editable Poly / has modifiers): " + skipped[1] + "." else "")) \
            type:(if skipped.count > 0 then #warn else #ok)
    )
)

-- =========================================
-- CLEAN INSET (Modeling > Polygons, MT_Ci*): grup inset, iç halka kendi üstüne katlanmaz.
-- Sıkı kavisli kenarda (yarıçap < miktar) normal inset iç noktaları birbirinin içinden geçirir (kırlangıç kuyruğu).
-- Burada: extrude 0 ile topoloji kurulur (Fix modunda var olan inset kullanılır), her iç nokta iki komşu dış kenarın
-- yüz düzlemindeki ofset çizgilerinin kesişimine konur; dış kenar yönüne göre TERSİNE dönen iç kenarların uçları
-- tek noktada birleştirilir (zincir halinde, kararlı olana dek), sonra kaynak yapılır. Dış çerçeve hiç değişmez.
-- =========================================
fn MT_CiNormal o f =
(
    local vs = polyop.getFaceVerts o f
    local m = vs.count, nn = [0, 0, 0]
    for i = 1 to m do nn += cross (polyop.getVert o vs[i]) (polyop.getVert o vs[if i == m then 1 else i + 1])
    if (length nn) < 1e-12 then [0, 0, 1] else normalize nn
)
fn MT_CiCenter o f =
(
    local vs = polyop.getFaceVerts o f
    local c = [0, 0, 0]
    for v in vs do c += polyop.getVert o v
    c / vs.count
)

-- Seçili yüzlerin sınır kenarları (tek seçili yüze ait)
fn MT_CiBorder o capFs =
(
    local bd = #{}
    for e in (polyop.getEdgesUsingFace o capFs) do
    (
        local k = 0
        for f in (polyop.getFacesUsingEdge o e) where capFs[f] do k += 1
        if k == 1 do bd[e] = true
    )
    bd
)

-- Sınır halkaları: #(#(noktalar, kenarlar)); kenar i = nokta i -> nokta i+1 (son kenar başa döner)
fn MT_CiLoops o bd =
(
    local done = #{}, loops = #()
    for e0 in bd where not done[e0] do
    (
        local vs = #(), es = #()
        local ev = polyop.getEdgeVerts o e0
        local v0 = ev[1], cur = ev[2]
        done[e0] = true
        append vs v0
        append es e0
        local ok = true, guard = 0
        while cur != v0 and ok and guard < 200000 do
        (
            guard += 1
            append vs cur
            local nx = 0
            for e in (polyop.getEdgesUsingVert o cur) where bd[e] and not done[e] and nx == 0 do nx = e
            if nx == 0 then ok = false
            else
            (
                done[nx] = true
                append es nx
                local v2 = polyop.getEdgeVerts o nx
                cur = if v2[1] == cur then v2[2] else v2[1]
            )
        )
        if ok and vs.count >= 3 do append loops #(vs, es)
    )
    loops
)

-- İç noktanın dış karşılığı: seçili yüze değmeyen tek kenarın öbür ucu (0 = yok / birden çok)
fn MT_CiOuter o v capFs bd =
(
    local res = 0, cnt = 0
    for e in (polyop.getEdgesUsingVert o v) where not bd[e] do
    (
        local touch = false
        for f in (polyop.getFacesUsingEdge o e) where capFs[f] do touch = true
        if not touch do
        (
            cnt += 1
            local ev = polyop.getEdgeVerts o e
            res = if ev[1] == v then ev[2] else ev[1]
        )
    )
    if cnt == 1 then res else 0
)

fn MT_CiPrev k n = (if k > 1 then k - 1 else n)
fn MT_CiNext k n = (if k < n then k + 1 else 1)
fn MT_CiSpan a b n = (if b >= a then b - a + 1 else b + n - a + 1)

-- Koşu (a..b, halkada sarabilir) konumu: a'dan önceki ve b'den sonraki dış kenarın ofset çizgilerinin kesişimi
fn MT_CiRunPos opos dirs ps amt a b n =
(
    local pa = MT_CiPrev a n
    local p1 = opos[pa] + ps[pa] * amt, d1 = dirs[pa]
    local p2 = opos[b] + ps[b] * amt, d2 = dirs[b]
    local cnt = MT_CiSpan a b n
    -- yedek: dış noktaların ortalaması + ortalama içe yön
    local avg = [0, 0, 0], k = a
    for i = 1 to cnt do
    (
        local pv = ps[MT_CiPrev k n] + ps[k]
        if (length pv) < 1e-6 do pv = ps[k]
        avg += opos[k] + (normalize pv) * amt
        k = MT_CiNext k n
    )
    avg /= cnt
    local bb = dot d1 d2
    local den = 1.0 - bb * bb
    if den < 1e-6 then avg
    else
    (
        local w = p1 - p2
        local dd = dot d1 w, ee = dot d2 w
        local s = (bb * ee - dd) / den, t = (ee - bb * dd) / den
        local q = ((p1 + d1 * s) + (p2 + d2 * t)) * 0.5
        if (distance q avg) > amt * 8.0 then avg else q
    )
)

-- Bir halkayı çözer: #(kaynak yapılacak noktalar, birleşen nokta sayısı) ya da undefined (inset topolojisi değil)
fn MT_CiSolveLoop o capFs bd lp amt fixMode =
(
    local vs = lp[1], es = lp[2]
    local n = vs.count
    local outs = for v in vs collect (MT_CiOuter o v capFs bd)
    if (findItem outs 0) > 0 then undefined
    else
    (
        local opos = for v in outs collect (polyop.getVert o v)
        local dirs = #(), ps = #()
        for j = 1 to n do
        (
            local j2 = MT_CiNext j n
            local dv = opos[j2] - opos[j]
            if (length dv) < 1e-7 do dv = (polyop.getVert o vs[j2]) - (polyop.getVert o vs[j])
            if (length dv) < 1e-7 do dv = [1, 0, 0]
            dv = normalize dv
            local f = 0
            for ff in (polyop.getFacesUsingEdge o es[j]) where capFs[ff] do f = ff
            local pp = cross (MT_CiNormal o f) dv
            if (length pp) < 1e-9 then pp = [0, 0, 1] else pp = normalize pp
            if (dot pp ((MT_CiCenter o f) - opos[j])) < 0 do pp = -pp
            append dirs dv
            append ps pp
        )
        -- Fix modu: miktar var olan insetten tahmin edilir
        if fixMode do
        (
            local sm = 0.0, sc = 0
            for j = 1 to n do
            (
                local d = dot ((polyop.getVert o vs[j]) - opos[j]) ps[j]
                if d > 1e-6 do (sm += d; sc += 1)
            )
            amt = if sc > 0 then sm / sc else 0.0
        )
        if amt <= 0 then undefined
        else
        (
            local ra = for k = 1 to n collect k
            local rb = for k = 1 to n collect k
            local pos = #()
            local changed = true, guard = 0
            while changed and guard < n + 5 do
            (
                guard += 1
                local nr = ra.count
                pos = for r = 1 to nr collect (MT_CiRunPos opos dirs ps amt ra[r] rb[r] n)
                changed = false
                if nr > 2 do
                (
                    -- koşu r ile r+1 arasındaki dış kenar rb[r]: iç kenar ters dönmüşse birleştir
                    local flip = for r = 1 to nr collect ((dot (pos[MT_CiNext r nr] - pos[r]) dirs[rb[r]]) <= amt * 1e-4)
                    if (findItem flip true) > 0 do
                    (
                        changed = true
                        if (findItem flip false) == 0 then
                        (
                            ra = #(1)
                            rb = #(n)
                        )
                        else
                        (
                            -- ters dönmemiş bir sınırdan başlayıp zincirleri birleştir
                            local s0 = MT_CiNext (findItem flip false) nr
                            local na = #(), nb = #()
                            local r = s0
                            for i = 1 to nr do
                            (
                                if i == 1 or not flip[MT_CiPrev r nr] then (append na ra[r]; append nb rb[r])
                                else nb[nb.count] = rb[r]
                                r = MT_CiNext r nr
                            )
                            ra = na
                            rb = nb
                        )
                    )
                )
            )
            local wv = #{}, merged = 0
            for r = 1 to ra.count do
            (
                local cnt = MT_CiSpan ra[r] rb[r] n
                local q = if ra.count <= 2 then (MT_CiRunPos opos dirs ps amt 1 n n) else pos[r]
                local k = ra[r]
                for i = 1 to cnt do
                (
                    polyop.setVert o vs[k] q
                    if cnt > 1 do wv[vs[k]] = true
                    k = MT_CiNext k n
                )
                if cnt > 1 do merged += cnt - 1
            )
            #(wv, merged)
        )
    )
)

-- Editable Poly üzerinde: #(çözülen halka, birleşen nokta, başarısız halka)
fn MT_CiRun o faces amt fixMode =
(
    if not fixMode do polyop.extrudeFaces o faces 0.0
    local bd = MT_CiBorder o faces
    local loops = MT_CiLoops o bd
    local wv = #{}, ok = 0, merged = 0, bad = 0
    for lp in loops do
    (
        local r = MT_CiSolveLoop o faces bd lp amt fixMode
        if r == undefined then bad += 1
        else (ok += 1; merged += r[2]; wv += r[1])
    )
    if not wv.isEmpty do
    (
        local wt = o.weldThreshold
        o.weldThreshold = 0.0001
        polyop.weldVertsByThreshold o wv
        o.weldThreshold = wt
    )
    #(ok, merged, bad)
)

fn MT_CleanInset fixMode amtStr =
(
    local amt = if fixMode then 1.0 else MT_DecodeLen amtStr 0
    local o = if selection.count == 1 then selection[1] else undefined
    local faces = #{}
    if o != undefined and classOf o.baseObject == Editable_Poly and o.modifiers.count == 0 do
        try (if (getCommandPanelTaskMode()) == #modify and subObjectLevel >= 4 do faces = polyop.getFaceSelection o) catch()
    if amt <= 0 then MaxTools_Status "Clean Inset  ·  Amount must be greater than 0 (e.g. 1cm)." type:#warn
    else if o == undefined then MaxTools_Status "Clean Inset  ·  Select one Editable Poly object." type:#warn
    else if classOf o.baseObject != Editable_Poly or o.modifiers.count > 0 then
        MaxTools_Status "Clean Inset  ·  Needs Editable Poly without modifiers (collapse the stack first)." type:#warn
    else if faces.isEmpty then MaxTools_Status "Clean Inset  ·  Select polygons (Polygon mode)." type:#warn
    else
    (
        local r
        -- undo etiketi sabit metin olmalı (ifade verilirse "undo-context requires BooleanClass")
        if fixMode then (undo "Fix Inset" on r = MT_CiRun o faces amt true)
        else (undo "Clean Inset" on r = MT_CiRun o faces amt false)
        polyop.setFaceSelection o faces
        try (subObjectLevel = 4) catch()
        redrawViews()
        if r[1] == 0 then
            MaxTools_Status (if fixMode then "Fix Inset  ·  Selection is not a fresh inset (select the inner polygons right after Inset)." \
                else "Clean Inset  ·  Could not build the inset on this selection.") type:#warn
        else MaxTools_Status ((if fixMode then "Fix Inset" else "Clean Inset") + "  ·  " + r[1] as string + " border loop(s), " + \
            r[2] as string + " overlapping vert(s) merged." + (if r[3] > 0 then "  " + r[3] as string + " loop(s) skipped." else "")) \
            type:(if r[3] > 0 then #warn else #ok)
    )
)

-- =========================================
-- SPLINE ARRAY (9. sayfa, MT_Sa*): RailClone benzeri katmanlı dizi (korkuluk, çit, merdiven korkuluğu...)
-- Katmanlar C#'ta tutulur; tanım MT_UI.SaDef(): "genel~katman~katman..." (her kayıt "anahtar:değer|...").
--   Rail  : profil (Rect / Round / Shape) yol boyunca süpürülür. Height = yoldan DİKEY uzaklık (profil merkezi),
--           Side offset = yatay, yolun sağına; köşelerde gönye. Shape profili kendi pivotuna göre, yerel XY'de.
--   Posts : obje (seçilmemişse kutu / silindir) yol boyunca çoğaltılır: uçlar, köşeler, Spacing (köşeler arası eşit)
--           ya da Fill (önceki Posts katmanlarının ARASINI doldurur: korkuluk dikmeleri arası çubuklar); her N'inci
--           yerine aksan objesi. Obje tabanıyla (yerel bbox alt) yola oturur; yerel X yol yönüne bakar.
-- Eğim / merdiven: yol 3B olabilir (raylar dikey kaydırılır, dikmeler dik kalır = Upright). "Project onto surface":
--   yol alttaki yüzeye indirilir; Step smoothing > 0 ise basamaklar burun çizgisine yumuşatılır (boşluğu sınırlı üst
--   zarf). Posts "Drop to surface": taban alttaki yüzeye (basamağa) iner, tepe yoldan ölçülen yükseklikte kalır.
-- Sonuç "<yol>_Array" Editable Mesh, pivot yolun pivotunda: MT_ArraySrc = yol handle, MT_ArrayDef = tanım.
--   Yol düzenlenince (Live) sonuç KENDİ tanımıyla yerinde güncellenir (undo kaydı yok; geri alma yolu değiştirip
--   yine yeniden üretir).
-- =========================================
global MT_SaDirty = #()
global MT_SaWatch
global MT_SaRightAt

fn MT_SaRec s =
(
    local d = Dictionary #string
    for f in (filterString s "|") do
    (
        local i = findString f ":"
        if i != undefined and i > 1 do PutDictValue d (substring f 1 (i - 1)) (substring f (i + 1) -1)
    )
    d
)
fn MT_SaStr d k def = (if HasDictValue d k then GetDictValue d k else def)
fn MT_SaInt d k def =
(
    local v = (MT_SaStr d k "") as integer
    if v == undefined then def else v
)
fn MT_SaLen d k def = MT_DecodeLen (MT_SaStr d k "") def
fn MT_SaOn d k = ((MT_SaInt d k 0) == 1)

-- "genel~katman~..." -> #(genel sözlük, #(katman sözlükleri))
fn MT_SaParse def =
(
    local recs = filterString def "~"
    local g = if recs.count > 0 then MT_SaRec recs[1] else Dictionary #string
    local lys = #()
    for i = 2 to recs.count do append lys (MT_SaRec recs[i])
    #(g, lys)
)

-- Tanımdaki obje (handle, bulunamazsa ad ile)
fn MT_SaNode d k =
(
    local h = MT_SaInt d k 0
    local n = if h > 0 then maxOps.getNodeByHandle h else undefined
    if n == undefined or not (isValidNode n) do
    (
        local nm = MT_SaStr d (k + "N") ""
        n = if nm != "" then getNodeByName nm else undefined
    )
    if n != undefined and isValidNode n then n else undefined
)

fn MT_SaNext i n = (if i < n then i + 1 else 1)
fn MT_SaRev a =
(
    local r = #()
    for i = a.count to 1 by -1 do append r a[i]
    r
)

-- Çakışan ardışık noktaları atar; #(noktalar, düğüm bayrakları, kapalı)
fn MT_SaDedupe pts knot closedS =
(
    local p2 = #(), k2 = #()
    for i = 1 to pts.count do
    (
        if p2.count == 0 or (distance pts[i] p2[p2.count]) > 1e-4 then (append p2 pts[i]; append k2 knot[i])
        else if knot[i] do k2[k2.count] = true
    )
    if closedS and p2.count > 2 and (distance p2[1] p2[p2.count]) <= 1e-4 do (deleteItem p2 p2.count; deleteItem k2 k2.count)
    #(p2, k2, closedS)
)

-- Spline'ın çoklu çizgisi (dünya koordinatları). Eğri segmentler detail parçaya bölünür, düz olanlar bölünmez.
fn MT_SaSplinePts shp si detail =
(
    local pts = #(), knot = #()
    local closedS = isClosed shp si
    local nk = numKnots shp si
    local nseg = numSegments shp si
    for sg = 1 to nseg do
    (
        local k2 = if sg == nk then 1 else sg + 1
        local p0 = getKnotPoint shp si sg
        local p1 = getKnotPoint shp si k2
        local steps = 1
        if detail > 1 do
        (
            local ch = p1 - p0
            local cl = length ch
            local dev = 0.0
            for tt in #(0.25, 0.5, 0.75) do
            (
                local q = interpBezier3D shp si sg tt
                local u = if cl > 1e-6 then (dot (q - p0) ch) / (cl * cl) else 0.0
                dev = amax dev (distance q (p0 + ch * u))
            )
            if dev > (amax cl 1e-3) * 0.002 do steps = detail
        )
        if sg == 1 do (append pts p0; append knot true)
        for j = 1 to steps - 1 do (append pts (interpBezier3D shp si sg (j as float / steps)); append knot false)
        if not (closedS and sg == nseg) do (append pts p1; append knot true)
    )
    MT_SaDedupe pts knot closedS
)

-- Kümülatif uzunluk: s[i] = i. noktanın mesafesi; son eleman toplam (kapalıda başa dönüş dahil)
fn MT_SaCum pts closedS =
(
    local n = pts.count
    local m = if closedS then n else n - 1
    local s = #(0.0)
    for i = 1 to m do append s (s[i] + distance pts[i] pts[MT_SaNext i n])
    s
)
fn MT_SaFlat v =
(
    local f = [v.x, v.y, 0.0]
    if (length f) < 1e-6 then [1.0, 0.0, 0.0] else normalize f
)
fn MT_SaSegDir pts k = normalize (pts[MT_SaNext k pts.count] - pts[k])
fn MT_SaInSeg i n closedS = (if i > 1 then i - 1 else if closedS then n else 0)
fn MT_SaOutSeg i n closedS = (if closedS or i < n then i else 0)
fn MT_SaTurn a b = (acos (amin 1.0 (amax -1.0 (dot a b))))

-- Köşe mesafeleri: yön değişimi cAng dereceden büyük olan düğümler (eğim değişimi de köşedir: merdiven başı / sahanlık)
fn MT_SaCorners pts knot closedS s cAng =
(
    local n = pts.count, res = #()
    for i = 1 to n where knot[i] do
    (
        local a = MT_SaInSeg i n closedS, b = MT_SaOutSeg i n closedS
        if a > 0 and b > 0 and (MT_SaTurn (MT_SaSegDir pts a) (MT_SaSegDir pts b)) > cAng do append res s[i]
    )
    res
)

-- Yatay yön; dikeye yakınsa (basamak alnı) undefined
fn MT_SaHz v =
(
    if v == undefined then undefined
    else
    (
        local f = [v.x, v.y, 0.0]
        if (length f) < 1e-6 or (length f) < 0.1 * (length v) then undefined else normalize f
    )
)

-- Spline'ın köşe ve açık uç noktaları: #(konum, gelen yön, giden yön (3B; undefined = yok), köşe mi)
fn MT_SaJoints pts knot closedS cAng =
(
    local n = pts.count, res = #()
    if not closedS do append res #(pts[1], undefined, MT_SaSegDir pts 1, false)
    for i = 1 to n where knot[i] do
    (
        local a = MT_SaInSeg i n closedS, b = MT_SaOutSeg i n closedS
        if a > 0 and b > 0 do
        (
            local da = MT_SaSegDir pts a, db = MT_SaSegDir pts b
            if (MT_SaTurn da db) > cAng do append res #(pts[i], da, db, true)
        )
    )
    if not closedS do append res #(pts[n], MT_SaSegDir pts (n - 1), undefined, false)
    res
)

-- Birbirine tol'dan yakın noktalar tek köşe: break atılmış spline uçları birleşir (eksik gelen/giden yön tamamlanır)
fn MT_SaMergeJoint jts j tol cAng =
(
    local hit = 0
    for k = 1 to jts.count while hit == 0 do if (distance jts[k][1] j[1]) <= tol do hit = k
    if hit == 0 then append jts #(j[1], j[2], j[3], j[4])
    else
    (
        local e = jts[hit]
        if j[2] != undefined do (if e[2] == undefined then e[2] = j[2] else if e[3] == undefined do e[3] = -j[2])
        if j[3] != undefined do (if e[3] == undefined then e[3] = j[3] else if e[2] == undefined do e[2] = -j[3])
        e[4] = e[4] or j[4] or (e[2] != undefined and e[3] != undefined and (MT_SaTurn e[2] e[3]) > cAng)
    )
)

-- Köşe parçası çerçevesi: hep dik (Z yukarı), yalnızca Z etrafında döner.
-- mode 1 = gelen kola hizalı, 2 = açıortay, 3 = dünya ekseni. Dönüş #(matrix3, sağ vektör * gönye ölçeği)
fn MT_SaJointFrame j mode =
(
    local zUp = [0.0, 0.0, 1.0]
    local fIn = MT_SaHz j[2], fOut = MT_SaHz j[3]
    if fIn == undefined do fIn = fOut
    if fOut == undefined do fOut = fIn
    if fIn == undefined do (fIn = [1.0, 0.0, 0.0]; fOut = fIn)
    local hr = MT_SaRightAt #() false fIn fOut
    local x = case mode of (2: hr[1]; 3: [1.0, 0.0, 0.0]; default: fIn)
    #(matrix3 x (cross zUp x) zUp j[1], hr[2])
)

-- k. segmentin yatay yönü; dikey segmentte (basamak alnı) en yakın yatay segmentinki
fn MT_SaHzSeg pts closedS k =
(
    local n = pts.count
    local m = if closedS then n else n - 1
    local r = MT_SaHz (MT_SaSegDir pts k)
    for o = 1 to m while r == undefined do
    (
        for kk in #(k - o, k + o) while r == undefined do
        (
            local q = kk
            if closedS do q = (mod (q - 1 + m * 4) m) as integer + 1
            if q >= 1 and q <= m do r = MT_SaHz (MT_SaSegDir pts q)
        )
    )
    if r == undefined then [1.0, 0.0, 0.0] else r
)

fn MT_SaWrap d tot = (if tot <= 0 then d else (local x = mod d tot; if x < 0 then x + tot else x))

-- Mesafeleri sıralar, 1e-3'ten yakın olanları birleştirir (kapalıda tot ~ 0)
fn MT_SaSortU arr tot closedS =
(
    local a = #()
    for d in arr do append a (if closedS then MT_SaWrap d tot else d)
    sort a
    local r = #()
    for d in a do if r.count == 0 or (d - r[r.count]) > 1e-3 do append r d
    if closedS and r.count > 1 and (r[1] + tot - r[r.count]) <= 1e-3 do deleteItem r r.count
    r
)

-- Yol üzerinde d mesafesi: #(nokta, segment, düğüm indeksi (0 = segment içi))
fn MT_SaAt pts s closedS d =
(
    local n = pts.count
    local tot = s[s.count]
    if closedS do d = MT_SaWrap d tot
    d = amax 0.0 (amin tot d)
    local m = s.count - 1
    local k = 1
    while k < m and s[k + 1] < d do k += 1
    local sl = s[k + 1] - s[k]
    local f = if sl > 1e-9 then (d - s[k]) / sl else 0.0
    local p = pts[k] + (pts[MT_SaNext k n] - pts[k]) * f
    local vi = 0
    if (d - s[k]) < 1e-4 then vi = k
    else if (s[k + 1] - d) < 1e-4 do vi = MT_SaNext k n
    #(p, k, vi)
)

-- Düğümde yatay sağ vektör (açıortaya dik), gönye ölçeğiyle: ofset raylar ve dikmeler köşede aynı hizada kalır
fn MT_SaRightAt pts closedS dIn dOut =
(
    local fIn = MT_SaFlat dIn, fOut = MT_SaFlat dOut
    local hx = fIn + fOut
    hx = if (length hx) < 1e-4 then fOut else normalize hx
    local rgt = cross hx [0.0, 0.0, 1.0]
    #(hx, rgt * (1.0 / (amax 0.25 (dot rgt (cross fIn [0.0, 0.0, 1.0])))))
)

fn MT_SaVertRight pts closedS i =
(
    local n = pts.count
    local a = MT_SaInSeg i n closedS, b = MT_SaOutSeg i n closedS
    local dIn = MT_SaSegDir pts (if a > 0 then a else b)
    local dOut = MT_SaSegDir pts (if b > 0 then b else a)
    (MT_SaRightAt pts closedS dIn dOut)[2]
)

-- Dikme çerçevesi: X yol yönü (köşede açıortay), Z yukarı (Upright) ya da eğime dik (Follow slope).
-- Dönüş #(matrix3 (konum = yol noktası), sağ vektör * gönye ölçeği)
fn MT_SaFrame pts s closedS d follow =
(
    local loc = MT_SaAt pts s closedS d
    local n = pts.count
    local p = loc[1], k = loc[2], vi = loc[3]
    local a = k, b = k
    if vi > 0 do
    (
        local ia = MT_SaInSeg vi n closedS, ib = MT_SaOutSeg vi n closedS
        a = if ia > 0 then ia else ib
        b = if ib > 0 then ib else ia
    )
    local dIn = MT_SaSegDir pts a, dOut = MT_SaSegDir pts b
    local hr = MT_SaRightAt pts closedS (MT_SaHzSeg pts closedS a) (MT_SaHzSeg pts closedS b)
    local hx = hr[1]
    local zUp = [0.0, 0.0, 1.0]
    local tm
    if follow then
    (
        local x3 = dIn + dOut
        x3 = if (length x3) < 1e-4 then dOut else normalize x3
        local zz = zUp - x3 * (dot zUp x3)
        zz = if (length zz) < 1e-4 then [0.0, 1.0, 0.0] else normalize zz
        tm = matrix3 x3 (cross zz x3) zz p
    )
    else tm = matrix3 hx (cross zUp hx) zUp p
    #(tm, hr[2])
)

-- ----- Yüzey: ışınla aşağıdaki ilk yüzey -----
fn MT_SaHitZ p surf excl =
(
    local r = ray p [0.0, 0.0, -1.0]
    local best = undefined
    if surf != undefined then
    (
        local h = intersectRay surf r
        if h != undefined do best = h.pos.z
    )
    else
    (
        local hits = intersectRayScene r
        for h in hits where (findItem excl h[1]) == 0 and not h[1].isHidden do
            if best == undefined or h[2].pos.z > best do best = h[2].pos.z
    )
    best
)

fn MT_SaTopZ surf =
(
    local z = -1e30
    if surf != undefined then z = surf.max.z
    else for o in geometry where not o.isHidden do z = amax z o.max.z
    if z < -1e29 do z = 0.0
    z + 10.0
)

-- Neredeyse doğrusal ara noktaları atar (eps sapma)
fn MT_SaSimplify ps eps =
(
    local n = ps.count
    if n < 3 do return ps
    local r = #(ps[1])
    local a = 1
    local j = 3
    while j <= n do
    (
        local ok = true
        local ch = ps[j] - ps[a]
        local cl = length ch
        local k = a + 1
        while ok and k < j do
        (
            local u = if cl > 1e-9 then (dot (ps[k] - ps[a]) ch) / (cl * cl) else 0.0
            if (distance ps[k] (ps[a] + ch * u)) > eps do ok = false
            k += 1
        )
        if not ok do (append r ps[j - 1]; a = j - 1)
        j += 1
    )
    append r ps[n]
    r
)

-- Basamak yumuşatma: noktalardan, aradaki hiçbir noktanın üstünde kalmayan ve altındaki boşluğu tol'u aşmayan en uzun
-- kirişlerle üst zarf (merdivende basamak burunlarından geçen çizgi; sahanlıkta boşluk sınırı yüzünden zemine iner).
fn MT_SaStepSmooth ps ss tol =
(
    local n = ps.count
    local keep = #(ps[1])
    local look = MT_DecodeLen "6m" 600.0
    local i = 1
    while i < n do
    (
        local best = i + 1
        local maxS = -1e30, minU = 1e30
        local j = i + 1
        local stop = false
        while j <= n and not stop do
        (
            local dx = ss[j] - ss[i]
            if dx > look then stop = true
            else if dx > 1e-6 do
            (
                local sl = (ps[j].z - ps[i].z) / dx
                if sl >= maxS - 1e-6 and sl <= minU + 1e-6 do best = j
                maxS = amax maxS sl
                minU = amin minU ((tol + ps[j].z - ps[i].z) / dx)
                if maxS > minU + 1e-6 do stop = true
            )
            j += 1
        )
        append keep ps[best]
        i = best
    )
    keep
)

-- Yolu alttaki yüzeye indirir: #(noktalar, düğüm bayrakları (hepsi düğüm: köşe açıyla belirlenir))
fn MT_SaProject pts closedS surf excl tol =
(
    local s = MT_SaCum pts closedS
    local tot = s[s.count]
    local stp = amax (tot / 1500.0) (MT_DecodeLen "4cm" 4.0)
    local nS = amax 2 ((tot / stp) as integer + 1)
    local topZ = MT_SaTopZ surf
    local dl = #()
    for d in s do append dl d
    for j = 0 to nS do append dl (tot * j / nS)
    dl = MT_SaSortU dl tot closedS
    local ps = #(), ss = #()
    for d in dl do
    (
        local p = copy (MT_SaAt pts s closedS d)[1]
        local hz = MT_SaHitZ [p.x, p.y, topZ] surf excl
        if hz != undefined do p.z = hz
        append ps p
        append ss d
    )
    if tol > 0 and ps.count > 2 do ps = MT_SaStepSmooth ps ss tol
    ps = MT_SaSimplify ps (MT_DecodeLen "0.2cm" 0.2)
    local kn = #()
    for p in ps do append kn true
    MT_SaDedupe ps kn closedS
)

-- ----- Profiller (2B, x = sağ, y = yukarı, saat yönünün tersine) -----
fn MT_SaArea2 pts =
(
    local a = 0.0
    for i = 1 to pts.count do
    (
        local q = pts[MT_SaNext i pts.count]
        a += pts[i].x * q.y - q.x * pts[i].y
    )
    a * 0.5
)
fn MT_SaProfRect w d = #([-w * 0.5, -d * 0.5], [w * 0.5, -d * 0.5], [w * 0.5, d * 0.5], [-w * 0.5, d * 0.5])
fn MT_SaProfRound r sides =
(
    local res = #()
    for i = 0 to sides - 1 do
    (
        local a = 360.0 * i / sides + 180.0 / sides
        append res [r * (cos a), r * (sin a)]
    )
    res
)
fn MT_SaProfShape shp detail =
(
    local cp = copy shp
    convertToSplineShape cp
    local inv = inverse shp.transform
    local res = #()
    if (numSplines cp) > 0 do
    (
        local sp = MT_SaSplinePts cp 1 (amax detail 4)
        for p in sp[1] do
        (
            local q = p * inv
            append res [q.x, q.y]
        )
    )
    delete cp
    if (MT_SaArea2 res) < 0 do res = MT_SaRev res
    res
)

-- Kulak kırpma (CCW 2B çokgen) -> #([i, j, k] ...); içbükey özel profillerin uç kapakları için
fn MT_SaInTri p a b c =
(
    local d1 = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
    local d2 = (c.x - b.x) * (p.y - b.y) - (c.y - b.y) * (p.x - b.x)
    local d3 = (a.x - c.x) * (p.y - c.y) - (a.y - c.y) * (p.x - c.x)
    d1 >= 0 and d2 >= 0 and d3 >= 0
)
fn MT_SaIsEar pts idx i =
(
    local nn = idx.count
    local ia = idx[if i == 1 then nn else i - 1], ib = idx[i], ic = idx[if i == nn then 1 else i + 1]
    local a = pts[ia], b = pts[ib], c = pts[ic]
    local ok = ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) > 1e-12
    local j = 1
    while ok and j <= nn do
    (
        local jj = idx[j]
        if jj != ia and jj != ib and jj != ic and (MT_SaInTri pts[jj] a b c) do ok = false
        j += 1
    )
    ok
)
fn MT_SaEarClip pts =
(
    local idx = #()
    for q = 1 to pts.count do append idx q
    local tris = #()
    while idx.count > 3 do
    (
        local nn = idx.count
        local i = 1
        while i <= nn and not (MT_SaIsEar pts idx i) do i += 1
        if i > nn do i = 1      -- dejenere profil: zorla kes
        append tris [idx[if i == 1 then nn else i - 1], idx[i], idx[if i == nn then 1 else i + 1]]
        deleteItem idx i
    )
    if idx.count == 3 do append tris [idx[1], idx[2], idx[3]]
    tris
)

fn MT_SaAdj a b np = (local dd = abs (a - b); dd == 1 or dd == np - 1)
fn MT_SaCapHide tr np =
(
    local hm = 0
    if not (MT_SaAdj tr[1] tr[2] np) do hm += 1
    if not (MT_SaAdj tr[2] tr[3] np) do hm += 2
    if not (MT_SaAdj tr[3] tr[1] np) do hm += 4
    hm
)
fn MT_SaCapHideRev hm = ((bit.and hm 4) + (if (bit.and hm 1) != 0 then 2 else 0) + (if (bit.and hm 2) != 0 then 1 else 0))

-- Profil kenar grubu -> smoothing bit (komşu keskin kenarlar ayrı bit; yol köşesinden sonra parity ile ayrı set)
fn MT_SaSideBit g gTot par =
(
    local ix = if (mod gTot 2) == 1 and gTot > 1 and g == gTot - 1 then 2 else ((mod g 2) as integer)
    bit.shift 1 (ix + 3 * par)
)

-- Profili rp çoklu çizgisi boyunca süpürür, acc'ye ekler (köşelerde gönye, açık uçlarda kapak).
-- acc = #(köşeler, yüzler, mat ID, smoothing, tvert, tvface, gizli kenar maskesi). UV: 1 birim = 1 m.
fn MT_SaSweep acc rp closedS prof matId cAng uvU =
(
    local n = rp.count, np = prof.count
    if n < 2 or np < 3 do return 0
    local m = if closedS then n else n - 1
    local dirs = #(), ups = #(), sds = #()
    for k = 1 to m do
    (
        local dd = normalize (rp[MT_SaNext k n] - rp[k])
        local uu = [0.0, 0.0, 1.0] - dd * dd.z
        uu = if (length uu) < 1e-4 then [0.0, 1.0, 0.0] else normalize uu
        append dirs dd
        append ups uu
        append sds (cross dd uu)
    )
    local vs = acc[1], fs = acc[2], ids = acc[3], sgs = acc[4], tvs = acc[5], tfs = acc[6], hid = acc[7]
    local v0 = vs.count
    for i = 1 to n do
    (
        local a = MT_SaInSeg i n closedS, b = MT_SaOutSeg i n closedS
        local fa = if a > 0 then a else b
        local useMiter = a > 0 and b > 0 and (dot dirs[a] dirs[b]) > -0.95
        local mn = if useMiter then normalize (dirs[a] + dirs[b]) else dirs[fa]
        local den = dot dirs[fa] mn
        for j = 1 to np do
        (
            local pt = rp[i] + sds[fa] * prof[j].x + ups[fa] * prof[j].y
            if useMiter and (abs den) > 1e-4 do pt += dirs[fa] * ((dot (rp[i] - pt) mn) / den)
            append vs pt
        )
    )
    -- profilin keskin köşeleri (> 40°) kenar gruplarını ayırır
    local sharp = #()
    for j = 1 to np do
    (
        local e1 = prof[j] - prof[if j == 1 then np else j - 1]
        local e2 = prof[MT_SaNext j np] - prof[j]
        local l1 = length e1, l2 = length e2
        local c = if l1 > 1e-9 and l2 > 1e-9 then (e1.x * e2.x + e1.y * e2.y) / (l1 * l2) else 1.0
        append sharp (c < 0.766)
    )
    local eg = #(), gc = 0
    for j = 1 to np do
    (
        if j > 1 and sharp[j] do gc += 1
        append eg gc
    )
    if not sharp[1] and gc > 0 do for j = 1 to np where eg[j] == gc do eg[j] = 0
    local gTot = if sharp[1] then gc + 1 else (amax 1 gc)
    -- UV halkaları (np + 1: dikiş); kapalı yolda son halka = ilk halkanın kopyası (v = toplam)
    local per = #(0.0)
    for j = 1 to np do append per (per[j] + distance prof[j] prof[MT_SaNext j np])
    local t0 = tvs.count
    local sv = 0.0
    local nRing = if closedS then n + 1 else n
    for i = 1 to nRing do
    (
        if i > 1 do sv += distance rp[i - 1] rp[if i > n then 1 else i]
        for j = 1 to np + 1 do append tvs [per[j] * uvU, sv * uvU, 0.0]
    )
    local par = 0
    for k = 1 to m do
    (
        if k > 1 and (MT_SaTurn dirs[k - 1] dirs[k]) > cAng do par = 1 - par
        local kn = MT_SaNext k n
        local ra = v0 + (k - 1) * np, rb = v0 + (kn - 1) * np
        local ta = t0 + (k - 1) * (np + 1), tb = t0 + k * (np + 1)
        for j = 1 to np do
        (
            local jn = MT_SaNext j np
            local va = ra + j, vb = ra + jn, vc = rb + jn, vd = rb + j
            local sg = MT_SaSideBit eg[j] gTot par
            append fs [va, vd, vc]
            append tfs [ta + j, tb + j, tb + j + 1]
            append fs [vc, vb, va]
            append tfs [tb + j + 1, ta + j + 1, ta + j]
            append ids matId; append ids matId
            append sgs sg; append sgs sg
            append hid 4; append hid 4
        )
    )
    if not closedS do
    (
        local tris = MT_SaEarClip prof
        local ct = tvs.count
        for j = 1 to np do append tvs [prof[j].x * uvU, prof[j].y * uvU, 0.0]
        local rl = v0 + (n - 1) * np
        for tr in tris do
        (
            local hm = MT_SaCapHide tr np
            append fs [v0 + tr[1], v0 + tr[2], v0 + tr[3]]
            append tfs [ct + tr[1], ct + tr[2], ct + tr[3]]
            append ids matId; append sgs 0; append hid hm
            append fs [rl + tr[3], rl + tr[2], rl + tr[1]]
            append tfs [ct + tr[3], ct + tr[2], ct + tr[1]]
            append ids matId; append sgs 0; append hid (MT_SaCapHideRev hm)
        )
    )
    m
)

-- acc dizilerinden geçici mesh node (birim dönüşüm)
fn MT_SaAccNode acc =
(
    local fs = acc[2]
    local nd = mesh vertices:acc[1] faces:fs materialIDs:acc[3]
    setNumTVerts nd acc[5].count
    for i = 1 to acc[5].count do setTVert nd i acc[5][i]
    buildTVFaces nd
    for f = 1 to fs.count do
    (
        setTVFace nd f acc[6][f]
        setFaceSmoothGroup nd f acc[4][f]
        local hm = acc[7][f]
        if (bit.and hm 1) != 0 do setEdgeVis nd f 1 false
        if (bit.and hm 2) != 0 do setEdgeVis nd f 2 false
        if (bit.and hm 4) != 0 do setEdgeVis nd f 3 false
    )
    update nd
    nd
)

fn MT_SaTmpNode = (mesh vertices:#([0, 0, 0], [1, 0, 0], [0, 1, 0]) faces:#([1, 2, 3]))

-- Açık yolu baştan ts, sondan te kadar kısaltır
fn MT_SaTrim pts ts te =
(
    local s = MT_SaCum pts false
    local tot = s[s.count]
    local a = ts, b = tot - te
    if b - a < 1e-3 do return #()
    local res = #((MT_SaAt pts s false a)[1])
    for i = 1 to pts.count where s[i] > a + 1e-4 and s[i] < b - 1e-4 do append res pts[i]
    append res ((MT_SaAt pts s false b)[1])
    res
)

-- Rail katmanı (bir spline için); profil yoksa 0
fn MT_SaRail acc ly pts closedS cAng uvU detail =
(
    local hh = MT_SaLen ly "saH" 0.0, so = MT_SaLen ly "saOff" 0.0
    local ts = MT_SaLen ly "saTs" 0.0, te = MT_SaLen ly "saTe" 0.0
    local tp = pts
    if not closedS and (ts > 0 or te > 0) do tp = MT_SaTrim pts ts te
    if tp.count < 2 do return 0
    local opts = #()
    for i = 1 to tp.count do append opts (tp[i] + (MT_SaVertRight tp closedS i) * so + [0.0, 0.0, hh])
    local pk = MT_SaInt ly "saProf" 1
    local prof = #()
    if pk == 2 then prof = MT_SaProfRound ((MT_SaLen ly "saRW" 5.0) * 0.5) (amax 3 (MT_SaInt ly "saSides" 12))
    else if pk == 3 then
    (
        local sh = MT_SaNode ly "saShp"
        if sh != undefined and superClassOf sh == Shape do prof = MT_SaProfShape sh detail
    )
    else prof = MT_SaProfRect (MT_SaLen ly "saRW" 5.0) (MT_SaLen ly "saRD" 5.0)
    if prof.count < 3 do return 0
    MT_SaSweep acc opts closedS prof (amax 1 (MT_SaInt ly "saId" 1)) cAng uvU
)

fn MT_SaDefMesh shapeType w d hgt =
(
    local o = if shapeType == 2 then createInstance Cylinder radius:(w * 0.5) height:hgt sides:16 heightsegs:1 capsegs:1 mapcoords:true \
              else createInstance Box width:w length:d height:hgt mapcoords:true
    copy o.mesh
)

-- Posts şablonu: #(mesh, kaynak node (undefined = varsayılan parça, mesh yerel), yerel z aralığı, yerel z min)
fn MT_SaTemplate ly key =
(
    local nd = MT_SaNode ly key
    local mid = MT_SaInt ly "saId" 1
    local m = undefined, zr = 0.0, zmin = 0.0
    if nd != undefined and superClassOf nd == GeometryClass then
    (
        m = snapshotAsMesh nd
        local bb = nodeGetBoundingBox nd nd.transform
        zr = bb[2].z - bb[1].z
        zmin = bb[1].z
    )
    else if key == "saObj" do
    (
        nd = undefined
        zr = amax 1e-3 (MT_SaLen ly "saLen" 100.0)
        m = MT_SaDefMesh (MT_SaInt ly "saDef" 1) (amax 1e-3 (MT_SaLen ly "saPW" 5.0)) (amax 1e-3 (MT_SaLen ly "saPD" 5.0)) zr
    )
    if m == undefined then undefined
    else
    (
        if mid > 0 do for f = 1 to m.numfaces do setFaceMatID m f mid
        #(m, nd, zr, zmin)
    )
)

-- Tek parça: ptm = dik çerçeve (konum = yol noktası), rgt = sağ vektör (gönye ölçekli)
fn MT_SaPut outM tmpN resN cur t ptm rgt ly rotZ surf excl =
(
    local hh = MT_SaLen ly "saH" 0.0, so = MT_SaLen ly "saOff" 0.0
    local tgtLen = amax 1e-3 (MT_SaLen ly "saLen" 100.0)
    local drop = MT_SaOn ly "saDrop"
    local pos = ptm.row4 + rgt * so + [0.0, 0.0, hh]
    local topZ = pos.z + tgtLen
    if drop do
    (
        local hz = MT_SaHitZ [pos.x, pos.y, ptm.row4.z + 1.0] surf excl
        if hz != undefined do pos.z = hz
    )
    local sz = 1.0
    if ((MT_SaOn ly "saFit") or t[2] == undefined) and t[3] > 1e-6 do
        sz = (amax 1e-3 (if drop then topZ - pos.z else tgtLen)) / t[3]
    ptm.row4 = pos
    ptm = (rotateZMatrix rotZ) * ptm
    local ltm = (scaleMatrix [1.0, 1.0, sz]) * (transMatrix [0.0, 0.0, -t[4] * sz])
    if cur[1] != t do (tmpN.mesh = t[1]; cur[1] = t)
    tmpN.transform = (if t[2] != undefined then inverse t[2].transform else matrix3 1) * ltm * ptm
    meshop.attach outM tmpN.mesh targetNode:resN sourceNode:tmpN deleteSourceNode:false
)

-- Köşe / uç parçaları (bütün spline'ların birleştirilmiş köşeleri): köşe objesi, yoksa ana obje
fn MT_SaJointPosts outM tmpN resN tp cur ly jts surf excl =
(
    local t = if tp[3] != undefined then tp[3] else tp[1]
    if t == undefined do return 0
    local onC = MT_SaOn ly "saCorn", onE = MT_SaOn ly "saEnds"
    local mode = MT_SaInt ly "saCDir" 1
    local rotZ = MT_SaInt ly "saCRot" 0
    local cnt = 0
    for j in jts where (if j[4] then onC else onE) do
    (
        local fr = MT_SaJointFrame j mode
        MT_SaPut outM tmpN resN cur t fr[1] fr[2] ly rotZ surf excl
        cnt += 1
    )
    cnt
)

-- Posts katmanının ara parçaları (bir spline için): köşeler / uçlar arasındaki kollara, köşe ve uçlara hiç girmez.
-- placed: önceki Posts katmanlarının ara parça konumları (Fill bunların arasını doldurur).
-- tp = #(ana şablon, aksan şablonu, köşe şablonu), cur = #(tmpN'deki şablon). Yerleştirilen parça sayısını döndürür.
fn MT_SaPosts outM tmpN resN tp cur ly pts s closedS corners placed surf excl =
(
    local main = tp[1], accT = tp[2]
    if main == undefined do return 0
    local tot = s[s.count]
    local place = MT_SaInt ly "saPlace" 1
    local sp = MT_SaLen ly "saSp" 100.0
    local clr = MT_SaLen ly "saClr" 0.0
    local even = MT_SaOn ly "saEven"
    local follow = (MT_SaInt ly "saAlign" 1) == 2
    local rotZ = MT_SaInt ly "saRot" 0
    local accN = MT_SaInt ly "saAccE" 0
    local jTol = MT_DecodeLen "1cm" 1.0
    local ds = #()
    if (place == 1 or place == 2) and sp > 1e-4 do
    (
        local anc = #()
        if not closedS do (append anc 0.0; append anc tot)
        join anc corners
        if place == 2 do join anc placed
        anc = MT_SaSortU anc tot closedS
        if anc.count == 0 do (anc = #(0.0); append ds 0.0)   -- köşesiz kapalı yol: başlangıçta da ara parça
        local na = anc.count
        local spans = if closedS then na else na - 1
        for i = 1 to spans do
        (
            local a = anc[i]
            local b = if i < na then anc[i + 1] else anc[1] + tot
            local l = b - a
            if l > 1e-4 do
            (
                if even then
                (
                    local kk = amax 1 ((l / sp + 0.5) as integer)
                    for j = 1 to kk - 1 do
                    (
                        local d = a + l * j / kk
                        if d - a >= clr - 1e-5 and b - d >= clr - 1e-5 do append ds d
                    )
                )
                else
                (
                    local d = a + sp
                    while d < b - jTol do
                    (
                        if d - a >= clr - 1e-5 and b - d >= clr - 1e-5 do append ds d
                        d += sp
                    )
                )
            )
        )
    )
    ds = MT_SaSortU ds tot closedS
    join placed ds
    local cnt = 0
    for i = 1 to ds.count do
    (
        local t = if accT != undefined and accN >= 2 and (mod i accN) == 0 then accT else main
        local fr = MT_SaFrame pts s closedS ds[i] follow
        MT_SaPut outM tmpN resN cur t fr[1] fr[2] ly rotZ surf excl
        cnt += 1
    )
    cnt
)

-- Bir yol için bütün katmanlar -> #(sonuç node (geçici ad), parça sayısı) ya da undefined (boş)
fn MT_SaBuild pathNode def =
(
    local pr = MT_SaParse def
    local g = pr[1], lys = pr[2]
    local detail = amax 1 (MT_SaInt g "saDetail" 8)
    local cAng = amax 1 (MT_SaInt g "saCAng" 5)
    local proj = MT_SaOn g "saProj"
    local stepTol = MT_SaLen g "saStep" 0.0
    local surf = MT_SaNode g "saSurf"
    local uvU = 1.0 / (MT_DecodeLen "1m" 100.0)
    -- yüzey ışınında yok sayılanlar: yol, eski sonuçlar, parça kaynakları, geçici node'lar
    local excl = #(pathNode)
    join excl (MT_Linked "MT_ArraySrc" pathNode.inode.handle)
    for ly in lys do
        for k in #("saObj", "saAcc", "saCObj", "saShp") do
        (
            local nd = MT_SaNode ly k
            if nd != undefined do append excl nd
        )
    local tmpN = MT_SaTmpNode(), resN = MT_SaTmpNode()
    resN.transform = transMatrix pathNode.pos
    append excl tmpN
    append excl resN
    local tpls = #()
    for ly in lys do
        append tpls (if (MT_SaStr ly "t" "") == "post" then #(MT_SaTemplate ly "saObj", MT_SaTemplate ly "saAcc", MT_SaTemplate ly "saCObj") else undefined)
    local cp = copy pathNode
    convertToSplineShape cp
    local outM = TriMesh()
    local railAcc = #(#(), #(), #(), #(), #(), #(), #())
    local cur = #(undefined)
    local nParts = 0
    local jts = #()   -- bütün spline'ların köşe / uç noktaları (yakın olanlar birleşik)
    local jTol = MT_DecodeLen "1cm" 1.0
    for si = 1 to (numSplines cp) do
    (
        local sp = MT_SaSplinePts cp si detail
        local pts = sp[1], knot = sp[2], closedS = sp[3]
        if proj and pts.count >= 2 do
        (
            local pj = MT_SaProject pts closedS surf excl stepTol
            pts = pj[1]
            knot = pj[2]
        )
        if pts.count >= 2 do
        (
            local s = MT_SaCum pts closedS
            local corners = MT_SaCorners pts knot closedS s cAng
            for j in (MT_SaJoints pts knot closedS cAng) do MT_SaMergeJoint jts j jTol cAng
            local placed = #()
            for li = 1 to lys.count where (MT_SaOn lys[li] "saOn") do
            (
                if (MT_SaStr lys[li] "t" "") == "rail" then MT_SaRail railAcc lys[li] pts closedS cAng uvU detail
                else if tpls[li] != undefined do
                    nParts += MT_SaPosts outM tmpN resN tpls[li] cur lys[li] pts s closedS corners placed surf excl
            )
        )
    )
    delete cp
    for li = 1 to lys.count where (MT_SaOn lys[li] "saOn") and tpls[li] != undefined do
        nParts += MT_SaJointPosts outM tmpN resN tpls[li] cur lys[li] jts surf excl
    if railAcc[2].count > 0 do
    (
        local rn = MT_SaAccNode railAcc
        meshop.attach outM rn.mesh targetNode:resN sourceNode:rn deleteSourceNode:false
        delete rn
    )
    delete tmpN
    if outM.numfaces == 0 then (delete resN; undefined)
    else
    (
        resN.mesh = outM
        #(resN, nParts)
    )
)

fn MT_SaResults h = (for o in objects where (getUserProp o "MT_ArraySrc") == h collect o)
fn MT_SaIsPath o = (o != undefined and isValidNode o and superClassOf o == Shape)
fn MT_SaDefStr = (if MT_UIAlive() then (try (MT_UI.SaDef()) catch "") else "")

-- Yolun sonucunu (yeniden) üretir. Eski sonuç Editable Mesh (modifier'sız) ise yerinde güncellenir; değilse yenisi
-- adını, materyalini, rengini ve layer'ını alır. Dönüş #(sonuç, parça sayısı) ya da undefined
fn MT_SaRun pathNode def =
(
    local b = MT_SaBuild pathNode def
    local old = MT_SaResults pathNode.inode.handle
    if b == undefined then (delete old; undefined)
    else
    (
        local nn = b[1]
        local r = undefined
        if old.count > 0 and classOf old[1] == Editable_mesh and old[1].modifiers.count == 0 then
        (
            r = old[1]
            r.transform = nn.transform
            r.mesh = nn.mesh
            delete nn
            for k = 2 to old.count do delete old[k]
        )
        else
        (
            r = nn
            if old.count > 0 then
            (
                r.name = old[1].name
                r.wirecolor = old[1].wirecolor
                r.material = old[1].material
                try (old[1].layer.addNode r) catch()
            )
            else
            (
                r.name = uniqueName (pathNode.name + "_Array")
                r.wirecolor = color 150 160 175
            )
            delete old
        )
        setUserProp r "MT_ArraySrc" pathNode.inode.handle
        setUserProp r "MT_ArrayDef" def
        update r
        #(r, b[2])
    )
)

-- Hedef yollar: seçili spline'lar; seçili sonuç -> kendi yolu
fn MT_SaTargets =
(
    local res = #()
    for o in selection do
    (
        local h = getUserProp o "MT_ArraySrc"
        local pn = if h != undefined then maxOps.getNodeByHandle h else o
        if MT_SaIsPath pn do appendIfUnique res pn
    )
    res
)

-- Elle düzenlenmiş sonuç (Edit Poly'ye çevrilmiş / modifier eklenmiş): Live ve yol izleme ona hiç dokunmaz
fn MT_SaEdited r = (classOf r != Editable_mesh or r.modifiers.count > 0)
fn MT_SaHasEdited p = (local e = false; for r in (MT_SaResults p.inode.handle) where MT_SaEdited r do e = true; e)

fn MT_SaGenerate =
(
    local def = MT_SaDefStr()
    local tg = MT_SaTargets()
    if MT_LiveRun do tg = for p in tg where (MT_SaResults p.inode.handle).count > 0 and not (MT_SaHasEdited p) collect p
    -- Generate düğmesi: düzenlenmiş sonuç varsa sor (yenisi düzenlemelerin yerini alır)
    if not MT_LiveRun and def != "" do
    (
        local ed = for p in tg where MT_SaHasEdited p collect p
        if ed.count > 0 and not (queryBox ("Spline Array\n\n" + ed.count as string + \
            " array(s) were edited (converted / modifiers added).\nGenerating replaces them and your edits are lost.\n\n" + \
            "Yes = regenerate   ·   No = skip the edited ones\n(Tip: Release Selected keeps an edited array for good.)") \
            title:"MaxTools") do tg = for p in tg where not (MT_SaHasEdited p) collect p
        if tg.count == 0 and ed.count > 0 do return (MaxTools_Status "Spline Array  ·  Skipped: the selected arrays were edited." type:#info)
    )
    if def == "" then MaxTools_Status "Spline Array  ·  Panel not available." type:#warn
    else if tg.count == 0 and MT_LiveRun then MaxTools_Status "Spline Array  ·  Live update: select a generated array (or its path)." type:#info
    else if tg.count == 0 then MaxTools_Status "Spline Array  ·  Select a spline (the path) first." type:#warn
    else if (filterString def "~").count < 2 then MaxTools_Status "Spline Array  ·  Add a layer first (or press Railing Preset)." type:#warn
    else
    (
        MaxTools_Status (if MT_LiveRun then "Spline Array  ·  Live update..." else "Spline Array  ·  Generating...") type:#busy
        local made = #(), nParts = 0
        undo "Spline Array" on
        (
            for p in tg do
            (
                local r = MT_SaRun p def
                if r != undefined do (append made r[1]; nParts += r[2])
            )
            if made.count > 0 and not MT_LiveRun do select made
        )
        MT_SaWatch()
        redrawViews()
        if made.count == 0 then MaxTools_Status "Spline Array  ·  Nothing was generated: check the layers (a Shape profile must be picked)." type:#warn
        else MaxTools_Status ("Spline Array  ·  " + made.count as string + " array(s), " + nParts as string + " part(s) placed.") type:#ok
    )
)

-- ----- Yol düzenlenince güncelle (Live açıkken; panel fare bırakılınca "saMovedLive" gönderir) -----
fn MT_SaPathChanged obj =
(
    if isValidNode obj and MT_UIAlive() do
    (
        appendIfUnique MT_SaDirty obj
        try (MT_UI.SaPathMoved()) catch()
    )
)

fn MT_SaWatch =
(
    deleteAllChangeHandlers id:#MTSaPaths
    local ps = #()
    for o in objects do
    (
        local h = getUserProp o "MT_ArraySrc"
        local pn = if h != undefined then maxOps.getNodeByHandle h else undefined
        if MT_SaIsPath pn do appendIfUnique ps pn
    )
    if ps.count > 0 do
    (
        when geometry ps changes id:#MTSaPaths handleAt:#redrawViews obj do MT_SaPathChanged obj
        when transform ps changes id:#MTSaPaths handleAt:#redrawViews obj do MT_SaPathChanged obj
    )
)

-- Düzenlenen yolların sonuçları KENDİ kayıtlı tanımlarıyla (panelden değil) yerinde yeniden üretilir
fn MT_SaRegenMoved =
(
    local ps = MT_SaDirty
    MT_SaDirty = #()
    local n = 0
    undo off
    (
        for p in ps where isValidNode p and not (MT_SaHasEdited p) do
        (
            local rs = MT_SaResults p.inode.handle
            local def = if rs.count > 0 then getUserProp rs[1] "MT_ArrayDef" else undefined
            if def != undefined do (MT_SaRun p (def as string); n += 1)
        )
    )
    if n > 0 do
    (
        redrawViews()
        MaxTools_Status ("Spline Array  ·  " + n as string + " array(s) updated to the edited path.") type:#ok
    )
)

-- Seçili sonucun ayarlarını panele yükler
fn MT_SaLoad =
(
    local src = undefined
    for o in selection where src == undefined and (getUserProp o "MT_ArrayDef") != undefined do src = o
    if src == undefined then MaxTools_Status "Spline Array  ·  Select an array made with Spline Array." type:#warn
    else if MT_UIAlive() do
    (
        local n = MT_UI.SaApply ((getUserProp src "MT_ArrayDef") as string)
        MaxTools_Status ("Spline Array  ·  Loaded " + n as string + " layer(s) from " + src.name + ". Changes now update it (Live).") type:#ok
    )
)

fn MT_SaRelease =
(
    local n = 0
    undo "Release Spline Array" on
        for o in selection where (getUserProp o "MT_ArraySrc") != undefined do
        (
            deleteUserProp o "MT_ArraySrc"
            n += 1
        )
    MT_SaWatch()
    if n == 0 then MaxTools_Status "Spline Array  ·  Select generated arrays to release." type:#warn
    else MaxTools_Status ("Spline Array  ·  " + n as string + " array(s) released: normal objects now, the path no longer changes them.") type:#ok
)

fn MT_SaGeoFilter o = (superClassOf o == GeometryClass)
fn MT_SaShpFilter o = (superClassOf o == Shape)

-- Viewport'tan obje seç: saObj / saAcc (parça), saShp (profil), saSurf (yüzey)
fn MT_SaPick key =
(
    local isShp = key == "saShp"
    local msg = if isShp then "Pick a profile shape (right-click to cancel)" else "Pick an object (right-click to cancel)"
    MaxTools_Status ("Spline Array  ·  " + msg) type:#busy
    local o = if isShp then pickObject message:msg filter:MT_SaShpFilter else pickObject message:msg filter:MT_SaGeoFilter
    if isValidNode o and MT_UIAlive() then
    (
        MT_UI.SaSetObj key (o.inode.handle as string) o.name
        MaxTools_Status ("Spline Array  ·  Picked " + o.name + ".") type:#ok
    )
    else MaxTools_Status "Spline Array  ·  Pick cancelled." type:#info
)

-- =========================================
-- ARAYÜZ KÖPRÜSÜ (C#)
-- Arayüz MaxToolsUI.cs içinde, C# olarak çalışır. MAXScript tarafında .NET olay işleyicisi yoktur;
-- C# butonları MT_UIAction "<id>" komutunu çalıştırır, değerler GetInt / GetText ile okunur.
-- =========================================
fn MT_Num nm = (if MT_UIAlive() then MT_UI.GetInt nm else 0)
fn MT_State nm = (if MT_UIAlive() then MT_UI.GetInt nm else 1)
fn MT_Flag nm = (MT_UIAlive() and (MT_UI.GetInt nm) == 1)
fn MT_Text nm = (if MT_UIAlive() then MT_UI.GetText nm else "")

-- =========================================
-- MACROS (8. sayfa): 3ds Max'in Macro Recorder'ı ile kayıt / oynatma
-- Record: Macro Recorder bölmesine işaret satırı yazılır, kaydedici açılır (action 0 "40471", aç/kapa).
-- Stop: kaydedici kapanır, bölmenin metni (Scintilla, C# SciText) işaretten sonrası okunur ve temizlenir:
--   kayıt başında seçili objeler -> MT_McTarget / (MT_McSel i), kayıtta oluşan objeler -> (MT_McNew k) (handle sırasıyla).
-- Böylece "select $Object003" gibi satırlar başka objede oynatılırken de doğru objeyi bulur.
-- Kaydedicinin açık olup olmadığı Max'ten okunamıyor (isChecked çalışmıyor): hiçbir şey yakalanmazsa kullanıcı uyarılır.
-- Makrolar <plugcfg>\MaxTools_Macros\<ad>.ms; "Make Button" -> macroScript (kategori "MaxTools Macros").
-- =========================================
global MT_McState      -- kayıt sürüyorsa #(işaret, başlangıç max handle, başta seçili adlar)
global MT_McTarget, MT_McTargets, MT_McH0

fn MT_McByHandle a b = a.inode.handle - b.inode.handle

fn MT_McDir =
(
    local d = getDir #plugcfg + "\\MaxTools_Macros\\"
    makeDir d all:true
    d
)

fn MT_McMaxHandle =
(
    local mh = 0
    for o in objects do mh = amax mh o.inode.handle
    mh
)

-- İşareti içeren bölmede işaretten sonraki metin; bölme yoksa undefined. Arama C#'ta ve yalnızca bu Max'in pencerelerinde
-- (eskiden masaüstündeki tüm pencerelerin metni soruluyordu: render alan başka bir Max cevap veremeyince kilitlenip kapandı).
fn MT_McTextAfter mk = (if MT_UI.SciHas mk then MT_UI.SciAfter mk else undefined)

fn MT_McRecord =
(
    if MT_McState != undefined then MaxTools_Status "Macros  ·  Already recording: press Stop first." type:#warn
    else
    (
        local mk = "-- MT_MACRO_" + (timeStamp()) as string + "_" + (random 1000 9999) as string
        MT_DiagWrite ("----- Macros Record  ·  " + localTime + "  panes: " + (MT_UI.SciCount()) as string)
        format "%\n" mk to:macroRecorder
        MT_DiagWrite "  marker written"
        -- Bölme bulunamazsa Listener'ı bir kez açmak gerekir (Macro Recorder bölmesi onun içinde)
        if (MT_McTextAfter mk) == undefined do
        (
            try (actionMan.executeAction 0 "40472") catch()
            format "%\n" mk to:macroRecorder
        )
        if (MT_McTextAfter mk) == undefined then
            MaxTools_Status "Macros  ·  Macro Recorder not found: open Scripting > MAXScript Listener once, then Record again." type:#error
        else
        (
            MT_DiagWrite "  marker found, switching the Macro Recorder on"
            actionMan.executeAction 0 "40471"
            MT_DiagWrite "  Macro Recorder switched"
            MT_McState = #(mk, MT_McMaxHandle(), (for o in selection collect o.name))
            MT_UI.MacroSetRecording true
            MaxTools_Status "Macros  ·  Recording: do your steps in 3ds Max, then press Stop." type:#busy
        )
    )
)

-- "$Ad" / "$'Ad boşluklu'" referanslarını değiştirir (nameMap: #(#(ad, yenisi), ...)); yalnız "$" (seçim) dokunulmaz
fn MT_McRewriteLine ln nameMap =
(
    local res = "", i = 1, n = ln.count
    local idch = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
    while i <= n do
    (
        local ch = ln[i]
        if ch == "$" and i < n then
        (
            local nm = "", j = i + 1
            if ln[j] == "'" then
            (
                j += 1
                while j <= n and ln[j] != "'" do (nm += ln[j]; j += 1)
                j += 1
            )
            else
                while j <= n and (findString idch ln[j]) != undefined do (nm += ln[j]; j += 1)
            local rep = undefined
            for m in nameMap where rep == undefined and (stricmp m[1] nm) == 0 do rep = m[2]
            if rep != undefined and nm != "" then (res += rep; i = j)
            else (res += ch; i += 1)
        )
        else (res += ch; i += 1)
    )
    res
)

-- Ham kaydı oynatılabilir koda çevirir
fn MT_McClean txt h0 selNames =
(
    local news = for o in objects where o.inode.handle > h0 collect o
    qsort news MT_McByHandle
    local nameMap = #()
    for i = 1 to selNames.count do
        append nameMap #(selNames[i], (if selNames.count == 1 then "MT_McTarget" else "(MT_McSel " + i as string + ")"))
    for k = 1 to news.count do append nameMap #(news[k].name, "(MT_McNew " + k as string + ")")
    local out = #()
    for raw in (filterString txt "\n") do
    (
        local ln = trimRight (trimLeft raw "\r") "\r"
        local t = trimLeft ln
        local skip = t == "" or (matchPattern t pattern:"-- MT_MACRO_*") or (findString t "\"40471\"") != undefined or \
                     (findString t "\"40472\"") != undefined or (matchPattern t pattern:"MT_UIAction \"mc*")
        if not skip do append out (MT_McRewriteLine ln nameMap)
    )
    out
)

fn MT_McStop =
(
    if MT_McState == undefined then MaxTools_Status "Macros  ·  Not recording." type:#warn
    else
    (
        MT_DiagWrite ("----- Macros Stop  ·  " + localTime)
        actionMan.executeAction 0 "40471"
        local st = MT_McState
        MT_McState = undefined
        MT_UI.MacroSetRecording false
        local txt = MT_McTextAfter st[1]
        MT_DiagWrite ("  read: " + (if txt == undefined then "marker not found" else (txt.count as string + " chars")))
        local lines = if txt == undefined then #() else MT_McClean txt st[2] st[3]
        if lines.count == 0 then
            MaxTools_Status ("Macros  ·  Nothing was recorded. If the Macro Recorder was already on, Record switched it off " + \
                "(and Stop back on): turn it off in Scripting > Macro Recorder, then Record again.") type:#warn
        else
        (
            local code = "-- MaxTools macro. MT_McTarget = the object it runs on, (MT_McNew 1) = first object it creates.\n"
            for l in lines do code += l + "\n"
            MT_UI.MacroSetCode code
            MaxTools_Status ("Macros  ·  Recorded " + lines.count as string + " step(s). Check them, give a name and press Save Macro.") type:#ok
        )
    )
)

fn MT_McSel i = (if MT_McTargets != undefined and i <= MT_McTargets.count then MT_McTargets[i] else undefined)

-- Makro bu çalıştırmada oluşturduğu k. obje (handle sırası)
fn MT_McNew k =
(
    local ns = for o in objects where o.inode.handle > MT_McH0 collect o
    qsort ns MT_McByHandle
    if k <= ns.count then ns[k] else undefined
)

-- Kodu çalıştırır: each = seçili her objede ayrı ayrı (her biri için seçilir, MT_McTarget = o)
fn MT_McRun code each lbl =
(
    local targets = selection as array
    local needMod = (findString code "modPanel") != undefined or (findString code "SubObject") != undefined or \
                    (findString code "subobjectLevel") != undefined or (findString code "EditablePoly") != undefined
    local runs = if each and targets.count > 0 then (for t in targets collect #(t)) else #(targets)
    local done = 0, err = undefined
    undo "MaxTools Macro" on
    (
        for r in runs while err == undefined do
        (
            MT_McTargets = r
            MT_McTarget = if r.count > 0 then r[1] else undefined
            MT_McH0 = MT_McMaxHandle()
            if r.count > 0 then select r else clearSelection()
            if needMod and r.count > 0 do try (max modify mode) catch()
            try (execute code; done += 1)
            catch (err = getCurrentException())
            try (subobjectLevel = 0) catch()
        )
    )
    redrawViews()
    if err != undefined then
        MaxTools_Status ("Macros  ·  '" + lbl + "' stopped on object " + (done + 1) as string + ": " + err) type:#error
    else MaxTools_Status ("Macros  ·  '" + lbl + "' done" + (if runs.count > 1 then " on " + done as string + " objects." else ".")) type:#ok
)

fn MT_McSafeName s =
(
    local r = ""
    for i = 1 to s.count do r += (if (findString "\\/:*?\"<>|" s[i]) != undefined then "_" else s[i])
    trimLeft (trimRight r)
)

fn MT_McRefresh sel:"" =
(
    if MT_UIAlive() do
    (
        local fs = getFiles (MT_McDir() + "*.ms")
        sort fs
        local s = ""
        for f in fs do s += (if s == "" then "" else "|") + (getFilenameFile f)
        MT_UI.MacroSetList s sel
    )
)

fn MT_McReadFile f = (dotNetClass "System.IO.File").ReadAllText f

fn MT_McSave =
(
    local nm = MT_McSafeName (MT_Text "mcName")
    local code = MT_Text "mcCode"
    if nm == "" then MaxTools_Status "Macros  ·  Give the macro a name." type:#warn
    else if (trimLeft (trimRight code)) == "" then MaxTools_Status "Macros  ·  Nothing to save: record some steps first." type:#warn
    else
    (
        local f = MT_McDir() + nm + ".ms"
        if not (doesFileExist f) or (queryBox ("Replace the macro '" + nm + "'?") title:"MaxTools") do
        (
            (dotNetClass "System.IO.File").WriteAllText f code (dotNetObject "System.Text.UTF8Encoding" true)
            MT_McRefresh sel:nm
            MaxTools_Status ("Macros  ·  Saved '" + nm + "'.") type:#ok
        )
    )
)

fn MT_McSelFile =
(
    local nm = MT_UI.MacroSelected()
    if nm == "" then undefined else (MT_McDir() + nm + ".ms")
)

fn MT_McPlayFile f each =
(
    if f == undefined or not (doesFileExist f) then MaxTools_Status "Macros  ·  Select a macro in the list." type:#warn
    else MT_McRun (MT_McReadFile f) each (getFilenameFile f)
)

fn MT_McEdit =
(
    local f = MT_McSelFile()
    if f == undefined then MaxTools_Status "Macros  ·  Select a macro in the list." type:#warn
    else
    (
        MT_UI.MacroSetCode (MT_McReadFile f)
        MT_UI.MacroSetName (getFilenameFile f)
        MaxTools_Status ("Macros  ·  '" + (getFilenameFile f) + "' loaded into Recorded Steps: edit, then Save Macro.") type:#ok
    )
)

fn MT_McDelete =
(
    local f = MT_McSelFile()
    if f == undefined then MaxTools_Status "Macros  ·  Select a macro in the list." type:#warn
    else if queryBox ("Delete the macro '" + (getFilenameFile f) + "'?") title:"MaxTools" do
    (
        deleteFile f
        MT_McRefresh()
        MaxTools_Status ("Macros  ·  Deleted '" + (getFilenameFile f) + "'.") type:#ok
    )
)

-- 3ds Max action (macroScript) olarak kaydeder; dosyayı oynatır (makro sonra düzenlenirse buton da güncel kalır)
fn MT_McMakeButton =
(
    local f = MT_McSelFile()
    if f == undefined then MaxTools_Status "Macros  ·  Select a macro in the list." type:#warn
    else
    (
        local nm = getFilenameFile f
        local id = "MTM_"
        for i = 1 to nm.count do id += (if (findString "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789" nm[i]) != undefined then nm[i] else "_")
        local q = substituteString nm "\"" "'"
        local openId = "MaxTools" + "_Open"   -- panelin açılış action'ı (MaxTools_Install.ms tanımlar)
        local src = "macroScript " + id + " category:\"MaxTools Macros\" buttonText:\"" + q + "\" tooltip:\"MaxTools macro: " + q + "\"\n(\n" + \
                    "    if MT_McPlayFile == undefined do macros.run \"MaxTools\" \"" + openId + "\"\n" + \
                    "    if MT_McPlayFile != undefined do MT_McPlayFile @\"" + f + "\" true\n)\n"
        try
        (
            execute src
            MaxTools_Status ("Macros  ·  Button '" + nm + "' created: Customize > Customize User Interface > category 'MaxTools Macros'.") type:#ok
        )
        catch (MaxTools_Status ("Macros  ·  Could not create the button: " + (getCurrentException())) type:#error)
    )
)

-- ================= Unreal FBX Export =================
-- Objeyi (pivotuna dokunmadan) pivotu 0,0,0'a gelecek şekilde taşır, FBX alır, eski yerine koyar.

fn MT_UExIsCol n =
(
    local u = toUpper n.name
    (matchPattern u pattern:"UCX_*") or (matchPattern u pattern:"UBX_*") or (matchPattern u pattern:"USP_*") or (matchPattern u pattern:"UCP_*")
)

fn MT_UExSafeName s =
(
    local r = ""
    for i = 1 to s.count do r += (if (findString "\\/:*?\"<>|" s[i]) != undefined then "_" else s[i])
    r
)

-- a, küme içindeki bir düğümün altında mı (ebeveyn zinciri)
fn MT_UExUnder n nodes =
(
    local p = n.parent, found = false
    while p != undefined and not found do (found = (findItem nodes p) > 0; p = p.parent)
    found
)

-- c, adı UCX_<ad> / UCX_<ad>_NN olan collision mu
fn MT_UExColNameOf c upName =
(
    local rest = substring (toUpper c.name) 5 -1
    rest == upName or (matchPattern rest pattern:(upName + "_*"))
)

fn MT_UExAddCols n nodes res =
(
    for c in (MT_Linked "MT_ColSrc" n.handle) where (findItem res c) == 0 and (findItem nodes c) == 0 do append res c
    local upName = toUpper n.name
    for c in objects where (MT_UExIsCol c) and (findItem res c) == 0 and (findItem nodes c) == 0 and (MT_UExColNameOf c upName) do append res c
)

-- Düğümlere ait collision objeleri (MT_ColSrc bağı ya da UCX_<ad>_ adı)
fn MT_UExCollisions nodes =
(
    local res = #()
    for n in nodes where not (MT_UExIsCol n) do MT_UExAddCols n nodes res
    res
)

fn MT_UExUnitOf t mains = join #(t) (for n in mains where n != t and (MT_UExUnder n #(t)) collect n)

fn MT_UExCenter nodes =
(
    local bmin = [1e9, 1e9, 1e9], bmax = [-1e9, -1e9, -1e9]
    for n in nodes do
    (
        bmin.x = amin bmin.x n.min.x; bmin.y = amin bmin.y n.min.y; bmin.z = amin bmin.z n.min.z
        bmax.x = amax bmax.x n.max.x; bmax.y = amax bmax.y n.max.y; bmax.z = amax bmax.z n.max.z
    )
    [(bmin.x + bmax.x) / 2.0, (bmin.y + bmax.y) / 2.0, bmin.z]
)

fn MT_UExBrowse =
(
    local cur = MT_Text "uexDir"
    local d = getSavePath caption:"Unreal FBX export folder" initialDir:(if cur != "" then cur else maxFilePath)
    if d != undefined do
    (
        MT_UI.SetText "uexDir" d
        setINISetting (MT_Ini()) "UnrealExport" "Folder" d
    )
)

-- Bir FBX: nodes'u offs kadar taşı, dışa aktar, geri koy. Başarılıysa true.
fn MT_UExExportOne nodes offs fpath =
(
    local tops = for n in nodes where not (MT_UExUnder n nodes) collect n
    local saved = for n in tops collect n.transform
    local ok = false
    with undo off with animate off
    (
        for n in tops do (local t = n.transform; t.row4 += offs; n.transform = t)
        try
        (
            clearSelection()
            select nodes
            ok = exportFile fpath #noPrompt selectedOnly:true using:FBXEXP
        )
        catch (MT_DiagWrite ("UnrealExport: " + (getCurrentException())))
        -- ne olursa olsun eski yerine
        for i = tops.count to 1 by -1 do if isValidNode tops[i] do tops[i].transform = saved[i]
    )
    ok == true
)

-- fileName boşsa obje adları; doluysa tek dosyada o ad, obje başına Ad_1, Ad_2...
fn MT_UnrealExport oneFile withCol dir fileName:"" =
(
    fileName = trimRight (trimLeft fileName) " "
    if matchPattern fileName pattern:"*.fbx" do fileName = substring fileName 1 (fileName.count - 4)
    fileName = MT_UExSafeName fileName
    local selNodes = selection as array
    if selNodes.count == 0 then (MaxTools_Status "Unreal Export  ·  Select the objects to export." type:#warn; return false)

    -- Seçili collision objesi → kaynağı dışa aktarılır (collision zaten onunla gider)
    local mains = for n in selNodes where not (MT_UExIsCol n) collect n
    for n in selNodes where (MT_UExIsCol n) do
    (
        local h = getUserProp n "MT_ColSrc"
        local src = if h != undefined then maxOps.getNodeByHandle h else undefined
        if src != undefined and (findItem mains src) == 0 then append mains src
        else if src == undefined and not withCol do append mains n
    )
    if mains.count == 0 then (MaxTools_Status "Unreal Export  ·  Nothing to export." type:#warn; return false)

    -- Klasör: panel > sahnenin klasörü > sor
    dir = trimRight (trimLeft dir) "\\/ "
    if dir == "" do dir = trimRight maxFilePath "\\"
    if dir == "" do
    (
        local d = getSavePath caption:"Unreal FBX export folder"
        if d == undefined then (MaxTools_Status "Unreal Export  ·  Cancelled." type:#warn; return false)
        dir = d
        MT_UI.SetText "uexDir" d
    )
    if not (doesFileExist dir) do makeDir dir all:true
    if not (doesFileExist dir) then (MaxTools_Status ("Unreal Export  ·  Folder not found: " + dir) type:#error; return false)
    setINISetting (MT_Ini()) "UnrealExport" "Folder" dir

    -- Birimler: üst düğüm + seçili alt düğümleri (gruplar, hiyerarşi bütün kalır)
    local tops = for n in mains where not (MT_UExUnder n mains) collect n
    local units = for t in tops collect (MT_UExUnitOf t mains)
    if withCol do for u in units do join u (MT_UExCollisions u)

    -- FBX ayarları (Unreal için) — kullanıcının ayarları sonra geri yüklenir
    pluginManager.loadClass FBXEXP
    local fbxSet = #(#("Animation", false), #("Cameras", false), #("Lights", false), #("SmoothingGroups", true), \
                     #("TangentSpaceExport", true), #("Triangulate", false), #("EmbedTextures", false), \
                     #("PreserveInstances", false), #("SelectionSetExport", false), #("UpAxis", "Z"))
    local fbxOld = #()
    for p in fbxSet do
    (
        try (append fbxOld #(p[1], FBXExporterGetParam p[1])) catch()
        try (FBXExporterSetParam p[1] p[2]) catch()
    )

    local done = #(), failed = #()
    with redraw off
    (
        if oneFile then
        (
            local allN = #()
            for u in units do join allN u
            -- tek birim: pivotu merkeze; çok birim: seçimin taban-ortası merkeze
            local org = if units.count == 1 then units[1][1].pos else MT_UExCenter allN
            local f = dir + "\\" + (if fileName != "" then fileName else MT_UExSafeName tops[1].name) + ".fbx"
            if MT_UExExportOne allN (-org) f then append done f else append failed tops[1].name
        )
        else
        (
            for i = 1 to units.count do
            (
                if MT_UIAlive() do MT_UI.SetProgress (100.0 * (i - 1) / units.count)
                local f = dir + "\\" + (if fileName != "" then (if units.count == 1 then fileName else fileName + "_" + i as string) else MT_UExSafeName tops[i].name) + ".fbx"
                if MT_UExExportOne units[i] (-tops[i].pos) f then append done f else append failed tops[i].name
            )
        )
    )
    if MT_UIAlive() do MT_UI.SetProgress 100.0

    for p in fbxOld do try (FBXExporterSetParam p[1] p[2]) catch()

    clearSelection()
    select (for n in selNodes where isValidNode n collect n)
    completeRedraw()

    if failed.count > 0 then
    (
        local s = ""
        for i = 1 to failed.count do s += (if i > 1 then ", " else "") + failed[i]
        MaxTools_Status ("Unreal Export  ·  " + done.count as string + " exported, failed: " + s) type:#error
    )
    else if done.count == 1 then
        MaxTools_Status ("Unreal Export  ·  Exported " + done[1]) type:#ok
    else
        MaxTools_Status ("Unreal Export  ·  " + done.count as string + " FBX files exported to " + dir) type:#ok
    true
)


fn MT_Action id =
(
    case id of
    (
        "detach":    MT_Detach()
        "copy":      MT_Copy()
        "paste":     MT_Paste()
        "splAttach": MT_SplineAttach()
        "splDetach": MT_SplineDetach()
        "qch":       MT_QuadChamfer (MT_Text "chfAmt") (MT_Num "chfAng")
        "cins":      MT_CleanInset false (MT_Text "insAmt")
        "cinsFix":   MT_CleanInset true ""
        "group":     MT_Group()
        "ungroup":   MT_Ungroup()
        "grpOpen":   MT_GroupOpen false
        "grpOpenR":  MT_GroupOpen true
        "grpClose":  MT_GroupClose()
        "grpAttach": MT_GroupAttach()
        "grpDetach": MT_GroupDetach()
        "attach":    MT_Attach()
        "ref":       MT_Ref()
        "drop":      MT_DropToGround (MT_State "dropMode")
        "rxReset":   MT_ResetXForms (MT_State "rxScope") (MT_Flag "rxGroups") (MT_Flag "rxCollapse")
        "uvwApply":  MT_ApplyUVWMap (MT_State "uvwType") (if (MT_State "uvwSize") == 4 then (MT_Num "uvwCustom") else (#(100, 200, 300))[MT_State "uvwSize"])
        "pvSet":     MT_SetPivots (MT_State "pvXY") (MT_State "pvZ") (MT_Flag "pvGroups") false ((MT_State "pvSpace") == 1)
        "pvWorld":   MT_SetPivots (MT_State "pvXY") (MT_State "pvZ") (MT_Flag "pvGroups") true false
        "instSrc":   MT_InstPickSource()
        "instMake":  MT_MakeInstances (MT_Flag "instMat")
        "instSel":   MT_SelectInstances()
        "tlRelease": MT_TlRelease()
        "saGen":     MT_SaGenerate()
        "saLoad":    MT_SaLoad()
        "saRelease": MT_SaRelease()
        "saMoved":   MT_SaRegenMoved()
        "saPickObj": MT_SaPick "saObj"
        "saPickAcc": MT_SaPick "saAcc"
        "saPickCObj": MT_SaPick "saCObj"
        "saPickShp": MT_SaPick "saShp"
        "saPickSurf": MT_SaPick "saSurf"
        "mcRec":     MT_McRecord()
        "mcStop":    MT_McStop()
        "mcSave":    MT_McSave()
        "mcTest":    MT_McRun (MT_Text "mcCode") (MT_Flag "mcEach") "Recorded Steps"
        "mcPlay":    MT_McPlayFile (MT_McSelFile()) (MT_Flag "mcEach")
        "mcEdit":    MT_McEdit()
        "mcDel":     MT_McDelete()
        "mcBtn":     MT_McMakeButton()
        "tlLoad":    MT_TlLoad()
        "tlGen":     MT_TileGenerate #((MT_State "tlPat"), (MT_Text "tlLen"), (MT_Text "tlWid"), (MT_Text "tlGrout"), (MT_Text "tlBevel"), \
                                      (MT_Text "tlHeight"), (MT_Text "tlOffU"), (MT_Text "tlOffV"), (MT_Num "tlBrick"), (MT_Num "tlMinLen"), \
                                      (MT_Num "tlRot"), (MT_Num "tlHVar"), (MT_Num "tlIDs"), (MT_Num "tlSeed"), (MT_Flag "tlRandUV"), \
                                      (MT_Flag "tlPoly"), (MT_Flag "tlHide"), (MT_Flag "tlFlip"), (MT_Num "tlBrickMax"), \
                                      (MT_Num "tlMinW"), (MT_Text "tlRotJit"), (MT_Text "tlTilt"), (MT_Flag "tlUVFlip"), \
                                      (MT_Num "tlScale"), (MT_State "tlUV"))
        "mtxGen":    MT_MtxGenerate #((MT_MtxFilesOf 0), (MT_MtxFilesOf 1), (MT_MtxFilesOf 2), (MT_MtxFilesOf 3), \
                                     (MT_Num "mtxDAmt"), (MT_MtxNum (MT_Text "mtxRLvl") 1.0), (MT_MtxNum (MT_Text "mtxIor") 1.52), \
                                     (MT_Num "mtxRAmt"), (MT_MtxNum (MT_Text "mtxGloss") 0.8), (MT_Num "mtxGAmt"), (MT_Flag "mtxGInv"), \
                                     (MT_State "mtxBType"), (MT_MtxNum (MT_Text "mtxBStr") 1.0), (MT_Flag "mtxBFlip"), \
                                     (MT_State "mtxMode"), (MT_Num "mtxSeed"), (MT_MtxNum (MT_Text "mtxTile") 1.0), \
                                     (MT_Text "mtxName"), (MT_Flag "mtxView"), ((MT_State "mtxRot") - 1) * 90, \
                                     (MT_Flag "mtxGGen"), (MT_Flag "mtxBGen"))
        "mtidRand":  MT_RandomMatIDs (MT_State "mtidMode") (MT_Num "mtidMax")
        "wcRand":    MT_RandomWirecolor (MT_State "wcScope") (MT_Flag "wcGroup")
        "uvAll":     MT_UVRandomAll()
        "uvSel":     MT_UVRandomSel()
        "seamAdd":   MT_UV_SeamAdd()
        "seamDel":   MT_UV_SeamRemove()
        "seamClear": MT_UV_SeamClear()
        "selHard":    MT_UV_SelectHardEdges (MT_State "uvAutoMode") (MT_Num "uvAngle")
        "autoUnwrap": MT_UV_AutoUnwrap (MT_State "uvAutoMode") (MT_Num "uvAngle")
        "peel":      MT_UV_Peel()
        "straight":  MT_UV_Straighten (MT_State "uvDir") (MT_Flag "uvRect")
        "rzSend":    MT_RzSend (MT_Num "rzCh")
        "lmMake":    MT_LightmapUV (MT_Num "lmCh") (#(64, 128, 256, 512))[MT_State "lmRes"] (MT_Num "lmPad")
        "rzGet":     MT_RzGet()
        "rzPath":    MT_RzSetExe()
        "uvFlat":    MT_UVFlat (MT_Num "uvfCh") (MT_Flag "uvfReal") (MT_Flag "uvfMorph")
        "pack":      MT_UV_PackMax (#(512, 1024, 2048, 4096))[MT_State "uvTex"] (MT_Num "uvPad") (MT_State "uvRotMode") (MT_Flag "uvEq")
        "nameFix":   MT_NameAddFix (MT_Text "nmPre") (MT_Text "nmSuf")
        "nameRen":   MT_NameRename (MT_Text "nmBase") (MT_Num "nmStart") (MT_Num "nmPad")
        "nameRep":   MT_NameReplace (MT_Text "nmFind") (MT_Text "nmRepl")
        "nameClean": MT_NameClean()
        "lod":
        (
            local pcts = for i = 1 to 4 collect MT_Num ("lodP" + i as string)
            local border = (#(2, 1, 0))[MT_State "lodBorder"]
            local opts = #(border, MT_Flag "lodUV", MT_Flag "lodNorm", MT_Flag "lodMat", MT_Flag "lodColl")
            MT_LOD (MT_Num "lodCount") pcts opts (MT_Flag "lodL0") (MT_Flag "lodOff")
        )
        "col": MT_Collision (MT_State "colType") (MT_Num "colDetail") (MT_Num "colGrid") (MT_Flag "colMerge")
        "uexBrowse": MT_UExBrowse()
        "uex":       MT_UnrealExport ((MT_State "uexMode") == 2) (MT_Flag "uexCol") (MT_Text "uexDir") fileName:(MT_Text "uexName")
        "cblAdd":      MT_CableAddPoints()
        "cblRemove":   MT_CableRemove()
        "cblRefresh":  MT_CableRefreshUI()
        "cblRoute":    MT_CableRefreshUI()
        "cblRouteNew": MT_CableNewRoute()
        "cblRouteDel": MT_CableDeleteRoute()
        "cblSel":      MT_CableSelect()
        "cblZoom":     MT_CableZoom()
        "cblOrder":    MT_CableApplyOrder()
        "cblSet":      MT_CableSet (MT_UI.CableArg 0) (MT_UI.CableArg 1)
        "cblClear":    MT_CableClear #(MT_UI.CableArg 0)
        "cblReset":    MT_CableClear MT_CablePtKeys
        "cblDefaults": MT_CableResetDefaults()
        "cblGen":      MT_CableGenerate()
        "cblMoved":    MT_CableRegenMoved()
    )
)

-- C# butonları bunu çağırır
fn MT_UIAction id =
(
    -- "<id>Live": Live update açıkken değer değişince C# gönderir; aynı eylem, ama soru sormadan
    MT_LiveRun = id.count > 4 and (substring id (id.count - 3) 4) == "Live"
    if MT_LiveRun do id = substring id 1 (id.count - 4)
    -- Makro kaydı sürerken MaxTools butonları da kayda girer (panel değerleri oynatma anında okunur)
    if MT_McState != undefined and not MT_LiveRun and (substring id 1 2) != "mc" do
        try (format "MT_UIAction \"%\"\n" id to:macroRecorder) catch()
    try (MT_Action id)
    catch
    (
        local ex = getCurrentException()
        format "MaxTools error [%]: %\n" id ex
        try (format "MaxTools stack:\n%\n" (getCurrentExceptionStackTrace())) catch()
        MaxTools_Status ("Error: " + ex + "  (details: Listener / F11)") type:#error
    )
    MT_LiveRun = false
    OK
)

-- C# pencere kapanırken bunu çağırır: konum ve sayfayı kaydet
fn MT_UIClosed =
(
    try
    (
        setINISetting (MT_Ini()) "Window" "X" (MT_UI.LastX as string)
        setINISetting (MT_Ini()) "Window" "Y" (MT_UI.LastY as string)
        setINISetting (MT_Ini()) "Window" "Page" (MT_UI.Page as string)
        setINISetting (MT_Ini()) "Window" "W" (MT_UI.LastW as string)
        setINISetting (MT_Ini()) "Window" "H" (MT_UI.LastH as string)
    )
    catch()
    -- Yedek köprü kullanıldıysa tek olay işleyicisini kaldır
    try (dotNet.removeAllEventHandlers MT_UI) catch()
    enableAccelerators = true
    OK
)

-- Yedek köprü: ManagedServices bulunamazsa C# bu tek olay üzerinden komut gönderir
fn MT_OnUIEvent s e =
(
    local cmd = try (s.PendingCmd) catch ""
    if cmd != undefined and cmd != "" do execute cmd
)

-- MaxToolsUI.cs'i derler (önbellekli; dosya değişince yeniden derler).
-- Önce Max'in MaxForm sınıfıyla (klavye/odak davranışı için) dener, olmazsa standart Form ile.
fn MT_GetUIAsm =
(
    local src = MT_ScriptDir + "MaxToolsUI.cs"
    if not (doesFileExist src) then
    (
        MT_DiagWrite ("UI source missing: " + src)
        undefined
    )
    else
    (
        local stamp = getFileModDate src
        if MT_UIAsm != undefined and MT_UIAsmStamp == stamp then MT_UIAsm
        else
        (
            local code = (dotNetClass "System.IO.File").ReadAllText src
            local maxCC = (getDir #maxroot) + "MaxCustomControls.dll"
            local asm = undefined
            for attempt = 1 to 2 while asm == undefined do
            (
                local useMaxForm = (attempt == 1)
                if not (useMaxForm and not (doesFileExist maxCC)) do
                (
                    local refs = #("System.dll", "System.Drawing.dll", "System.Windows.Forms.dll")
                    if useMaxForm do append refs maxCC
                    asm = MT_CompileCS code (if useMaxForm then "MAXFORM" else "") refs "UI"
                )
            )
            if asm != undefined do
            (
                MT_UIAsm = asm
                MT_UIAsmStamp = stamp
            )
            asm
        )
    )
)

-- Güncelleme bittikten sonra C# bunu çağırır: yeni MaxTools.ms'yi yükler (eski paneli kendisi kapatır)
fn MT_ReloadAfterUpdate =
(
    local f = MT_ScriptDir + "MaxTools.ms"
    if doesFileExist f do fileIn f
    OK
)

-- Max kapanmadan hemen önce: pencereyi kapat ve .NET referanslarını bırak
fn MT_Shutdown =
(
    try (if MT_UIAlive() do MT_UI.Close()) catch()
    MT_UI = undefined
    MT_PackerObj = undefined
)

fn MT_Build =
(
    local asm = MT_GetUIAsm()
    if asm == undefined then
        messageBox "MaxTools: the interface could not be compiled.\nDetails: MaxTools_diag.txt (next to MaxTools.ms)" title:"MaxTools"
    else
    (
        MT_UI = asm.CreateInstance "MTForm"
        local ini = MT_Ini()
        local px = (getINISetting ini "Window" "X") as integer
        local py = (getINISetting ini "Window" "Y") as integer
        if px == undefined do px = -99999
        if py == undefined do py = -99999
        local startPage = (getINISetting ini "Window" "Page") as integer
        if startPage == undefined do startPage = 1

        MT_UI.Build MT_Version startPage
        MT_UI.SetText "uexDir" (getINISetting ini "UnrealExport" "Folder")
        -- Son pencere boyutu (yoksa varsayılan kalır)
        local pw = (getINISetting ini "Window" "W") as integer
        local ph = (getINISetting ini "Window" "H") as integer
        if pw != undefined and ph != undefined do MT_UI.SetStartSize pw ph

        -- MAXScript köprüsü: ManagedServices'i yükle; bulunamazsa tek olaylık yedek yola geç
        try (dotNet.loadAssembly ((getDir #maxroot) + "ManagedServices.dll")) catch()
        MT_UI.SetMaxRoot (getDir #maxroot)
        if not (MT_UI.BridgeOK()) do
        (
            MT_DiagWrite ("UI bridge not found, using event fallback. Info: " + MT_UI.BridgeInfo())
            format "MaxTools: using event fallback for the UI bridge.\n"
            dotNet.addEventHandler MT_UI "UIEvent" MT_OnUIEvent
        )

        local hwnd = try (windows.getMAXHWND()) catch 0
        MT_UI.ShowWith hwnd px py
        MT_CableRefreshUI()
        MT_InstShowSource()
        MT_McRefresh()
        MT_SaWatch()

        -- Online güncelleme: açılışta arka planda sessiz kontrol (MaxTools.ini > [Update] AutoCheck=false ile kapatılır)
        MT_UI.ConfigureUpdates MT_UpdateBase MT_ScriptDir MT_BuildNum
        if (getINISetting ini "Update" "AutoCheck") != "false" do MT_UI.CheckForUpdates true
    )
)

-- Max kapanırken temizlik yap (tekrar çalıştırmada çift kayıt olmasın diye önce kaldır)
callbacks.removeScripts id:#MaxToolsShutdown
callbacks.addScript #preSystemShutdown "MT_Shutdown()" id:#MaxToolsShutdown
-- Sahne değişince kablo listesini yenile (panel kapalıysa bir şey yapmaz)
callbacks.removeScripts id:#MaxToolsCable
callbacks.addScript #filePostOpen "MT_CableRefreshUI()" id:#MaxToolsCable
callbacks.addScript #systemPostReset "MT_CableRefreshUI()" id:#MaxToolsCable
callbacks.addScript #systemPostNew "MT_CableRefreshUI()" id:#MaxToolsCable
-- Spline Array: açılan sahnedeki yolları izle (yol düzenlenince sonuç güncellensin)
callbacks.removeScripts id:#MaxToolsSa
callbacks.addScript #filePostOpen "MT_SaWatch()" id:#MaxToolsSa

MT_Build()
