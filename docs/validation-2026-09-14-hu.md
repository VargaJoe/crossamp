# CrossAmp validálás és helyreállítási javaslat

Dátum: 2026-09-14. Vizsgált branch: `feature/story03-main-window-layout`, HEAD: `08868f9`.

**Történeti audit:** az alábbi hibák, állapotok és javaslatok erre a checkpointra vonatkoznak. A későbbi javítások és a mai készültség a [helyreállítási átadásban](classic-player-recovery.md), a [roadmapben](implementation-tasks.md) és a [kiadási kapuknál](release-readiness.md) követhetők. Ez a jelentés nem aktuális hibajegyzék vagy publikálási jóváhagyás.

**Javaslat: részleges újraépítés a meglévő repóban.** A Flutter–Rust kapcsolat és a Windows build működik; nincs bizonyíték arra, hogy a teljes technológiai alapot el kellene dobni. A skin-renderelő, az alkalmazásállapot és a validálási folyamat viszont jelenleg nem alkalmas stabil funkciófejlesztésre. Az audio- és streamingréteg még nincs megírva, így ezeknél új implementációról, nem hibajavításról beszélünk.

Ez döntés-előkészítő audit. A termékkódot és a felhasználó meglévő módosításait nem változtattam meg. Új fájl: ez a jelentés és az `integration_test/skin_validation_test.dart` diagnosztika. Nem történt commit, push vagy PR.

## Ellenőrzött állapot

| Ellenőrzés | Eredmény | Mit bizonyít? |
|---|---|---|
| `cargo test --workspace --locked --manifest-path native/Cargo.toml` | 6/6 sikeres | 4 parser-alapeset, 1 bridge ping függvény, 1 AI-stub névteszt |
| `flutter test --no-pub` | 1/1 sikeres | Csak egy különálló MaterialApp feliratát teszteli; az appot nem |
| `flutter analyze --no-pub` | Sikertelen, exit 1 | A követett `bin/build_tool_runner.dart:1` fel nem oldható `package:build_tool/build_tool.dart` importot tartalmaz; a kimenet 2 hibát és 2 információt jelent |
| `flutter analyze lib test integration_test --no-pub` | Sikeres | Az alkalmazás és a végleges diagnosztika statikusan tiszta; ez nem helyettesíti a teljes repó ellenőrzését |
| `flutter build windows --debug --no-pub` | Sikeres | A jelenlegi forrásból Windows debug alkalmazás készíthető |
| Új Windows-integrációs diagnosztika | 6/6 helyi skin betöltve | Az igazi `main()`, Rust inicializálás, FFI, képkonverzió, skincsere és a tényleges Flutter-renderelő együtt működik |
| Windows ablakmérés | 275×116 logikai pixel, DPR 1.0 | Ezen a konfiguráción helyes a méret; nagy DPI-t nem igazol |
| Hibás skinútvonal | Az előző skin megmarad, látható hibaüzenet nincs | Reprodukált, csendes hibakezelés |
| Tesztfuttató hibainjektálása | Hibakódok mellett is „All tests passed.” | A közös runner nem megbízható minőségkapu |

Környezet: Flutter 3.32.1, Dart 3.8.1, Rust/Cargo 1.96.0, Windows. A lockfájlokat nem frissítettem. Linux-, Android-, nagy DPI-s és release-csomagolási validálás nem történt. A natív fájlválasztó dialógust a diagnosztika helyettesíti; a kiválasztott fájltól kezdve az alkalmazás valódi betöltési útvonala fut. Az ablakmozgatás és bezárás kézi vizsgálata még hátravan.

A képek a Flutter renderfáról készültek háromszoros képméretben, nem az operációs rendszer ablakkeretéről. Helyi bizonyítékok: `build/validation/report.json`, `build/validation/*.png` és az oda másolt futási naplók. A diagnosztikában mért betöltési idő a szándékos tesztvárakozásokat is tartalmazza, ezért nem parser-benchmark.

## Súlyozott hibajegyzék

### P1 — A renderer nem állítja össze a klasszikus skint

Forrás: `lib/ui/main_window.dart:68–90`, `native/skin_engine/src/assets.rs`.

A cache 13 képet betölt, de az ablak csak a `mainBmp` hátteret és a számlapot rajzolja. A `titlebar`, `cbuttons`, `volume`, `balance` és további sprite-ok nem kerülnek a helyükre. A `base-2.91.wsz` tényleges képe üres címsort és hiányzó transportgombokat mutat. A Bento mintán a háttérbe festett vezérlők elfedik ezt a hiányosságot; nem működő vezérlők.

Javítási irány: külön sprite atlasz és forrás-/célkoordináta-tábla; kiválasztott/inaktív/lenyomott állapotok; ugyanezekből levezetett kattintási területek. A háttér teljes ablakra húzása önmagában nem skin-renderelő.

### P1 — A normál numbers.bmp figyelmen kívül marad

Forrás: `native/skin_engine/src/assets.rs:32`, `native/skin_engine/src/parser.rs:50`.

A Numbers slot kizárólag `nums_ex.bmp` néven keres. A mellékelt `base-2.91.wsz`, `Jackie_Chan_skin.wsz`, `Tenchi Muyo - Aeka.wsz` tartalmaz `numbers.bmp`-t, de nincs bennük `nums_ex.bmp`. Ezeknél a valódi számjegyek helyén magenta keretes szürke fallback látható. A story02 követelménye kifejezetten a `numbers.bmp` támogatását írja elő.

Javítási irány: kifejezett alias-/prioritási szabály és a két számlaptípus külön metaadata; mindkettőre pozitív kompatibilitási teszt.

### P1 — Hibás számjegykivágás az extended sprite-lapon is

Forrás: `lib/ui/main_window.dart:192–207`.

A kód 11 egyenlő részre osztja a képet, és a tizenegyedik glyph-et kettőspontnak tekinti. A minták extended lapjai 108×13 pixelesek; a Webamp forrása 9×13-as számjegyeket és külön üres/mínusz cellákat határoz meg. A `108 / 11` tört szélesség eltolja a kivágásokat. Ez a három extended lapot tartalmazó mintát is érinti.

A `SkinAsset.expected_size()` több további fallback esetében is ablakméretet vagy hibás lapméretet feltételez: például a tényleges `cbuttons.bmp` mind a hat mintában 136×36, a fallback 161×18. Minden slotot a valódi sprite-szerződéshez kell ellenőrizni, a támogatott variációkat külön kezelve.

Referencia: [Webamp sprite-definíciók](https://github.com/captbaritone/webamp/blob/master/packages/webamp/js/skinSprites.ts). A helyi minták BMP-fejléceit külön is ellenőriztem.

### P1 — A tesztek nem védik a terméket, a runner hamis sikert jelenthet

Forrás: `test/widget_test.dart:10`, `integration_test/simple_test.dart`, `tests/run-tests.ps1:33–49`.

A unit teszt nem importálja a CrossAmp appot. A régi integrációs teszt csak a skin nélküli kezdőfeliratot ellenőrzi. Egyik sem vizsgál skinbetöltést, sprite-kivágást, eltűnt widgetet vagy hibás fájlt.

A PowerShell runner nem ellenőrzi a natív parancsok `$LASTEXITCODE` értékét. Izolált próbában a Fluttert 17-es, a Cargót 18-as kilépési állapotra helyettesítve is a sikeres záróüzenet jelent meg, a script exit kódja 0 volt. `$ErrorActionPreference = 'Stop'` ezt önmagában nem oldja meg.

Javítási irány: minden natív parancs után explicit exitkód-ellenőrzés, teljes analyze gate, valódi alkalmazásteszt, szintetikus/licencrendezett WSZ-fixture-ök, képi regressziótesztek és Windows/Linux CI. A most hozzáadott diagnosztika csak betöltési és renderelési smoke teszt; a sikerét nem szabad pixelpontossági igazolásként kezelni.

### P2 — Korábbi funkciók eltűntek, a dokumentáció nem követte

Forrás: `git diff f8abe56..08868f9 -- lib/ui/main_window.dart`, `docs/stories/story03-main-window-layout.md`.

Az `f8abe56` még tartalmazott `_TrackTitleMarquee`, `_SpectrumPlaceholder` és több clutter widgetet. A későbbi javítások után ezek nincsenek a jelenlegi fájlban; a marquee feladat továbbra is kipipált. A story03 még „In progress”, tehát nem teljes story-készültségi állítást cáfolunk, hanem egyes késznek jelölt feladatokat.

A story02 diagnosztikai UI-jának multi-window előnézete és látható betöltési státusza is eltűnt az új főablakra átálláskor. A preview korábban sem jelentett működő EQ-t vagy playlistet. A story02 „Done”, de saját feladatlistája végig üres; a README még minden fő funkciót tervezettnek mutat.

Javítási irány: acceptance-mátrix és teszthez kötött készültségi állapot. A hibás koordinátafeltételezéseket a specifikációban is helyesbíteni kell; nem célszerű vakon visszaállítani a korábbi UI-t.

### P2 — Csendes hibák, félrevezető óra és rejtett skinválasztás

Forrás: `lib/ui/main_window.dart:26`, `:37–50`, `:115–127`; `lib/ui/skin/skin_constants.dart:23–27`.

A fájlbetöltés kivételeit üres catch nyeli el. A fájlválasztó hívása ráadásul ezen a try blokkon kívül van. A megjelenített idő másodpercenként növekszik, miközben nincs audio engine. Skin betöltése után egy láthatatlan 8×8-as terület nyitja a választót; a hagyományos opciógombhoz nincs megbízható vizuális kapcsolat, tooltip vagy akadálymentes név. A kezdőképen a Flutter alapértelmezett sárga dupla szövegaláhúzása is látható, mert nincs megfelelő Material/DefaultTextStyle környezet.

Javítási irány: explicit loading/ready/error állapot, látható és visszakereshető hiba, stabil elérhető skinmenü, a kijelzett idő kizárólag a lejátszó állapotából származzon.

### P2 — Szinkron, alkalmazásszintű korlátok nélküli skinfeldolgozás

Forrás: `native/audio_engine/src/api/skin.rs:34,42`, `native/skin_engine/src/parser.rs:64,89`, `lib/services/skin_service.dart:115–130`.

A fájlolvasás, ZIP-kibontás és BMP-dekódolás szinkron FFI-hívás. Nincs alkalmazásszintű fájlméret-, ZIP-bejegyzésméret-, összesített dekódolt memória- vagy dimenziós keret. Nagy/rosszul formált skin megakaszthatja a UI-t és memóriaigényt okozhat. Ezt forráskód-kockázatként azonosítottam; túlméretes rosszindulatú mintát nem futtattam.

Javítási irány: aszinkron munkaszál, költségkorlátok, ellenőrzött BMP-méretek, a cache egyértelmű tulajdonlása és egymást átfedő betöltések rendezése.

### P2 — A streamingterv nem validált lejátszási architektúra

Forrás: `docs/stories/story08-streaming-integration.md`.

A Spotify Web Playback SDK böngészőben futó JavaScript-lejátszó. A Web API vagy egy nyers Rust audio engine nem helyettesíti ezt. A Flutter Windows/Linux környezetbe illesztéshez külön támogatottsági és lejátszási próba szükséges. [Spotify SDK dokumentáció](https://developer.spotify.com/documentation/web-playback-sdk).

A YouTube Data API videó-/playlistadatokat kezel, nem általános YouTube Music audio-URL szolgáltatás. A storyban szereplő `yt-dlp` + külön Rust audiolejátszás nem tekinthető igazolt hivatalos integrációnak. A YouTube API szabályzata tiltja az audio/video különválasztást és a nem látható háttérlejátszót. Ezt terméktervezési korlátnak kell tekinteni. [Data API](https://developers.google.com/youtube/v3), [Developer Policies, III.I](https://developers.google.com/youtube/terms/developer-policies).

Javítási irány: a szolgáltatói képességeket külön modellezni — keresés/könyvtár, helyi lejátszás, külső lejátszó vezérlése, seek, EQ, offline működés. Ezek nem minden forrásnál egyformák. Első modern forrásként saját HTTP audio/radio/podcast vagy felhasználói médiaszerver illeszthető a helyi lejátszó mellé; a konkrét szolgáltató kiválasztása még külön termékdöntés.

## Mi készült el ténylegesen?

| Terület | Állapot |
|---|---|
| Flutter + Rust scaffolding és bridge | Megtartható; Windows build és valódi skines FFI-próba sikeres |
| ZIP/BMP skin parser | Megtartható, de hiányos kompatibilitás és bemenetkezelés |
| Skin cache | Hasznos alap; életciklus és betöltési konkurencia rendezendő |
| Klasszikus főablak | Részleges prototípus; renderer és állapotkezelés újraépítendő |
| Helyi audiolejátszás, queue, médiatár | Nincs implementálva |
| EQ, gapless, spektrumanalizátor | Nincs implementálva |
| Spotify, YouTube Music | Csak terv |
| AI | Név-visszaadó stub |
| Linux és Android | Platformváz létezik, működésük ebben az auditban nincs igazolva |
| Modern Winamp 3/5 skinrendszer, .wal | Nincs támogatás; a jelenlegi scope klasszikus Winamp 2.x .wsz |

## Javítás, részleges újraépítés vagy teljes újrakezdés?

| Opció | Értékelés |
|---|---|
| További apró UI-foltok | Nem javasolt: a hibás sprite-modellt és a regresszióvédelem hiányát megőrizné |
| Renderer/állapot/tesztelés részleges újraépítése | **Javasolt**: megőrzi a bizonyított buildet, bridge-et és parseralapot, megszünteti a fő hibaforrásokat |
| Új repó és teljes technológiaváltás | Jelenleg nem indokolt; ugyanazokat a skin- és szolgáltatói korlátokat ott is meg kellene oldani |

A generált bindingok nélkül a kézzel írt alkalmazás- és natív kód csak néhány száz soros nagyságrendű. Ez korai prototípus, nem egy nagy kész lejátszó mentése. Emiatt a kijelölt rétegek újraépítése kezelhető, de a még nem létező audio-, streaming- és mobilfunkciók fejlesztési költsége ettől nem tűnik el.

## Javasolt helyreállítási sorrend

1. **Megbízható kapuk és igaz állapotleírás.** Runner exitkódok, teljes analyze hiba, dokumentáció, kis jogtisztán tárolható skin-fixture-k, Windows/Linux CI. Kész, ha a szándékosan elrontott teszt biztosan megbuktatja a kaput.
2. **Klasszikus skin mag.** Egyetlen 275×116 koordinátarendszer; sprite atlasz; numbers/nums_ex; normal/pressed state; látható menü és hiba; cache-életciklus. Referenciaképek több eltérő skinhez, 1×/2× renderléptékhez és 100/125/150/200% DPI-hez. Kész, ha klasszikus skinből is ténylegesen összeáll az ablak, nem csak a dekorált mintákon.
3. **Egy teljes helyi lejátszási folyamat.** Fájl megnyitása → MP3/FLAC dekódolás → play/pause/seek/volume → valós időállapot → számvége → következő elem. A lejátszó állapota legyen független a skintől; skinváltás ne állítsa le a hangot. Windows és Linux ugyanazzal a fixture-készlettel.
4. **Forrásadapterek és mobil.** Először egy egyszerű modern forrás, majd szolgáltatónként külön megvalósíthatósági próba. Androidon külön érintésre tervezett felület ugyanazzal a lejátszóállapottal. AI/EQ/gapless ezután külön, mérhető mérföldkövekben.

Teljes technológiaváltást akkor érdemes újranyitni, ha egy kötelező szolgáltatás támogatott SDK-ja nem illeszthető a célplatformokba, vagy a valós audio/platformpróba alapvető akadályt mutat. A mostani bizonyítékok ilyet nem mutatnak.

## Reprodukció

A repó gyökeréből, PowerShellben:

```powershell
flutter analyze --no-pub
flutter test --no-pub
cargo test --workspace --locked --manifest-path native/Cargo.toml
flutter test integration_test/skin_validation_test.dart -d windows --no-pub "--dart-define=CROSSAMP_AUDIT_ROOT=$((Get-Location).Path)"
# Az integrációs futás tesztprogramot épít az exe helyére; ez visszaépíti a normál appot:
flutter build windows --debug --no-pub
```

Az analyze jelenleg várhatóan elbukik a jelentett runner-importon; a tesztek sikeres lefutása a fenti korlátozott lefedettséggel értendő. A diagnosztikához a helyi `sample/*.wsz` fájlok szükségesek. Ezek nincsenek a repóban, és az audit nem másolta be őket követett fixture-ként.

Kézi smoke:

- Indítsd a `build/windows/x64/runner/Debug/cross_amp.exe` fájlt; válaszd a `base-2.91.wsz` mintát. Jelenlegi ismert hiba: hiányzó gombok/címsor, magenta számlap. Javítás után teljes klasszikus ablak és helyes számjegyek kellenek.
- Tölts be Bento skint is; a ráfestett gombok jelenleg nem audiofunkciók. Lejátszás egyik mintán sem várható.
- Válts többször skint, próbálj sérült fájlt; javítás után látható hibának kell megjelennie, az előző ép skin megőrzésével.
- Ellenőrizd a húzást, bezárást és több kijelző/DPI közötti mozgatást. Ezeket a mostani automatikus képek nem igazolják.

**Merge-ajánlás:** a story03 jelenlegi állapota nem tekinthető késznek; kész funkcióként nem javasolt integrálni. Következő munka a helyreállítás első két lépése legyen, ne egy új audio/AI story ráépítése.
