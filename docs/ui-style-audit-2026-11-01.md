# CrossAmp funkcióablakok — megjelenési audit, 2026-11-01

Vizsgált alkalmazáskód: `feature/karaoke-k1`, `e1c5d02`. Joe a korábbi Windows
K1-build első próbáját sikeresnek jelezte; ez nem a legújabb LRCLIB-felület teljes
tulajdonosi elfogadása. Mobilon még nem történt próba, a telefon nincs csatlakoztatva.

Ez az eredeti, döntés-előkészítő leltár. Joe később a teljes felsorolt javítási
kört jóváhagyta Windowsra és Androidra, a karaoke mellé PR34-ben. Az alábbi
eltérések az auditkori állapotot rögzítik; az elkészült javítások és ellenőrzésük
a [megvalósítási jegyzőkönyvben](ui-style-validation-2026-11-01.md) találhatók.

## Viszonyítási alap és bizonyíték

- A főablak, EQ és playlist egyedi rajzolt/skines felülete a referencia. Az alap
  CrossAmp grafit/jelzöld arculatot használ; importált WSZ-nél a skin saját grafikája
  és palettája érvényesül. A most futó korábbi Windows-build főablakának megjelenése
  Computer Use foreground-képen is ellenőrizve; a karaoke kezelő és színpad jelenléte
  az élő ablakfában is látszott. Személyes tartalmú képernyőkép nem került a repóba.
- A teljes alábbi besorolás a tényleges útvonalak és widgetek forrásvizsgálatán
  alapul. Nem állít teljes vizuális vagy fizikai Android-elfogadást minden sorra.
- A közös [CrossAmpTheme](../lib/ui/crossamp_theme.dart) már biztosít sötét
  grafit/jelzöld Material palettát. Ez önmagában nem egységes ablakkeret,
  címsáv-, gomb-, mező-, lista- és tipográfiai rendszer.
- A [ClassicAuxiliaryPanel](../lib/ui/skin/classic_auxiliary_panel.dart) már létező
  skines keret: PLEDIT-elemek, címsáv, bezárás, húzás és méretezőfogó. A desktop
  vizualizáció/beállítások/napló használja, az újabb alábbi oldalak nem.

## Biztosan eltérő aktív felületcsaládok

Mind a kilenc sor közös Windows/Android alkalmazásfelület. A Material widget
használata önmagában nem hiba; az eltérést a referencia keretének, vezérlőstílusának
és aktívskin-átvételének hiánya adja.

| ID | Felület | Megállapított eltérés | Forráspont |
|---|---|---|---|
| 1 | Karaoke kezelő | Saját Scaffold/AppBar, szokásos fejléc és műveleti gombok; a klasszikus keretet kifejezetten megkerüli. | [karaoke_page.dart](../lib/ui/karaoke/karaoke_page.dart), [main_window.dart](../lib/ui/main_window.dart) `_auxiliary()` |
| 2 | LRCLIB kereső és előnézet | Material Dialog, normál keresőmező, kártyák és FilledButton/OutlinedButton; közös színek mellett külön formai világ. | [lrclib_search_dialog.dart](../lib/ui/karaoke/lrclib_search_dialog.dart) |
| 3 | Rádióközpont | Scaffold/AppBar, saját fülsáv, kereső és állomássorok; nincs skines ablakváz. | [radio_center.dart](../lib/ui/radio_center.dart) `RadioCenterPage` |
| 4 | Médiatár | Scaffold/AppBar, nagyobb Material fejléc, menük és listák; nem a playlist közös megjelenítési rendszere. Ide tartozik az előadó/album/kedvenc/duplikátum és mentett lista nézet is. | [media_library_page.dart](../lib/ui/media_library_page.dart) |
| 5 | Queue · search and jump | Standard kereső és ListTile sorok, AppBar és visszanyíl; eltér a skines playlist soraitól és eszközeitől. | [queue_tools_page.dart](../lib/ui/queue_tools_page.dart) |
| 6 | Rendszervezérlés | Scaffold/AppBar, rádiógombos kimenetlista, időzítőgombok és kapcsolók; a globális palettát használja, saját klasszikus panelstílus nélkül. | [system_controls_page.dart](../lib/ui/system_controls_page.dart) |
| 7 | Eszközkapcsolat | Scaffold/AppBar, mezők, gombok, jogosultságlisták és állapotblokkok; nincs egységes skines fejléc/keret. | [device_link_page.dart](../lib/ui/device_link_page.dart) |
| 8 | Médiatár/gyűjtemény párbeszédei | Smart playlist-szerkesztő, címke/borító-szerkesztő, előzménylista, újrahivatkozás, értékelés, playlistnév és célplaylist-választó: több AlertDialog/SimpleDialog, közös saját dialogváz nélkül. | [collection_dialogs.dart](../lib/ui/collection_dialogs.dart), [media_library_page.dart](../lib/ui/media_library_page.dart) `_name()`, `_addToPlaylist()` |
| 9 | Névjegy, adatvédelem és licencek | Saját logó és közös színek már vannak, de öt Scaffold/AppBar-alapú oldal és Windows alatt Flutter LicensePage is más keretet/tipográfiai hierarchiát használ. | [about_page.dart](../lib/ui/about_page.dart) |

A 3–7. és 9. sor desktopon jellemzően a főablakban megnyitott ideiglenes oldal,
nem külön natív modulablak: `_controlsRoute()` / `_pushRoute()` és
`PlayerSession.withReadableDialog()` útvonalon fut. A host ideiglenesen 560×360-ra
vált és a végén visszaállítja a geometriát. A vizuális egységesítés önmagában nem
jogosít külön ablakkezelési/navigációs áttervezésre.

## Részben egységes vagy célhoz kötött felületek

| Felület | Mi egységes már? | Mit érdemes dönteni/javítani? |
|---|---|---|
| Vizualizáció, vizualizáció-beállítások és rendszernapló, desktop | Meglévő ClassicAuxiliaryPanel, skinpaletta, mozgatás/méretezőfogó. | A default keret és belső tartalom régebbi fix színeket használ (`#292938`, `#080b08`, `#00e600`, `#b5b5bc`), a főablak mai CrossAmpTheme palettájától eltérően. Közös alapkomponens-hangolás, nem teljes újraírás. |
| Vizualizáció-beállítások / napló Androidon; mobilos Player menu | Olvasható mobiloldalak, részben már közös színek és külön érintési méretek. | Standard Scaffold/AppBar host; a közös mobil fejlécet és vezérlőstílust érdemes átvenni, a 48px körüli érintési célok és szövegnagyítás megőrzésével. |
| Média megnyitása, hozzáadás módja, streambevitel, hiba-részletek; EQ preset segéddialógusok | Több desktop dialógus már kompakt, kézzel méretezett; a mobil változatok olvashatóbb standard dialogok. | Részleges/vegyes rendszer. A közös dialog- és mező/gombstílusba illeszthetők, a jelenlegi választási működéssel. |
| Karaoke színpad ablakos nézete | Nagy kontrasztú, jól olvasható megjelenítő. | Az ablak címsávja/kerete egységesíthető. A teljes képernyős fekete színpad és nagy dalszöveg célszerűen külön megjelenítési mód marad. |
| Teljes képernyős vizualizáció | A tartalom tölti ki a megjelenítőt. | Nem indokolt állandó klasszikus keretet rárajzolni a teljes képernyős látványra. |
| Windows fájlválasztó / Android dokumentum- és rendszer-kimenetválasztó | Operációs rendszer felülete. | Nem CrossAmp-designhiba; a meghívó alkalmazásoldal és gomb stílusa egységesíthető. |

Kiegészítő források: [auxiliary_content.dart](../lib/ui/auxiliary_content.dart),
[classic_auxiliary_panel.dart](../lib/ui/skin/classic_auxiliary_panel.dart),
[main_window.dart](../lib/ui/main_window.dart),
[skin_panels.dart](../lib/ui/skin/skin_panels.dart),
[mobile_player_menu.dart](../lib/ui/mobile/mobile_player_menu.dart).
`VisualizationDialog`, `MobilePhoneProofDetails` és `MobileSkinFocusPage` forrásában csak a
definíció található, aktív alkalmazásbeli hívási hely nem; ezeket nem számoltam
plusz elérhető hibás funkcióablaknak.

## Javaslat a közös döntéshez

Az ajánlott javítási kör: **az 1–9. sor, a meglévő közös panel default palettája,
valamint a felsorolt aktív kísérődialógusok és mobil fejlécek**. Ez teljesebb
egységesítést ad, mint önmagában a globális Material téma színeinek hangolása.

A javasolt közös szerződés:

1. Desktopon a főablak/playlist formanyelvéhez illő, aktívskint is átvevő keret,
   címsáv és bezárás/visszatérés. Ahol már támogatott, a mozgatás és méretezés
   jelenlegi működése maradjon elérhető.
2. Egységes gomb-, mező-, lista-, kijelölés-, fókusz-, hibajelzés- és távolságrendszer;
   a hosszabb adatlisták és szövegek maradjanak olvashatók.
3. CrossAmp defaultnál a jelenlegi grafit/jelzöld tokenek; importált WSZ-nél a
   skin grafikája/palettája. Az eredeti skinfájlokhoz nem kell hozzányúlni.
4. Androidon ugyanez a vizuális rokonság érintésbarát méretekkel, működő Vissza
   navigációval és nagyított szöveggel; a főablak apró pixelméreteit nem kell
   hosszú űrlapokra átmásolni.
5. Az előadói teljes képernyős felületek tartalmi megjelenése és az operációs
   rendszer saját választói a fenti célhoz kötött kivételek.

Az audit önmagában nem módosította az alkalmazást. A későbbi teljes javítási kör
Joe kifejezett jóváhagyásával készült el; a merge továbbra is nála marad.
