# Egységes funkciófelületek — Windows és Android

A későbbi tulajdonosi visszajelzés alapján a Windows-funkcióoldalak külön
csatolható komponensekké váltak, a stage leválasztható, Androidon új nézetmódok
és Továbbiak menü készült. Az alábbi első kör dátumozott eredményeit a
[komponens- és elrendezési folytatás](components-and-karaoke-layout-2026-11-01.md)
egészíti ki; a v9 telefonteszt és a későbbi build külön bizonyíték.

Joe a [teljes auditlistát](ui-style-audit-2026-11-01.md) jóváhagyta a karaoke
mellé, PR34-ben. Referencia a főablak és playlist: grafit/jelzöld alapfelület,
importált WSZ esetén az eredeti grafika és playlistpaletta. A merge Joe-nál marad.

## Megvalósítás

| Felületcsalád | Változás |
|---|---|
| Karaoke kezelő és ablakos színpad | Közös keret, címsáv, bezárás; meglévő desktop húzás/méretezés. Fullscreen váltáskor a dalszövegnézet állapota megmarad. |
| LRCLIB keresés/előnézet | Közös dialóguskeret, mezők, találati és előnézeti panelek, gombok. A keresés/elfogadás adatútja változatlan. |
| Rádió | Közös oldal és vezérlők; a fülsáv nagyított mobilos szöveggel is elfér. |
| Médiatár | Közös oldal, lista/kijelölés, menük és név/célplaylist párbeszédek. |
| Queue keresés/ugrás | Közös keret, kereső, sorok és kijelölés. |
| Rendszervezérlés | Közös keret, kimenetválasztó, időzítő- és állapotvezérlők. |
| Eszközkapcsolat | Közös keret és űrlap; hálózatválasztó javítva nagy szövegnél. |
| Gyűjtemény párbeszédek | Közös szerkesztő/előzmény/értékelés/újrahivatkozás keret. Újrahivatkozásnál a bevezető és lista is görgethető. |
| Névjegy/adatvédelem/licencek | Közös oldalak; a teljes csomagolt licencanyag Windows alatt is ebben a keretben nyílik meg. |

A meglévő vizualizáció/beállítások/napló desktop keret alapértelmezett színei,
az Android-fejlécek és Player menu, továbbá a médiaforrás-, stream-, hiba- és
EQ-preset párbeszédek is a közös rendszerhez igazodnak. A meglévő útvonalak és
natív ablakgeometria-visszaállítás maradtak. Nincs új függőség vagy audio owner.

Közös implementáció: [feature_chrome.dart](../lib/ui/feature_chrome.dart),
[crossamp_theme.dart](../lib/ui/crossamp_theme.dart),
[classic_auxiliary_panel.dart](../lib/ui/skin/classic_auxiliary_panel.dart).
A scope a Navigator fölött van, ezért a felugró dialógusok is megkapják az aktív
skint. A témák skin/platform szerint gyorsítótárazottak; a pozíciófrissítések
nem építenek új ThemeData-t. Androidon a gombok és fejléc érintési céljai legalább
48 logikai pixelesek, a tartalom követi a rendszer szövegnagyítását.

Szándékos kivétel a fekete, kontrasztos karaoke fullscreen/színpadtartalom,
a fullscreen vizualizáció és az operációs rendszer választói. A definícióként
létező, aktív hívó nélküli három régi oldal nem került átírásra.

## Ellenőrzés és bizonyítékhatár

A célzott tesztek default/importált palettát, skinváltást, 1×/2× klasszikus keretet,
gomb/bezárás/méretezés működést, navigációt, teljes licencanyag-elérést és
320 px / 2× mobilos szöveget ellenőriznek. A LRCLIB-nél billentyűzet melletti
360 px / 2× nézet, keresés/preview/save/replace/cancel is szerepel. A kis PC-s
streamdialógus tesztje valódi görgetés után kattint, és ellenőrzi az ablak
visszaállítását és a forrástípus megőrzését.

Az aktív `flutter analyze --no-pub lib test tool` tiszta, a teljes szekvenciális
Flutter-csomag **772 teszttel zöld**. A 4 rendereset 24 PNG-t generált valós
oldalakról/dialógusról, default és szintetikus importált skinnel; nincs layoutkivétel.
A helyi Segoe UI/Consolas/MaterialIcons betöltéssel készült mintaképek szemrevételezve.
Ez hoston renderelt logikai mobilnézet, nem fizikai Android-képernyőfelvétel.
Az opt-in reprodukció a Windows rendszerfontokat olvassa, nem csomagolja őket.

A friss némított Windows AOT stage-próba valós dekódolt PCM-mel átment:
import nem indít lejátszást, offline korrekció-visszatöltés, Pause/Seek/Stop,
monitorválasztás, 1920×1080 fullscreen belépés/kilépés és 1000×620 ablak-visszaállítás.
A rövid, kb. 10 másodperces mintában 18 mért cue, 100% lefedettség, 0 ismétlés
és 47,960 ms konzervatív forrás/frame p95 szerepel. Ez rövid regressziós próba,
nem új 20 perces időzítési vagy fizikai hang/kijelző elfogadás.

A friss Windows AOT LRCLIB-próba is zöld: valódi child-engine IPC → owner HTTPS
keresés → előnézet → helyi elfogadás → pontos offline repository lookup,
lejátszásindítás nélkül. A preview és mentés az egyetlen keresés ellenőrzött
eredményét használja. Ez hálózati/tárolási integrációs próba; a generált WAV
nem az internetről választott dal felvétele.

A normál Windows Release és az azonos meglévő kulcsú Android ARM64 v9 helyi
tesztbuild is elkészült. Az APK V2-aláírása és ismert tanúsítványa egyezik;
a ZIP és mind a hat ARM64 ELF LOAD 16 KiB-illesztése ellenőrizve. Ez nem
tényleges 16 KiB-os eszközpróba. A függőségi lockfájlok változatlanok.

Helyi tesztanyagok (nem publikált kiadás):

- Windows: `build/karaoke-k1/shared-design/windows/cross_amp.exe` (teljes runtime mappa).
- Android: `build/karaoke-k1/shared-design/CrossAmp-karaoke-design-v9-arm64.apk`,
  28 227 640 byte, SHA-256 `0d3b1b706be7fbc0992738fdead8c82ff2159ecebaa258d1bc90226ce93cedb1`.
- Összesített hash/forrás/teszt receipt: `build/karaoke-k1/shared-design/handoff.json`.
- Friss natív próbák: `windows-stage/report.json`, `windows-lrclib/report.json`
  ugyanebben a mappában; képek: `screenshots/`.

Az új normál Windows-build elindítva a meglévő profillal, lejátszás nélkül.
Az Android APK nincs telepítve: a végső ADB-lista üres. Későbbi adatmegőrző
frissítéshez, csatlakoztatott telefonnal: `adb install -r build/karaoke-k1/shared-design/CrossAmp-karaoke-design-v9-arm64.apk`.
A [K1 mérési jegyzőkönyv](karaoke-k1-validation.md) korábbi forrásóra- és
LRCLIB-eredményei külön, dátumozott bizonyítékok; ez a designkör nem új
20 perces fizikai hang/kijelző minősítés. A telefon jelenleg nincs csatlakoztatva,
ezért az új APK fizikai Android-elfogadása külön kézi lépés marad.

Újrafuttatás a `feature/karaoke-k1` ágon:

```powershell
flutter analyze --no-pub lib test tool
flutter test --no-pub --concurrency=1
flutter test --no-pub tool/render_shared_design_test.dart
flutter build windows --release --no-pub
./tools/build-android-release.ps1 -BuildNumber 9
```

## Rövid magyar kézi próba

1. Indítsd a jegyzőkönyvben megadott Windows-buildet. Nyisd meg a rádiót,
   médiatárat, queue-keresőt, rendszervezérlést, eszközkapcsolatot és névjegyet.
   **Elvárt:** a főablak/playlist színei, közös szögletes keret és vezérlők;
   bezáráskor visszakapod az eredeti ablakméretet.
2. Válts egy saját WSZ skinre, majd ismét nyiss oldalakat és dialógust.
   **Elvárt:** az eredeti főablakgrafika megmarad, a funkcióablakok a playlist
   keretét/palettáját követik; sem a főablakra, sem a skinfájlra nem kerül új grafika.
3. Nyisd meg a karaoke kezelőt, keress LRCLIB-ben egy ismert zenére, nézd meg az
   előnézetet és mentsd az LRC-t. **Elvárt:** keresés és mentés nem indít lejátszást;
   elfogadás után offline újranyitva is elérhető a dalszöveg. A hangfájlnak a
   kiválasztott dalszöveg megfelelő felvételének kell lennie az időzítés próbájához.
4. A saját teszt-WAV/LRC párral indíts karaokét, állíts betűméretet, válts fullscreenre
   és vissza. **Elvárt:** kontrasztos színpad, megmaradó betűméret, működő Escape/F11,
   ablakos színpadnál keret és méretezés. A hang–szöveg egyezést hallgatva ellenőrizd.
5. Androidon az új, azonos kulcsú APK-t adatvesztés nélküli frissítéssel telepítsd.
   Ismételd meg az oldalakat és LRCLIB-keresést, nagy rendszerbetűvel és nyitott
   billentyűzettel is. **Elvárt:** olvasható/görgethető tartalom, elérhető mentés,
   rendszer-Vissza először a fullscreenből lép ki, majd a meglévő menüútvonalon tér vissza.

Médiát módosító próbához másolatot használj. A teljes karaoke-folyamat további
lépései a [K1 útmutatóban](karaoke-k1.md#magyar-kézi-smoke) vannak.
