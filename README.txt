MAX TOOLS  v4.8
Fast modeling, UV and game-ready tools for Autodesk 3ds Max 2024+
===================================================================

INSTALLATION
------------
1. Put this "Max Tools" folder somewhere permanent (for example D:\Tools\Max Tools).
   The installer links 3ds Max to THIS folder, so do not move or delete it afterwards.
2. Start 3ds Max.
3. Drag "MaxTools_Install.ms" into a viewport (or Scripting > Run Script...).
4. Done. You will get:
   - a "MaxTools" menu in the main menu bar,
   - a MaxTools side bar docked to the left of the viewport,
   - a "MaxTools" action (category "MaxTools") you can put on any toolbar or hotkey.

Add the icon to a toolbar:
   Customize > Customize User Interface > Toolbars > Category: MaxTools
   Drag "MaxTools" onto any toolbar.

Hotkey:
   Customize > Hotkey Editor > search "MaxTools".

UPGRADING FROM AN OLDER VERSION (v3.8 or earlier, one time only)
-----------------------------------------------------------------
Versions before 3.9 cannot update themselves, so this one upgrade is manual:
1. Get the new files: https://github.com/ktycnpkcn/Max-Tools
   -> green "Code" button -> "Download ZIP", then extract it.
2. Close the MaxTools panel in 3ds Max (3ds Max itself can stay open).
3. Copy ALL extracted files into your EXISTING MaxTools folder
   (the one you installed from) and choose "Replace the files in the destination".
4. Reopen MaxTools from the menu / toolbar / side bar.
   The header should show "v3.9  ·  build 26". No reinstall is needed.
5. Restart 3ds Max once so the side bar also loads the new version.
From now on updates arrive automatically.

If you would rather use a NEW folder: put the extracted files there, run
MaxTools_Install.ms from the new folder (it re-links 3ds Max to it), then
delete the old folder.

UPDATING
--------
MaxTools updates itself: when the panel opens it checks GitHub
(https://github.com/ktycnpkcn/Max-Tools) for a newer version and asks before
installing it. You can also click the update button (circular arrows) in the
panel header. Previous files are kept in "_update_backup".
To turn off the automatic check: <plugcfg>\MaxTools.ini -> [Update] AutoCheck=false

Manual update: replace the files in this folder with the new versions. No reinstall is needed:
   - MaxTools.ms           -> picked up the next time the panel is opened
   - MaxToolsUI.cs         -> recompiled automatically the next time the panel is opened
   - MaxToolsPacker.cs     -> recompiled automatically on the next Pack
   - MaxTools_SideBar.ms   -> picked up the next time 3ds Max starts

UNINSTALL
---------
1. Drag "MaxTools_Uninstall.ms" into a viewport (or Scripting > Run Script...).
   It removes the panel, the side bar, the startup script, the menu, the toolbar action,
   the icons and the MaxTools settings.
2. Restart 3ds Max.
3. Remove the MaxTools button from your toolbars / hotkeys if you added it, then delete
   the MaxTools folder.

Manual way: delete <3ds Max user scripts>\Startup\MaxTools_Startup.ms and restart 3ds Max.

FILES
-----
MaxTools.ms            Main tool (tools + MAXScript bridge)
MaxToolsUI.cs          The panel interface (compiled inside 3ds Max)
MaxToolsPacker.cs      Shape-based UV packer core (compiled inside 3ds Max)
MaxTools_Rizom.py      RizomUV bridge (runs in 3ds Max's Python)
MaxTools_SideBar.ms    Left side bar with the MaxTools button
MaxTools_Install.ms    Installer (run once)
MaxTools_Uninstall.ms  Uninstaller
icons\                 Toolbar and side bar icons

FEATURES
--------
General
   Number fields          Drag the small arrows up / down to change a value (Shift = 10x faster),
                          click the upper / lower half for +1 / -1.
   Live update            Tiles, Cables, UVW Map, LOD and Collision update the existing result while
                          you change settings (Tiles and Cables: on by default). Moving a cable
                          point regenerates its route when you release the mouse.

Modeling  (sections; jump to a section from the left menu)
 Split & Merge
   Attach / Detach        Detach elements into objects, attach + center pivot,
                          detach / attach splines
 Edges
   Quad Chamfer           Flat chamfer: in Edge mode only the selected edges, in Object mode all sharp
                          edges (above Min angle) of the selected Editable Poly objects. Top / bottom edges are chamfered first, then
                          the vertical ones, so every corner is a single quad instead of a triangle.
 Group
   Group                  Group (new group is selected), Ungroup, Open, Open Recursively, Close,
                          Attach / Detach (same as the 3ds Max Group menu)
 Instances
   Make Instances         Pick a source, then turn selected objects or lights into instances of it
                          (modifiers included, transforms kept); Select Instances
 Transform
   Pivot                  Move the pivot to any side / corner / center of the object (3x3 top view +
                          height), local or world axes, groups as a whole or every object inside;
                          Pivot to World 0
   Reset XForm            Selection or whole scene, also objects inside groups; fixes mirrored
                          normals, makes instances unique, keeps other modifiers
   Drop to Ground         Puts objects or whole groups on Z=0 or on the surface below
 UV
   UVW Map                Box / Planar / Cylinder / Sphere with preset sizes (100/200/300/custom);
                          updates an existing UVW Map on top instead of stacking a new one
   UV Shifter             Randomly offsets UVs per element to break texture tiling
 Material & Color
   Random Material ID     Random IDs per element or per object (use with Multi/Sub-Object)
   Random Wirecolor       Selection or whole scene, same color inside a group
 Scene
   Cross-Scene Copy/Paste Move objects between 3ds Max sessions
   Reference Image        Textured plane with the image's aspect ratio

UV  (works on an Unwrap UVW modifier)
   Seams                  Mark / remove / clear seams, unwrap from seams
   Hard Edge              Select hard edges (from smoothing groups or by angle),
                          or auto-unwrap from them
   Pack                   Shape-based packer: islands fill gaps, fixed pixel padding,
                          rotation None / 90 / Free, optional texel density equalizing
   Straighten             Align shells, rectangularize strip shells
   RizomUV Bridge         Send to RizomUV in one click, Get brings the UVs back onto the same objects
                          (RizomUV 2022.2 or newer; edit only UVs there). Map channel picks which UVs go.
   Lightmap UV            Copies channel 1 islands to channel 2 and packs them into 0..1 without overlaps
                          (texel density equalized, padding in lightmap pixels). Channel 1 is not touched.
   UV to Flat Mesh        Creates a flat copy of the model laid out by its UVs (real-world size) with a
                          Morpher: 0% flat, 100% original shape. Model details on the flat mesh, add
                          Skin Wrap (control object: the flat mesh), then set the Morpher to 100%.

Naming
   Prefix / Suffix, Rename + Number, Find / Replace, Clean Names

LOD & Collision
   Auto LOD               ProOptimizer based, preserves borders / UVs / material IDs
   Collision Generator    Convex, Parts (for walls with openings), Box, Sphere
                          Unreal naming: UCX_ / UBX_ / USP_

Cables
   Route points           "Add Points" places green dummies (CablePoint_R1_01 ...) by clicking
                          in a viewport; reorder them in the list. Several routes per scene.
   Generate Cables        Cable bundles or flat tapes along the route: sag, stiffness, tangle,
                          twist, spread, ground / air. Every shape setting can be overridden
                          per point (select points in the list). Cables lie on the ground,
                          hang between raised points and ride over their own crossings.

Tiles
   Generate Tiles         Parquet / tiles on planes, floors, walls (any angle) and closed splines.
                          One object with several flat sides (e.g. a whole bathroom) is split
                          into its flat surfaces automatically; openings are left out.
                          Patterns: Grid, Brick, Planks, Herringbone, Basket weave.
                          Length / width / scale, grout, bevel (cut edges stay straight), height,
                          row offset, min length / width, rotation, offset, flip side,
                          per-tile height / rotation / tilt variation, random material IDs,
                          random UV offset / flip. Select the result and generate again to update.
                          Select polygons (Polygon mode) to tile only those walls / floors: each
                          selection becomes its own result, other walls of the object stay as they are.
                          A new result keeps the material, name and layer of the one it replaces.
                          Release Selected: the tiles become normal objects that Tiles never changes.
                          Load from Selected: puts the settings of the selected tiles back into the
                          panel, so changes update only those tiles.
                          UV "Fit per tile" (default): every board gets the whole texture (UV 0..1,
                          cut boards show their part) - for one-board textures and MultiTexture.
                          "Real size": one texture repeat = tile length, for continuous textures.

MultiTexture  (needs Corona Renderer)
   Texture maps           Drop images (or a folder) on Diffuse, Reflection, Glossiness and Bump,
                          or click to browse. Several images in a channel = random variations.
                          Drop a whole texture set on "Texture Set": files are sorted by name
                          (albedo / basecolor, specular, gloss / roughness, normal / height);
                          roughness maps are inverted, DirectX normal maps get "Flip green".
   Generate Material      CoronaLegacyMtl with reflection level, IOR, glossiness, bump strength and
                          map amount %, UV tiling and texture rotation (0 / 90 / 180 / 270; normal
                          maps are corrected so lighting stays right), assigned to the selected objects.
                          Variations are random per element, material ID or object and stay matched
                          across channels (Diffuse 2 always comes with Gloss 2 and Normal 2).
                          No gloss / bump map: "From diffuse" builds them from a black & white Color
                          Correction of the diffuse. Every Generate makes a new material; fine-tune it
                          in the Material Editor.

Macros
   Record / Stop          Records your steps with 3ds Max's Macro Recorder (modifiers and their values,
                          move / rotate / scale, Editable Poly operations, MaxTools buttons...).
                          Objects that were selected and objects created while recording are
                          replayed on the current selection, so a macro works on other objects too.
                          Note: polygon selections are recorded by number, so they repeat correctly
                          only on objects with the same topology.
   My Macros              Save, edit, delete and Play (optionally on each selected object, one undo).
                          Make Button: a 3ds Max action in category "MaxTools Macros" for toolbars,
                          quad menus or hotkeys (Customize > Customize User Interface).

Spline Array  (railings, fences, anything repeated along a spline)
   Layers                 Rail: a profile swept along the path (Rect, Round or your own Shape), mitred
                          corners, height / side offset / trim. Posts: your own object (or a box /
                          cylinder) every N cm between the corners, or filling between the posts above
                          (balusters); an accent object can replace every Nth part.
   Corners & ends         A separate corner object (e.g. a thick corner post) only on corners and,
                          if wanted, open ends. Corner parts always stand upright and face the
                          incoming run, the bisector or the world axis, with their own rotation.
                          Corner angle (default 5°) decides what is a corner; split splines that
                          meet (closer than 1cm) get a single corner part.
   Railing Preset         Posts + balusters + top rail + bottom rail in one click.
   Stairs and slopes      The path can be 3D (rails follow the slope, posts stay upright). Project path
                          onto surface drops a flat path onto stairs / ramps; Step smoothing turns the
                          steps into the line over the step noses. Drop to surface puts each baluster
                          on its step while its top stays under the handrail.
   Result                 <path>_Array, one mesh with a material ID per layer. Live update (off by
                          default) rebuilds it when settings change or the path is edited.
                          Load from Selected / Release. An array you converted (Edit Poly) or added
                          modifiers to is never touched by Live; Generate asks before replacing it.

TROUBLESHOOTING
---------------
- Open the MAXScript Listener (F11) to see error details.
- If packing says "falling back to box packer", the C# packer could not compile;
  details are written to MaxTools_diag.txt in this folder.
- Settings (window position, last page) are stored in <plugcfg>\MaxTools.ini.
