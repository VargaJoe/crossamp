# CrossAmp – funkcióleltár és Joe kézi próbamenete

> Történeti próbamenet a 2026-10-28-i M6-jelölthöz. A későbbi kézi eredmények és
> hibák összefoglalója a dokumentum végén található. PR25–31 2026-10-31-én
> squash merge-ként developba került; [integrációs átadás](merge-handoff-2026-10-31.md).
> A merge nem jelent új telefonos tesztet vagy új APK-telepítést.

Dátum: 2026-10-28, Europe/Budapest. Tesztelendő teljes forrás: `c9b27bdd6b014040140d937ebca3f61ddf5ba730`, `feature/crossamp-device-link`.

**Először az 1–8. alappróbát végezd el.** A részletes 9–26. próbák külön is folytathatók. Minden kézi eredmény egyelőre **NYITOTT**, amíg te nem próbáltad ki. Az alábbi elvárt működés nem előre kitöltött sikerjelentés.

## Most melyik verziót indítsd?

- **Telefon:** a meglévő `app.crossamp.player` alkalmazás frissült: `0.1.0-m6-test.c9b27bd`, build **5**. Tényleges készülék: moto g72, Android 13/API33, ARM64, 4096-byte memóriaoldal. A frissítés azonos aláírással, `install -r` módban sikerült; UID, adatmappa, adatkönyvtár-inode és első telepítési idő megmaradt. A telepített APK hashét visszaellenőriztem, főképernyő elindult, a vizsgált indítási logban nincs fatal/unhandled/Flutter error. Az összes személyes beállítás/korábbi hozzáférés működését a kézi próba igazolja.
- **PC:** a munkamappa `build/windows/x64/runner/Release/cross_amp.exe` fájlja. A teljes Release mappában indítsd; a DLL-eket és a `data` mappát ne válaszd le róla. A normál program elindult, mentett queue-t mutatott és nem indított automatikusan zenét. Az indítási ellenőrzés végén egy főpéldány maradt nyitva.
- A weboldalról letölthető **0.1.0-rc.2+4** a korábbi, befagyasztott publikus béta; az új hat mérföldkövet ehhez a helyi teszthez a fenti példányok adják.

Helyi APK: [CrossAmp-m6-c9b27bd-code5-arm64.apk](../build/manual-acceptance-20261028/CrossAmp-m6-c9b27bd-code5-arm64.apk). SHA-256: `9553a3972b73241836b4697f40c7ce538d1edfd243d25ca4dbe82d9be5561ab5`. Nyilvános aláírócert SHA-256: `8d80ff079e83642d71b33ada935ac3c96893f05c139a89e9f3e726880e04e0d6`.

A következő szokásos frissítéshez ugyanaz az aláírás és lehetőleg magasabb buildszám kell; az Android a régi 4-es buildre visszatelepítést normálisan elutasítja. Emiatt ne töröld az alkalmazást/adatokat: szükség esetén új, azonos-kulcsú javítóbuild az adatmegőrző út.

## Mi készült el, mi nyitott?

| Terület | Megvalósított funkció | Meglévő bizonyíték és nyitott elfogadás |
|---|---|---|
| Alaplejátszó | Saját graphite/zöld alapfelület; main/EQ/playlist; MP3/FLAC/WAV/Ogg; Play/Pause/Stop/seek, hangerő/balance, shuffle/repeat; mentett queue, induláskor nincs autoplay | Windows futás és korábbi Android béta hallgatás bizonyított; az új teljes telefonos build hallgatása most nyitott |
| Klasszikus skin és queue | Eredeti WSZ, 1×/2×, shade, panelmozgatás/snap/attach; sorátrendezés, többszörös kijelölés; M3U/M3U8/PLS, ismételt előfordulások | Korlátozott skinminták; minden tetszőleges WSZ és pontos Winamp-azonosság nincs igazolva; modern WAL nincs |
| EQ és átmenetek | Valós 10 sáv+preamp; ON; PRESETS/Flat/mentés; Original/Crossfade/Beat-synced crossfade, Auto vagy 1/2/3/5/8/10 s | Natív és Windows számszerű bizonyíték; széles zenei hallgatás/teljesítmény nyitott. Bizonytalan ütemnél közönséges crossfade. EQ AUTO per-track hozzárendelés még nincs |
| Spektrum és MilkDrop | Valós PCM-spektrum; projectM/.milk és textúraimport, kedvenc/lock/időzített váltás, fullscreen | Windows és korábbi Motorola presetek igazoltak; széles preset/GPU/skin/lifecycle mátrix nyitott |
| A0 – Android streaming | Véges HTTP/HTTPS, MP3/AAC rádió+ICY, HLS; közös Rust PCM/EQ/spektrum; vegyes queue; tényleges duration/seek ahol támogatott | Valós MediaCodec/JNI és Windows fixture-ellenőrzések; új teljes alkalmazás fizikai hang/seek próbája nyitott |
| 1 – Rádióközpont | Radio Browser név/ország/nyelv/tag keresés, mirror failover; kézi állomás, kedvenc/logó/előzmény; ICY; legfeljebb 3 reconnect | Windows valódi katalógus/fixture/PCM és UI; telefon, publikus állomások és hosszabb hálózati próba nyitott |
| 2 – Médiatár | Queue-tól külön tartós Windows-mappa/Android-SAF index; újraszkennelés/változáskövetés, tag-nézetek, keresés/rendezés, cover, kedvencek és mentett listák | Windows natív és külön valódi SAF-harness; teljes telefonos chooser/provider/újraindítás próba nyitott |
| 4 – Gyűjtemény | Valós tag/cover fájlírás; 0–5 rating, lejátszási/skip előzmény; szabályalapú smart list; stabil relink és duplikátumjavaslat | Windows fájlszerkesztés/PCM, valódi SAF tranzakció/rollback; telefonos fájlválasztó és szolgáltatók nyitottak. A smart list nem AI |
| 5 – Rendszervezérlés | Play next/append/search/exact-occurrence jump; Windows global/media key/tray/per-app output/timer; Android notification/lockscreen/headset/output/timer | Windows natív/AOT és Android framework-harness; fizikai billentyű/headset/lockscreen/route most nyitott. API34+ output picker külön nyitott; ez a telefon API33 settings fallbackot használ |
| 6 – Eszközkapcsolat | Explicit privát IPv4 LAN párosítás, jogok/revoke; remote transport/queue; ellenőrzött fájl- és queue-küldés; playing/paused/live handoff | Windows valódi audio és Android socket/AEAD/fájl-harness; valódi PC–telefon LAN és teljes Android audio együtt most nyitott |
| Későbbi termékmunka | Fiókos szolgáltatók/OAuth/DRM, offline voice, AI Smart Shuffle, profi DJ/crossfader/cue/szinkron | Nincs implementálva ebben a sorozatban; nem indul automatikusan |
| Tágabb platformok | Linux runner létezik; macOS nincs elfogadott aktuális runtime | Linux/macOS, tényleges Android 16KiB, tiszta Windows gép, széles OEM/provider és hosszú megbízhatósági mátrix nyitott |

A kész hat mérföldkő privát PR25→26→27→28→29→30 sorozatban van; e session GitHub-readbackje mindet nyitottnak, nem mergeltnek mutatta. A legutolsó teljes Flutter-futás **626/626**; az aktív analysis és a normál Windows/ARM64 buildek korábbi bizonyítéka a funkcióleírásokban található. Ebben a sessionben az új, aláírt ARM64 Release build és a fizikai telepítés/indítás futott. A tesztszámok nem hat külön összeadandó csomagok. Hosted CI-sikert nem állítunk.

## Előkészítés és tesztanyag

PC-minták: [fixtures mappa](../build/manual-acceptance-20261028/fixtures/). Telefonon: **Fájlok → Letöltések → CrossAmp-Test-20261028**. Csak saját, generált, halk zenei tesztjelek; indulj alacsony hangerőről.

| Fájl | Mire jó? |
|---|---|
| `A-test.mp3` | 40 s; title/artist/album/genre/year és beágyazott borító |
| `B-test.flac` | 36 s, más hangmagasság, rendezés/next/seek |
| `C-test.ogg`, `D-test.wav` | 12 s; rövid szám, completion/history és további kodekek |
| `A-duplicate.mp3` | A bájtpontos másolata; duplikátumjavaslat |
| `duplicate-queue.m3u` | A/B/A/C; ugyanaz a szám két queue-előfordulással |
| `test-cover.png` | Saját 256×256-as tesztborító fájlszerkesztéshez |
| `finite.m3u8`, `segment-*.ts` | 40 s véges HLS a helyi tesztkiszolgálóhoz; ezt URL-ként add hozzá |

Az új hozzáadás/csere előtt szükség esetén mentsd a jelenlegi queue-t a playlist **LIST** menüjével. A tesztszámok queue-ba tétele felhasználói művelet; a régi listád nem lett automatikusan lecserélve. Tag/borító/move próbát kizárólag ezekkel a másolatokkal végezz.

A felület új oldalai angolul jelennek meg. **Player menu**: a főpanel bal felső menü/apps ikonja; Androidon a felső hamburgeres mobilmenüből is elérhető. Androidon vissza: a rendszer Vissza gombja/gesztusa. A mappakiválasztásnál a rendszer SAF-választójában a **Letöltések/CrossAmp-Test-20261028** almappát válaszd, majd **Mappa használata / Engedélyezés**. Magát a Letöltések gyökerét egyes Androidok nem engedik forrásnak.

## Rövid alappróba – kb. 10–15 perc

1. **Indítás és megtartott állapot – PC+telefon.** Indítsd a fenti példányt. Nézd meg a korábbi queue-t, skin/EQ/hangerő/repeat beállításokat; a telefon előtte üres queue-t mutatott. **Siker:** rendes főpanel, nincs magától induló zene, nincs hiba vagy hiányzó mentett adat. **Hiba:** crash, váratlan autoplay vagy elveszett korábbi beállítás. Nem minden eltérés hiba: az alapfelület most az új branded megjelenést használja.

2. **Helyi hang és seek – PC+telefon, A/B/C/D.** Open/eject → fájlok; nyisd meg A-t, Play, Pause, folytatás, seek kb. 20 s-ra, Stop. Hallgasd röviden a másik három formátumot is. **Siker:** hallható hang, növekvő idő, Pause-nál megáll, seek a kiválasztott részre visz, Stop után csend. **Hiba:** néma hang növekvő órával, hibás seek, dupla hang, beragadt transport.

3. **Rádió – PC+telefon, internet.** Player menu → **Radio center** → keresés névre vagy országra, találat csillagozása, majd lejátszás. Lépj Favorites-ba, állítsd le. **Siker:** találat/kedvenc, szóló rádió, Stop csendben marad. ICY-t csak azt küldő állomáson várj; hiánya önmagában nem hiba. **Hiba:** UI lefagy, Stop után újraindul, kedvenc nem mentődik.

4. **Médiatár – PC+telefon, fixture-mappa.** Player menu → **Media library... → Add music source**; PC-n a fixtures mappa, telefonon a fenti SAF-almappa. Keress `CrossAmp Test`, válts Albums/Artists nézetre, csillagozz egy számot, mentsd a kijelölést **Save as playlist**-tel. **Siker:** kereshető tartós gyűjtemény; az indexelés önmagában nem indít zenét és nem cserél queue-t. **Hiba:** a meglévő queue/transport megváltozik pusztán forrásfelvételtől, olvasható mappa üres marad hibajelzés nélkül.

5. **Play next és sorugrás – PC+telefon, médiatár.** A-t indítsd, B kijelölése → **Play next (Shuffle off)**; C kijelölése → **Append, keep playback**. Player menu → **Queue · search and jump…** (PC-n Ctrl+J), keress B-re, majd kattints. **Siker:** hozzáadáskor A pozíciója megmarad; B a következő és shuffle kikapcsol; a jump ténylegesen B-t indítja. **Hiba:** hozzáadáskor A újraindul vagy a keresés másik sort játszik.

6. **Telefonos rendszervezérlés – Android, A/B+fejhallgató ha van.** Indíts A-t, Home, húzd le az értesítéseket; Pause/Play/Next, majd zárd le a képernyőt és próbáld ott is. **Siker:** azonos szám/állapot/metadata, egyetlen lejátszás; visszatéréskor folytató állapot. **Hiba:** az app és az értesítés mást mutat, gomb kétszer hajtódik végre, hang megáll használható hiba nélkül. Fejhallgató-lehúzáskor Pause, visszadugáskor nincs automatikus folytatás.

7. **Alvásidőzítő – PC+telefon, ismétlődő A vagy rádió.** Player menu → **System controls · output and sleep timer…** → egyéni **1** perc → **Set timer**. **Siker:** kb. egy perc után Stop, a rádió sem csatlakozik vissza; az OS tovább működik. **Hiba:** lejárat után hang marad vagy később magától újraindul. Ha a 40 s-os A-t használod, kapcsold be repeat-et, hogy az időzítő előtt ne érjen véget a próba.

8. **PC–telefon kapcsolat és egy szám küldése – mindkettő, azonos helyi hálózat.** A részletes párosítás a 23. próbában. Párosíts, PC-n A legyen a jelenlegi szám → **Send current track**, telefonon **Accept transfer**. **Siker:** jóváhagyás után új queue-sor; a telefon korábbi lejátszása/pozíciója nem változik normál küldéstől; a fogadott A külön elindítható. **Hiba:** jóváhagyás nélkül kerül be média, a normál másolás leváltja a jelenlegi számot, vagy a másolat nem játszható. A kábel az installt és a helyi HTTP-próbát segíti; az M6 kapcsolat ténylegesen LAN-on megy.

## Bővített, külön folytatható próbák

9. **Queue-előfordulások és playlist roundtrip – PC+Android, duplicate-queue.m3u.** Playlist LIST/Open → importáld A/B/A/C-t. Queue search-ben a 3-as számmal a harmadik sort indítsd; a két A közül ténylegesen a harmadik legyen aktív. Próbáld a kijelölést, rendezést, egy előfordulás eltávolítását; ments M3U8/PLS-t és olvasd vissza. **Siker:** ismétlések/sorrend megmarad, csak a kiválasztott előfordulás tűnik el. Androidon a dokumentumhoz/médiához szükséges SAF-választás engedett; a fájlnév nem helyettesíti a hozzáférést. **Hiba:** a két A összeolvad vagy a másik A törlődik.

10. **Append három transportállapotban – PC+Android, A/B.** A játszik, majd Pause, majd Stop: mindegyik állapotban külön add hozzá B-t **Append, keep playback**-kel. Ezután **Append and play**, végül **Replace queue and play**. **Siker:** keep nem változtat pozíciót/állapotot; append-and-play megtartja a régi sorokat és az új számot indítja; replace csak az új választást hagyja. **Hiba:** későn elkészülő Android-másolat Stop után mégis elindul. Próbálj hozzáadás közben azonnal Stop-ot is.

11. **Véges HTTP és HLS – PC+Android, előkészített helyi szerver.** A segéd jelenleg a PC-n csak `127.0.0.1:18786`-on figyel; a telefonhoz USB ADB reverse van beállítva. Open → **Add stream...**, URL: `http://127.0.0.1:18786/A-test.mp3`, típus: **HTTP media file**. Külön próbáld `http://127.0.0.1:18786/finite.m3u8`-t is **HTTP media file** típussal: ez véges VOD, a `.m3u8` alapján a decoder HLS-t használ. **Siker:** kb. 40 s ismert tartam, Play/Pause, 10→25 s seek, Stop/Next működik; véges végén nincs rádiós retry. **Hiba:** tartósan nulla duration egy már betöltött VOD-on, seek nem ugrik, Stop után visszaszól. Ha USB lecsatlakozott vagy a segéd nem fut, ez környezeti akadály; a visszaállító parancsok lent vannak. A HLS `.m3u8`-t URL-ként, ne helyi queue-playlistként importáld. A **Live radio / HLS** választás szándékosan élő forrást jelöl és nem seekelhető; azt valóban élő rádióhoz/HLS-hez használd.

12. **Véges HTTPS – PC+Android, internet.** Add stream véges típus: `https://storage.googleapis.com/androiddevelopers/samples_assets/exoplayer-test-media-0/play.mp3`. E sessionben HEAD 200/audio-mpeg/byte-range támogatás ellenőrizve. A cím az [Android hivatalos platformmintájából](https://github.com/android/platform-samples/blob/main/samples/media/video/src/main/java/com/example/platform/media/video/TransformerVideoComposition.kt) származik. **Siker:** hang, ismert véges tartam, seek és Next/Stop, EQ/spektrum ugyanúgy működik. **Hiba:** nyilvános tanúsítvány mellett TLS-hiba, beragadt kérés; átmeneti külső HTTP-hibát külön rögzíts. Ne kerülj meg TLS-ellenőrzést és ne telepíts teszt-CA-t.

13. **Rádiókedvenc/előzmény/ICY/reconnect – PC+Android, internet.** Katalógusban keress külön név/ország/nyelv/tag alapján; Manual alatt ments saját működő állomás-URL-t és nevet, kedvencekből indítsd. ICY-t küldő állomásnál várd meg a címfrissítést; a mentett állomásnév maradjon meg. Rövid hálózatmegszakítás után figyeld a visszacsatlakozást, majd újabb megszakításkor Stop, várj legalább 20 s-ot. **Siker:** sikeres playing után history, kb. 2/5/10 s korlátozott retry, Stop után nincs újraindulás; Play kézzel új ciklust indíthat. **Hiba:** végtelen retry, régi állomás visszatér új szám mellett. Egy nem elérhető állomás önmagában nem CrossAmp-hiba.

14. **Index/változáskövetés/forrásmegőrzés – PC+Android, csak tesztmappa.** Keress cím+előadó szavakkal, válts Tracks/Artists/Albums/Genres/Years, rendezz. Másolj új tesztfájlt az indexelt mappába, majd vedd ki; szükség esetén **Rescan source**. Androidon térj vissza az appba és frissíts; providerfüggő értesítés miatt azonnali automatikus változás nem garantált. **Siker:** új szám megjelenik; eltűnt szám unavailable-ként megmarad a kedvenc/lista referenciáival. Remove source nem töröl médiát és már queue-ba másolt Android-hangot. **Hiba:** lekapcsolt/hibás forrás kiüríti a mentett katalógust vagy kedvenceket.

15. **Saved list/kedvenc/újraindítás – PC+Android, library.** A/B kijelölése → Save as playlist, további A hozzáadása a mentett listához. Más rendezés után **Playlist order**, egy A-előfordulás eltávolítása. Csillagozz számot, zárd be rendesen és nyisd újra az appot. **Siker:** listanév, sorrend/ismétlés és kedvenc megmarad, nincs autoplay; Androidon a korábban engedélyezett SAF-forrás újrakérdezés nélkül olvasható. **Hiba:** a lista összevonja az ismétlést, újraindításkor eltűnik. A rádiókedvenc külön gyűjtemény.

16. **Rating és tényleges history – PC+Android, LIBRARY-ból queue-ba tett C.** C menü → rating 4. Hallgasd legalább 7 s-ig, Pause 5 s, seek más részre, majd Next. Library → **Listening history**. **Siker:** rating 4; van valós listening és manual skip; a 12 s-os szám felének meghallgatása play countot adhat, a Pause és seekugrás nem hallgatott idő. Külön hagyj rövid számot végigfutni completed eredményhez. **Hiba:** puszta kijelöléstől nő count, Pause alatt gyűlik az idő. Közvetlen Open/korábbi libraryId nélküli queue-sorhoz nem várunk kitalált könyvtári historyt.

17. **Smart list – PC+Android, előző rating.** **New smart list**, név `Teszt 4+`, rating at least 4, availability yes, Match all rules, Save smart list. **Siker:** C bekerül; rating 1-re módosítása után a lista újraolvasva eltűnik; szabály/rendezés újraindítás után megmarad. **Hiba:** statikus találati lista vagy a rescan visszaírja a régi ratinget. Ez szabályalapú funkció, nem AI ajánló.

18. **Valós tag/cover szerkesztés – PC+Android, csak A-duplicate.mp3.** Állítsd le a másolatot. Library sor menü → **Edit file tags and cover**. Title=`CrossAmp Edited Copy`, year=2025, **Choose JPEG / PNG cover** → saját test-cover.png. Androidon **Grant file write access**, a rendszer pickerében PONTOSAN ugyanazt az A-duplicate.mp3 dokumentumot válaszd; Cancel/másik fájl nem engedély. **Save tags to file**. **Siker:** rescan után új cím/év/borító, másik olvasóval is; hang lejátszható; az eredeti A-test változatlan. A már bent lévő queue korábbi címének megmaradása szabályos. **Hiba:** másik fájl módosul, hang sérül, sikert jelent változás nélkül. Read-only provider látható elutasítása elfogadható platformkorlát. Megszakított mentésnél csak az explicit Recover interrupted save / Restore original állíthat vissza; ne kényszeríts megszakítást személyes médián.

19. **Relink és duplikátum – PC+Android, módosítás előtti A/A-duplicate vagy új másolatok.** **Possible duplicates** alatt lásd az egyező title/artist/duration csoportot; ez javaslat, nem audioazonosság-bizonyíték. Külön, csak tesztfájlt mozgass új tesztmappába; az új forrást add hozzá/rescan, a régi **Unavailable** sor → **Relink unavailable track** → megfelelő replacement. **Siker:** régi kedvenc/lista/rating/history az új helyre mutat, új queue-ba tétel játszható; meglévő queue korábbi másolata megmaradhat. **Hiba:** kedvencek elvesznek vagy bármely fájl automatikusan törlődik. Az előző próbában átnevezett A-duplicate már nem feltétlenül duplikátumjelölt.

20. **Klasszikus felület/EQ/átmenetek – PC+Android, saját WSZ és teszthangok vagy saját választott zene.** EQ/PL láthatóság; WSZ betöltés és alapfelületre vissza; PC-n shade/scale/snap/resize, Androidon érintés/álló-fekvő/focus/system Back. EQ ON, egy sáv kis változtatása, PRESETS mentés/Flat/visszatöltés. Két véges számmal Player menu → **Transition between tracks**, próbáld Original/Crossfade/Beat-synced módokat. **Siker:** kezelhető panelek, megmaradó zene/állapot, valódi EQ-hatás és választott átmenet. AUTO per-track EQ szándékosan nem működik; bizonytalan beat közönséges crossfade-re esik vissza. Hirtelen hangerőváltozást/recsegést konkrét szám+pontos időponttal jegyezz.

21. **Spektrum/MilkDrop – PC+Android, A és meglévő vagy bundled presetek.** Nyisd a Visualizationt, presetváltás, kedvenc/lock/időzített váltás, fullscreen, Android system Back. Pause/Stop/újranyitás. **Siker:** hangból táplált spektrum; preset kép, nincs dupla hang/újrainduló szám; a látható preset nulla hangbemenettel tovább animálhat, a spektrum lecseng/kitisztul. Rejtett/minimalizált render megállhat. **Hiba:** fekete kép ismert működő presettel, crash, Back újraindítja a számot. Egy nem kompatibilis külső preset külön eset.

22. **Natív vezérlők és output – platformonként.** PC: System controlsban engedélyezett global keys mellett más alkalmazásból Ctrl+Alt+Space/Right/Left/S és fizikai médiabillentyű; **Hide to tray**, tálca Open/Play/Pause/Next/Stop, majd vissza. Válassz valóban csatlakoztatott másik outputot. **Siker:** egyszeri parancs; véges szám megtartja pozícióját/paused állapotát, csak CrossAmp vált kimenetet; hiányzó endpoint láthatóan hibázik; élő rádió újracsatlakozhat. Close továbbra kilép, tray-be csak explicit hide visz. Ütköző hotkey látható jelzése nem teljes rendszerhiba. Android: **Choose output in Android** ezen az API33 telefonon Bluetooth/hangbeállításokat nyit; a címkék informatívak, nem per-app kényszerített WASAPI-endpointok. Headset gomb, kihúzás/visszadugás, lockscreen seek véges forráson; live esetén ne várj seeket. API34+ picker ezen a telefonon nem igazolható.

23. **Párosítás és jogok – PC+Android, saját közös privát IPv4 LAN.** Mindkettőn Player menu → **Device link**, megfelelő Wi-Fi/Ethernet LAN-cím, **Enable on this network**. Ne a 127.0.0.1-et vagy VPN/virtuális adaptert válaszd. Egyiken **Create invitation (2 minutes)**, privát átvitel a másik **Invitation from the other device** mezőjébe. Jelöld a szükséges Control/Receive/Share jogokat, **Connect and wait for approval**. A hoston név/jogok ellenőrzése, **Approve**; fingerprint egyezzen. **Siker:** mindkét oldalon ugyanaz a pár és jogkészlet; jóváhagyás előtt nincs remote hozzáférés. Próbáld külön kevesebb joggal: tiltott művelet ne induljon. **Hiba:** eltérő fingerprint, engedély nélküli vezérlés. Meghívót ne másolj bugreportba; újraindítás/off után új pairing kell. Átadás közben mindkét app maradjon nyitva.

24. **Remote és normál média/queue-küldés – mindkettő, paired Control+Receive+Share, A/B/A/C.** Várd meg a peer kártyájának automatikus állapotfrissítését (kb. 2 s), majd `playPause`/`stop`/`next`/`previous`, remote volume, véges Remote position, kattintás a második A pontos sorára. Majd **Send current track**, később **Send queue**, fogadó **Accept transfer**; egy próbát Decline/cancel. **Siker:** egyetlen remote transport, helyes előfordulás; elfogadott normál transzfer hozzáfűz és megtartja a fogadó állapotát, ismételt A megmarad; fogadott helyi fájl disconnect után is játszható. **Hiba:** személyes mappák böngészhetők, decline után queue változik, az elküldött queue véletlenül cserél vagy autoplayt okoz. 100 sor / 512MiB fájl / 1GiB teljes transzfer fölött látható korlát szabályos; ez a kis fixture jóval alatta van.

25. **Playing/paused/live handoff – mindkét irány, paired jogok.** PC-n A-t indítsd, kb. 10 s után **Hand off playback**, telefonon **Accept transfer**. **Siker:** fogadó queue cseréjét jóváhagyod, másolás/ellenőrzés után a forrás Pause, fogadó közel az akkori valós pozíciótól szól; nincs folyamatos dupla hang. Ezután Pause állapotú B-t adj vissza: a fogadó is paused marad. Végül működő rádiót adj át: a fogadó az élő pontra csatlakozik, nincs kitalált seek. **Hiba:** paused átadás lejátszani kezd, forrás automatikusan újraindul, véges pozíció 0-ra ugrik. Új Stop helyi szándék/cancel/revoke közben ne engedjen késői startot. Bizonytalan válasznál a forrás maradhat paused/unconfirmed; nézd meg mindkettőt, ne indítsd vakon újra. A forrás queue-ja megmarad.

26. **Revoke/off/restart – mindkettő.** **Revoke device**, korábbi peer távirányításának próbája; párosíts újra, majd **Turn off and revoke all devices**. App rendes bezárása/újranyitása. **Siker:** nincs régi remote hozzáférés/listener, új explicit enable+pair szükséges; a már jóváhagyott és készre másolt fájlok helyben megmaradnak. **Hiba:** off/restart után a régi kapcsolat titokban visszaáll vagy késői transzfer elindítja a zenét. Idle/background Android linkre nincs állandó rendelkezésre állási garancia.

## Helyi HTTP/HLS segéd újraindítása

Az alábbi parancsok a repository gyökeréből, külön PowerShellben futnak; nem módosítják a tűzfalat. A szerverablakot hagyd nyitva a 11. próbához, utána Ctrl+C. A segéd csak saját fixture-t szolgál ki, támogatja a byte-range seeket; a 206/90-byte tartományválasz ténylegesen ellenőrizve.

```powershell
python ./build/manual-acceptance-20261028/serve-fixtures.py
```

Másik terminálban, amennyiben a most beállított reverse már megszűnt, az Android SDK `adb` parancsával (egyetlen kiválasztott saját telefonra):

```powershell
adb devices -l
adb -s <a-telefon-serialja> reverse tcp:18786 tcp:18786
# A próba végén csak ezt a tesztportot szüntesd meg:
adb -s <a-telefon-serialja> reverse --remove tcp:18786
```

A jelen sessionben háttérben indított saját szerver PID-je a `build/manual-acceptance-20261028/fixture-server.pid` fájlban van. Leállítás előtt ellenőrizd, hogy a PID valóban a `serve-fixtures.py` pythonfolyamata. Nincs automatikus indulás vagy tartós rendszertelepítés.

## Ha a LAN-párosítás nem sikerül

Ellenőrizd: azonos elérhető helyi hálózat; telefon Wi-Fi, PC ugyanazon router Ethernet/Wi-Fi; mindkét app Enable; helyes privát adaptercím; nem lejárt meghívó; nincs guest/client isolation. Az USB ADB reverse csak a HTTP-fixture portját viszi át, az M6 saját listenerét nem. Windows tűzfalengedélyt és hálózati profilt célzottan ellenőrizz; ne hozz létre széles publikus/any-port szabályt. Jegyezd fel a két app konkrét hibaüzenetét és a sikertelen lépést. A meghívó titkát ne oszd meg.

## Eredmény és hibajegy

Minden próbához elég: `szám – PC/Android/irány – OK / HIBA / KÖRNYEZETI BLOKK – rövid megjegyzés`. Hiba esetén: forrásverzió, fájl/forrástípus, lépések, várt és tényleges működés, lejátszási állapot/pozíció, releváns System Logs vagy képernyőkép. Külön írd le, ha nincs hang, bár az idő halad. Párosítási secretet és érzékeny személyes stream-URL-t ne csatolj.

A mostani munkából nincs új feature/fix, merge, release vagy deploy. Konkrét talált hibából reprodukálható bejegyzés lesz; a kézi nyitott tételek nem válnak automatikusan sikeressé az installtól.

Források: [roadmap](implementation-tasks.md), [alapfelület](classic-workflow.md), [hozzáadás](source-addition-modes.md), [playlist](playlist-formats.md), [átmenetek](playback-transitions.md), [Android stream](android-streaming.md), [rádió](radio-center.md), [médiatár](media-library.md), [gyűjtemény](collection-tools.md), [rendszervezérlés](system-controls.md), [eszközkapcsolat](device-link.md), [korábbi telefonbizonyíték](android-phone-proof.md), [release ledger](release-validation.md).

## Későbbi kézi eredmények és javítási lista — 2026-10-31-i összesítés

A 2026-10-29–30-i tulajdonosi visszajelzések alapján az indulás, saját helyi
fájl hallható lejátszása, Pause/Play, pozícióváltás, rádió, médiatár/keresés/
kedvencek, saved playlist és Play next, queue keresés/ugrás, rendszerértesítés és
lockscreen transport, egyperces háttér Sleep timer, rating és dinamikus smart
list működött. Ezek a konkrét kézi próbák nem jelentenek teljes formátum-,
újraindítás-, provider-, OEM- vagy hosszú futási elfogadást.

A telefon később a PR31 `3e252cd` forrásából készült, azonos aláírású **6-os**
buildre frissült az adatok törlése nélkül; UID, adatmappa és első telepítési idő
megmaradt, a telepített APK hash-e és az indulás ellenőrizve. A fenti 5-ös build
receiptje történeti bizonyíték. A 6-os build minden új felületi részletének kézi
elfogadása ettől még nem állítható.

| Azonosító | Megfigyelés vagy igény | Állapot |
|---|---|---|
| CA-MAN-001 | Android seek közben pár tizedmásodperces hallható torlódás; a pozíció helyes | [A húzás köztes seek-parancsainak célzott javítása](seek-audio-congestion.md); az eredeti panasz fizikai hangpróbája továbbra is nyitott |
| CA-MAN-002 | A médiatár favorite ikonja legyen a rádióhoz hasonló csillag | Későbbi konzisztenciajavítás; a 0–5 rating külön funkció |
| CA-MAN-003 | A kijelölési műveletek túlzsúfoltak telefonon | Későbbi UX-javítás |
| CA-MAN-004 | Saved playlistből eltávolítás nehezen megtalálható | A Remove selected tracks előkerült; megtalálhatósági/konzisztencia tétel, nem igazolt funkcióhiány |
| CA-MAN-005 | Listás playback mellett egységes Pause/Stop lehetőség és ismételt tap viselkedése | Későbbi interakciótervezés |
| CA-MAN-006 | Android médiaértesítés CrossAmp-arculata | Későbbi vizsgálat a rendszer/OEM korlátain belül; teljes WSZ-elrendezés nincs megígérve |
| CA-MAN-007 | PC Device Link felülete nem mozgatható/átméretezhető, rendezetlen | Későbbi UI-javítás |
| CA-MAN-008 | Saját helyi IP magyarázata félreérthető volt | UI-help/instrukció pontosítása; nem igazolt hálózati termékhiba |
| CA-MAN-009 | PC-host meghívóhoz telefonról csatlakozva timeout és nincs látható host kérés | Nyitott irányspecifikus vizsgálat; a fordított siker nem javítási bizonyíték |
| CA-MAN-010 | Egy-/kétirányú kapcsolat és a klasszikus panelek remote működése | Későbbi termékterv |
| CA-MAN-011 | A küldő Pause/seek és playback progress látszólag befolyásolja a fájlátvitelt | Nyitott reprodukció; cancel, felfüggesztés vagy UI-clock oka még nincs feltárva |
| CA-MAN-012 | Fogadott fájl tárolása/életciklusa és azonos kész másolat újrahasználata | Későbbi tervezés és ellenőrzés |

Device Linknél a telefon-host → PC-client párosítás, egyező fingerprint,
remote transport, normál PC→telefon transfer befejezése, queue-append és paused
állapot megtartása, a kész másolat önálló telefonos lejátszása és revoke/off után
is megtartása sikeres volt. Egy köztes off állapotot a tulajdonos Wi-Fi-szakadásra
pontosított; ez nem magyarázza automatikusan a CA-MAN-009 másik irányú timeoutját.
A küldő saját vagy remote Pause-a megállította az átvitelt, a fogadó saját helyi
Pause-a nem; e megfigyelést nem írja felül a szándékolt file-copy szerződés.

**Playing handoff: SKIPPED / nem elfogadott.** Paused/live handoff sem igazolt.
A már elkészült másolat működése nem bizonyítja a handoffot. A későbbi javítókör
nem indulhat ezek automatikus PASS-ra állításával. A PR31 mobil ikonsor/panel
és tipográfia javítása nem állítja, hogy a fenti többi UX-tételt rendezte.
