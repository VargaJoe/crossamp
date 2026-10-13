# CrossAmp repository cleanup — audit és műveleti lista

**2026-10-13 · meglévő [PR #13](https://github.com/VargaJoe/crossamp/pull/13) ·
`feature/release-readiness` → `develop`.** A cleanup induló commitja `c9e39d7`.
A felhasználó kérése szerint nincs új ág, worktree vagy PR. A repó privát;
merge, history rewrite, távoli törlés és publikálás nem történt.

## Elvégzett audit és határai

- Nem sekély checkout: 83 elérhető commit, 958 különböző fájlblob, 397 induló
  tracked fájl. Minden helyi ág, `origin` ref és a GitHub mind a 13 PR-feje
  bekerült a vizsgálatba; tag nincs. A refek és pontos objektumazonosítók
  az ignored `build/repository-cleanup/content-audit.json` leltárban vannak.
- Gitleaks 8.30.1: teljes elérhető Git-history, merge diffek, dekódolás és
  legfeljebb háromszintű archívumvizsgálat; **0 titoktalálat**. A végső munkafa
  külön, csak a reviewzott fájlokat tartalmazó exportból is ellenőrizve: 0 találat.
  A szkenner hivatalos Windows ZIP-jének SHA-256 ellenőrzése megtörtént.
  [Upstream kiadás](https://github.com/gitleaks/gitleaks/releases/tag/v8.30.1).
- Kiegészítő tartalmi keresés minden jelenlegi szöveges fájlban és elérhető
  fájlblobban: profil/workspace útvonalak, belső IPv4-címek, e-mail címek és
  privátkulcs-fejlécek. Az értékek nem kerülnek a nyilvános listába.
- GitHub REST-leltár, lapozással: **13 PR**, **0 külön issue**, 0 issue-/review-/
  commit-hozzászólás és 0 review, **0 release/asset**, **0 Actions-futás és
  artefaktum**. Wiki kikapcsolva. Az elérhető szövegek titokszkennelése 0
  publikálható tartalmi találatot adott. A repository API egy kizárólag API-ban
  kapott ideiglenes clone credentialjét kizártuk a szövegexportból; ez nem
  repository-/PR-tartalom, és értékét nem tároljuk a reportban.
- Aktuális és elérhető történeti LFS-pointer/submodule leltár: 0 pointer és
  0 gitlink. A tracked fájlnévleltár nem talált
  build/temp/log/keystore/kiadási bináris szemetet. Az ignored helyi anyagokat
  nem töröltük, és nem emeltük Gitbe.
- A nem elérhető, törölt GitHub-refek, más klónok, külső mentések és a szokásos
  Git author metaadat nem tartoznak a fájltartalmi auditba. A 30 történeti bináris
  blob 23 PNG, 3 ICO és 4 generált audiofixture-változat. Nem minden bájtjukra
  alkalmas az e-mail/útvonal szövegminta; a verziózott médiát a fixture-/brand-/
  licencleltárak alapján is áttekintettük.

## Tételes találatok és műveletek

| ID | Hely és típus | Művelet / indok | Előzmény és státusz | Ellenőrzés |
|---|---|---|---|---|
| DOC-01 | `docs/architecture.md`, roadmap és storyk: tervezett AI/modulok, már létező tag-metaadat | Valós kódtérkép; implementált és jövőbeli funkciók szétválasztása | Javítva; korábbi tervek történeti kontextus | Kódhelyek és roadmap összevetése |
| DOC-02 | Classic/spectrum/gapless/transition/community/preset handoffok: régi PR- és platformstátuszok | Régi mérések megőrzése, megjelölt checkpointok; aktuális kiadási ledgerre mutató linkek | Javítva; korábbi mérésből nem lett friss teszt | Dokumentációreview, linkellenőrzés |
| DOC-03 | `docs/android-phone-proof.md`: régi debug-identitás és nem bekötött proof-nézet | Történeti proof elkülönítése; production `app.crossamp.player` és explicit APK; nem elérhető UI-counter kapu látható | Javítva; végső v3 telefonpróba továbbra is unrun | App route/source és collector paraméterek ellenőrzése |
| DOC-04 | Release/licenc/source/privacy leírások: elavult izolált proof, Android remote és adattárolási határok | Pontos v3 Windows rebuild/ordinary PCM scope, Android managed copy és session-memory logs; megmaradt licenckapuk | Javítva; hash-ek és régi proof megőrizve | Eredeti SHA-szövegek, forrás- és licencmanifestek |
| DOC-05 | Gyökérbeli `kickoff.txt`: aspirációk és újrascaffoldolási utasítások | Tartalom archiválva `docs/archive/kickoff.md` alatt, történeti fejléc és aktuális hivatkozások | Rendezve; eredeti szöveg megőrizve | Tartalomegyezés az archiváló fejléc után |
| DOC-06 | Dokumentáció belépési pont és mappák célja | Új `docs/README.md` index, README-linkek, aktuális same-PR sessioncsomag | Rendezve; nincs indokolatlan kód-/runner-mozgatás | Index, belső linkek és mappatérkép |
| GIT-01 | `.gitignore`: verziózott alkalmazás/builder lockfile-okra is illeszkedő szabályok | Explicit kivételek a három meglévő lockfile-nak | Javítva; lockfile-tartalom változatlan | `git check-ignore --no-index`, Git diff |
| PRIV-01 | Régi `docs/community-visualizations.md` blobok: `c2b90484:243`, `5629f34b:243`, `fe5d633b:239`; `docs/user-preset-library-validation.md`, `3aadfa2f:16`; smoke script `2b7e6050:258`, `46acf5c2:273` | Személyes profilkönyvtárra utaló literálok; a jelenlegi fájlokból már korábban kikerültek | **Historyban fennmarad.** Teljes történet publikálása előtt külön megőrzési/remediation döntés; nincs rewrite | Blob/sor leltár; jelenlegi fájlok mintaszkennelése |
| PRIV-02 | Régi recovery/transition/preset docs: 8 workspace-útvonal találat | Gépspecifikus működési kontextus, nem credential; aktuális útmutatók relatív/PATH alapúak | Historyban fennmarad; publikus snapshot vagy history-route külön döntés | Elérhető blobok tartalmi auditja |
| PRIV-03 | [PR #7](https://github.com/VargaJoe/crossamp/pull/7), body 16. sor | Helyi workspace-útvonal; nem titok | **Távoli leírásban fennmarad.** Publikálás előtt áttekintendő; nem módosítottunk régi PR-t | GitHub issue/pull azonos szövegének deduplikálása |
| KEEP-01 | Két `licenses/evidence/**/Cargo.toml` szerzői e-mail; két builder podspec sablon-author | Upstream attribúció és generikus sablon, nem személyes config | Megőrizve; macOS/iOS támogatást nem igazol | Attribúció/fixture osztályozása |
| KEEP-02 | Rust media-source/transport és Dart playlist/remote tesztek: 4 e-mailmintás URL; `website/verify.mjs` profilútvonal | Szándékos hibás URL és szintetikus privát-path rejection fixture | Megőrizve; nem valós felhasználói credential vagy profil | Célzott, maszkolt környezetreview |
| KEEP-03 | Tracked temp/trash/release bináris leltár | Nem volt bizonyított törlendő tracked szemét | Üres találat; helyi build/sample/temp és aláírási anyag érintetlen | Aktuális és történeti fájlnévleltár |
| LEGAL-01 | FFmpeg/static deps, SOIL2-provenance, CRT-jogosultság, márkanév és módosított-library acceptance | Meglevő gate-ek pontosítása; nincs licencek/attribúció cseréje | **Nyitott kiadási kapuk**, függetlenek a Git-titokszkenneléstől | [Licenc](release-licenses.md), [source](release-source-relinking.md), [ledger](release-validation.md) |

A kulcsot/tokenértéket kereső Git-szkenner nem jelzett visszavonandó titkot.
A PRIV-01–03 tételek fennmaradását egy új HEAD-commit nem szünteti meg.
History rewrite, force-push vagy távoli leírás-módosítás nincs ebben a cleanupban.
Publikálás előtt a pontos listából kell választani: a teljes történet és a
régi GitHub-felületek rendezése, vagy külön teljes, tiszta forrássnapshot.

## Dokumentáció- és fájlstruktúra-review

A teljes verziózott dokumentációleltár bejárva: gyökér README/CHANGELOG/kickoff,
összes `docs/` dokumentum és story, licencevidence-indexek, brand/concept jogi
és arculati leírások, visualization NOTICE/licencmanifestek, release notice
útmutató, web/média README-k, natív audiofixture és projectM proof/patch README-k,
valamint a Flutter–Rust builder és Cargokit README-k. Az upstream licencszövegek
szállítói anyagok; bájtjaikat és attribúciójukat megőrizzük.

- `lib/`, `native/`, platformrunnerek: alkalmazás, natív engine és integráció.
- `test/`: Flutter/Dart unit/widget tesztek és szintetikus playlistfixture-k.
- `tests/`: backend setup, PowerShell integration runner, natív regressziók és
  megismételhető projectM proof. `tool/`: ezek Dart smoke entrypointjai.
- `tools/`: kiadási build, signing, csomagolás, inventory és installer eszközök.
  A `tool/`–`tools/` és `test/`–`tests/` külön célú; összevonás nem indokolt.
- `docs/`: aktuális témák és történeti proof, `stories/` roadmap feladatok,
  `archive/` korai kickoff. A [dokumentációindex](README.md) vezeti az olvasót.
- `assets/`, `licenses/`: alkalmazás-owned vizuális anyagok, manifestek és
  megőrzött attribúció. `website/`: providerfüggetlen statikus HU/EN forrás.
- `build/`, `website/dist/`, `temp/`, `sample/`, backend cache: ignored helyi
  output vagy személyes anyag; normál klónban nincs benne. A Git saját belső
  ideiglenes object fájlja nem tracked tartalom, nem töröltük.

## Ellenőrzések és megőrzés

Eredmények:

- 399 fájlos reviewzott munkafaexport: Gitleaks 0 találat; a GitHub publikus
  szövegexport és az induló teljes elérhető history szintén 0.
- 53 Markdown fájl: 306 relatív link, ebből 7 anchor ellenőrizve, 0 hibás.
  A 37 `docs/` fájl mind szerepel az indexben; code fence-ek zártak.
- `git diff --check` sikeres; a három lockfile változatlan és nem ignored.
  Build/site output, személyes minták és signing-fixture útvonalak továbbra is ignored.
- 22 visualization manifest- és 15 upstream licencevidence-bejegyzés hash-e
  egyezik. Eredeti licencek/attribúció és korábbi SHA-szövegek megőrizve.
- Az öt natív/source/notice artefaktum és a helyi web-ZIP mérete és SHA-256
  változatlan. Az eredeti kickoff teljes tartalma megmaradt az archív fejléc után.
- `node website/verify.mjs`: 247 fordítható elem, 18 hibás manifest-eset,
  link/licenc/HTTP/package-fixture/privacy/media guardok sikeresek. Saját
  loopback preview folyamatát leállította; friss browser visual QA nem történt.
- Célzott belső review nem talált P1/P2-t; a nyers Release-mappa terjeszthetőségét
  sugalló README-komment és a release summary gépazonosító szóhasználata javítva.

Az alkalmazást nem módosítottuk és nem
építettük újra; telefon nem volt csatlakoztatva. Korábbi app-/device-/browser
tesztek továbbra is a [ledger](release-validation.md) saját checkpointjaihoz
tartoznak, nem ehhez a docs cleanuphoz.

A natív kiadási forrás `43076a9`, a webes implementáció `2e60066`. Az öt natív/
source/notice csomag és a 30-fájlos helyi web-ZIP pontos, megőrzendő hash-eit
a ledger tartalmazza. A részleges source companion továbbra sem teljes saját
Flutter/Rust alkalmazásforrás; az audit nem teszi teljessé.

Rövid manuális review a `feature/release-readiness` ágon:

```powershell
git diff --check c9e39d7..HEAD
node website/verify.mjs
```

Nyisd meg a [dokumentációindexet](README.md), az aktuális release ledgert és
a PRIV-01–03 listát. Ellenőrizd, hogy a régi proofok dátumhoz/checkpointhoz kötöttek,
v3 telefonpróba unrun, a kickoff pedig archivált terv. Ezek a lépések nem
indítanak natív buildet, és nem teszik publikussá a repót.

## Későbbi publikálási döntés

Joe review/merge után külön dönt a forrás útjáról, a megmaradt történeti
adatokról, a kiadási kapukról és az ingyenes hostingról. Nem történt szolgáltatás-
regisztráció, upload, deployment, account-link, vásárlás vagy visibility-váltás.
Ez a lista a döntés alapja, nem publikálási jóváhagyás. Folytatási szabályok:
[sessioncsomag](repository-cleanup-session-hu.md).
