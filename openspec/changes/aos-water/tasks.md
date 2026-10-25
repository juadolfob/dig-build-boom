Verification tags: **[lune]** automated Lune tests · **[rust]** cargo tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest.

## 1. Shared rules

- [x] 1.1 `Shared.Movement`: wading by height above the floor with water friction; remove swimming, floating, diving and climbing out of the water; new golden value **[lune]**
- [x] 1.2 `Shared.World`: removed blocks always become air; no water level or water surface **[lune]**
- [x] 1.3 `Shared.Mesher`: the uncovered floor top is drawn flat in the water colour **[lune]**
- [x] 1.4 Retire the swimming snapshot flag, swimming pose and underwater fog **[check]**

## 2. Tools and maps

- [x] 2.1 Importer: AoS water layer → floor, 128-block-tall maps, no water depth option **[rust]**
- [x] 2.2 Testbed: ground at 3 m, lake open down to the sea, quay 4 m above the water; summary regenerated **[rust]**
- [x] 2.3 `bigmap`: lakes at the sea, roads and bridges 2 m above it; overview shows the bare floor as water **[rust]**
- [x] 2.4 Re-import Mesa from its `.vxl` **[rust]**

## 3. Specs and docs

- [x] 3.1 `add-swimming-and-ledge-grab` reduced to the ledge grab (`add-ledge-grab`); decision log and the BetterSpades comparison updated **[check]**

## 4. Playtest

- [ ] 4.1 Studio: walk into the testbed lake and Mesa's river (slower, can jump), dig down to the sea on land, ledge grab onto the quay from the water **[studio]**
