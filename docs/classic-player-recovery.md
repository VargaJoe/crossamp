# Klasszikus lejátszó helyreállítása

Történeti ág: `codex/classic-player-recovery`. Ez a leírás a 2026. szeptemberi helyreállítás megvalósítási és tesztbizonyítékait őrzi. Az aktuális készültség és hátralévő kritériumok: [roadmap](implementation-tasks.md); a kiadási jelölt külön minősítése: [release preparation](release-readiness.md). Az alábbi mérések nem a legújabb csomag újratesztelését jelentik.

A Story06 óta a sorrendválasztás és automatikus továbblépés natív Rust feladat; a Dart a szerkeszthető metadata-listát publikálja és az állapotot jeleníti meg. Az alábbi recovery-eredmények történetiek; a jelenlegi modell és ellenőrzés: [gapless lejátszás](gapless-playback.md).

## Mit javítottunk?

A Flutter/Rust alap megmaradt, a hamis időzítős lejátszást valódi streaming hangmotor váltotta. Egyetlen Rust audio-owner és egyetlen Dart queue-owner vezérli a hangot; a külön Flutter engine-ben futó ablakok állapotot kapnak és parancsokat küldenek a főablaknak.

A skin képfájljai most a megfelelő sprite-koordinátákkal jelennek meg. A parser kezeli a kis-/nagybetűket, a belső könyvtárakat, a hagyományos numbers.bmp számjegyeket, az opcionális képek hiányát és a playlist színeit. Hibás skin betöltése megtartja az előzőt. A ZIP-feldolgozás méret- és képfelbontáskorlátokat alkalmaz. A pótló grafika saját generált rajzolat; a helyi sample skinek nem kerülnek a kiadásba.

A főablak, EQ és playlist külön natív ablak. Az EQ/playlist ki-be kapcsolható és elmozgatható; közeli szélek illeszkednek, a főablakhoz csatlakozó panelek együtt mozognak. Van 14 képpontos címsormód és 1x/2x nagyítás. Windows alatt a natív caption stílust is el kellett távolítani a valódi 14 képpontos mérethez. A playlist ablakmérete egyelőre rögzített.

A helyi MP3/FLAC/WAV/OGG Vorbis fájlok megnyithatók és könyvtárból hozzáadhatók. Működik a szünet, pozícióváltás, stop, hangerő, tízsávos EQ, sorbarendezés, eltávolítás, ismétlés és véletlen sorrend. AAC/M4A jelenleg nincs engedélyezve. A playlist és beállítások a platform alkalmazásadat-könyvtárának player.json fájljába kerülnek. Induláskor nincs automatikus lejátszás.

## Ellenőrző parancsok

Futtasd a parancsokat a CrossAmp workspace gyökeréből. A tesztutak az aktuális könyvtárból származnak.

```powershell
.\tests\run-tests.ps1
cargo test --manifest-path native/Cargo.toml -p rust_lib_cross_amp native_device_load_seek_stop_and_eof_round_trip -- --ignored
$workspaceRoot = (Get-Location).Path
$testSupport = Join-Path $workspaceRoot 'build/recovery-test-state'
flutter drive --driver=test_driver/integration_test.dart --target=integration_test/skin_validation_test.dart -d windows --no-pub --dart-define=CROSSAMP_TEST=true "--dart-define=CROSSAMP_AUDIT_ROOT=$workspaceRoot" "--dart-define=CROSSAMP_TEST_SUPPORT=$testSupport"
flutter build windows --release
```

Az integrációs teszt a `sample` könyvtár hat helyi WSZ fájlját használja, némított hanggal fut, a fájlválasztót tesztadapterrel helyettesíti, de a valódi Rust bridge-et és hangeszközt használja. A három ablak valódi natív ablak. A csoportmozgatás tesztje natív pozícióváltást és a drag-végi listener meghívását kombinálja; a fizikai egérhúzás a manuális ellenőrzés része. A több engine miatt `flutter drive` kell: a `flutter test integration_test/...` wrapper nem ad megfelelő belépési pontot a gyermekablakoknak.

Képek és jelentések: `build/recovery-validation/`. A tesztek után a normál alkalmazást újra kell buildelni, mert a drive tesztfelületre építi ugyanazt a debug EXE-t. A teljes Release könyvtár szükséges a futtatáshoz.

## Manuális próba

1. Indítsd a `build/windows/x64/runner/Release/cross_amp.exe` fájlt.
2. Jobb klikk → Load skin (vagy Ctrl+K): válassz egy WSZ-t. Nézd meg a gombokat, számokat, EQ-t és playlistet, majd válts másik skinre.
3. EQ/PL gombokkal kapcsold ki-be a paneleket. Húzd őket külön, majd illeszd össze; a főablak húzásakor kövessék. Próbáld a címsormódot, 2x méretet és minimalizálás/visszaállítást.
4. Ctrl+O: válassz helyi zenét. Hallgasd meg, próbáld a Play/Pause/Stop, pozíció, hangerő és EQ vezérlőket. A némított automatizált teszt nem helyettesíti a halláspróbát.
5. Adj hozzá könyvtárat, rendezd át a listát, indíts dupla kattintással egy sort. Skinváltás és panelbezárás közben maradjon meg a lejátszás.
6. Zárd be és indítsd újra: a lista és beállítások térjenek vissza automatikus lejátszás nélkül.

## Határok

A Linux runner kiegészült a gyermekablak-pluginokkal, de Linuxon nem futott validálás. Mobil és macOS támogatást ez a mérföldkő nem igazol. A recovery idején a gapless, streaming és AI még nem volt kész. A későbbi [átmenetek](playback-transitions.md), [Windows távoli források](remote-media-sources.md), [spektrumanalizátor](spectrum-analyzer.md) és [részleges Android-próba](android-phone-proof.md) külön mérföldkövek; az AI és a modern WAL skinek továbbra is jövőbeli feladatok. A sérült vagy szokatlan skinekhez további kompatibilitási minták szükségesek lehetnek.

## Igazolt eredmény – 2026-09-15

- `flutter analyze --no-pub`: nincs találat.
- 21 Flutter unit/widget teszt sikeres.
- Rust workspace: 27 teszt sikeres, 2 környezetfüggő teszt alapból kihagyva.
- Az opcionális, valódi Windows-hangeszközös teszt külön futtatva sikeres.
- A teljes Windows `flutter drive` forgatókönyv sikeres: hat skin, három ablak, négy audioformátum, tényleges pozícióhaladás, pause/seek/stop, EQ, panelváltás, shade, 2x méret, csoportmozgatási callback, skinváltás közbeni állapotmegőrzés és mentés.
- Normál Windows Release build sikeres. A drive plugin-észlelési figyelmeztetést ad ezen a desktop konfiguráción, de a driver megkapta a sikeres teszteredményt és a részletes report.json is elkészült.
- Korábban átmenetileg nem volt alapértelmezett Windows-hangkimenet. Ugyanaz a natív teszt a kimenet visszatérése után átment; emiatt nem került feltételezett COM/FFI-javítás a kódba.

A vizuális mintaképek és a lejátszás automatizált ellenőrzése elkészült; a fizikai egérhúzás, a natív fájlválasztó és a hallható hangminőség végső próbájához használd a fenti manuális listát.

## Release regresszió javítása

A manuális visszajelzés alapján külön AOT/Release próbát adtunk hozzá. A korábbi debug E2E nem igazolta a Release gyermekablakok indulását: az isolate a natív plugin regisztrálása előtt hívhatta a getWindowDefinition metódust. Most a MissingPluginException esetén korlátos újrapróbálás várja meg a regisztrálást; más hibákat nem nyel el.

A főablak bezárása nem vár a gyermekablakok Dart-csatornáira. Az audio megállítása és a beállítások mentése legfeljebb két másodpercet kap. Windows alatt a natív runner ezután lezárja a saját folyamatát, kihagyva a több Flutter-engine 6–7 másodpercig akadó destruktorait. A mentés és a hang leállítása ezt megelőzi; a folyamat erőforrásait a Windows felszabadítja. A panelek saját X gombja továbbra is csak elrejti az adott panelt.

A kilépési időt egyetlen monoton host-órával mérjük a zárási jelzőfájl megjelenésétől a processz megszűnéséig. A mentés és hangmegállítás külön mért ideje 18 ms volt; a késés a natív hívás visszatérése után keletkezett. Ez tudatos Windows-specifikus kilépési kerülőmegoldás; Linuxon a szokásos window_manager kilépés marad.

```powershell
.\tests\run-release-smoke.ps1
```

Ez három valódi Release-indítást ellenőriz: EQ/playlist megnyitás, panelbezárás és újranyitás, majd főablak-kilépés három másodpercen belül. Külön tesztadat-könyvtárat használ, és végül visszaépíti a normál Release EXE-t. A két új Dart-regressziós teszt a későn regisztrált plugin sikeres újrapróbálását és az egyéb hibák továbbadását ellenőrzi.

Release regressziós eredmény: három egymást követő futás sikeres, 31 / 34 / 36 ms kilépési idővel. Mindkét panel megnyílt, elrejtés után újranyílt, a beállításfájl érvényes maradt. Elemzés tiszta, 23 Flutter-teszt sikeres. A normál Release EXE a teszt után újraépült.
