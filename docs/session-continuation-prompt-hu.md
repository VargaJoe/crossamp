# CrossAmp – Munkamenet-folytatási útmutató

Ez új fejlesztési munkamenetek általános útmutatója. A felhasználó aktuális
utasítása, elfogadott terve és a meglévő branch/PR állapota határozza meg a
konkrét feladatot. A dokumentum önmagában nem engedélyez új storyt, feltöltést,
merge-et, kiadást vagy publikálást.

## Indulás

1. Olvasd el az aktuális feladatot és a repóra vonatkozó agent-utasításokat.
   Jelentős munkánál használd az előírt Obsidian MCP projektmemóriát, és az ottani
   konvenciók szerint indítsd el, majd tartsd naprakészen a session-naplót.
2. Ellenőrizd a kanonikus checkout, a Git-munkafa, a HEAD, a remote és a releváns
   PR állapotát. Őrizd meg a felhasználó módosításait és a helyi bizonyítékokat.
3. A [dokumentációs indexből](README.md) olvasd célzottan a [roadmapet](implementation-tasks.md),
   az érintett storyt és átadást. Kiadási feladatnál a [release readiness](release-readiness.md)
   és a [pontos validációs ledger](release-validation.md) az irányadó.
4. Rögzítsd a most engedélyezett, behatárolt lépést. A történeti PR-ajánlások és
   következő-feature ötletek nem helyettesítik az aktuális döntést. A hosszabb
   lejátszási stabilizálás kifejezett halasztását tartsd meg.

## Branch és PR

- Meglévő funkció vagy PR folytatásakor annak ágán és PR-jében dolgozz.
  Ha a felhasználó ugyanazt a PR-t kéri, ne nyiss másik ágat, worktree-t vagy PR-t.
- Új, külön jóváhagyott story alapja rendszerint a frissen ellenőrzött `develop`,
  új ága `feature/<feladat>`, PR-célja `develop`. Ezt csak az aktuális feladat és
  az elfogadott munkafolyamat keretein belül alkalmazd.
- Az engedélyezett munkát reviewolható commitokkal és a kijelölt PR-rel add át.
  Csak átnézett útvonalakat stage-elj; titkokat, privát médiát, külső mintákat és
  ignorált futási bizonyítékokat ne commitolj. A push után ellenőrizd a távoli hash-t.
- A merge és a `main`-re emelés Joe feladata, kivéve ha azt külön delegálja.

## Megvalósítás és ellenőrzés

- Az érintett story elfogadási feltételeit és a jelenlegi kódot együtt vizsgáld.
  A storyk eredeti technikai javaslatai eltérhetnek a későbbi megvalósítástól.
- Futtasd a változáshoz arányos kapukat; a közös kiindulópont
  `tests/run-tests.ps1 -SkipPubGet`. A feature- és kiadási átadásokban szereplő
  valódi smoke-próbákat csak a szükséges környezetben és a feladat keretében futtasd.
- A build, automatikus teszt, dekódolt PCM, fizikai hang, képi összehasonlítás és
  készülékpróba külön bizonyíték. Az egyik sikere nem zárja le a másik kapuját.
- A blokkoló okot és a még nem futott ellenőrzést pontosan jelöld. Frissítsd az
  érintett státuszleírást és a tartós projektmemóriát, követhető hivatkozásokkal.

## Átadás

Írd le röviden, mi változott, melyik branch/commit/PR tartalmazza, milyen
ellenőrzés futott és mi maradt nyitva. Adj másolható parancsokat, valamint rövid
kézi próbát pontos UI-nevekkel és elvárt eredménnyel. A kiadási és készülékes
korlátokat őrizd meg; sikeres kódreview nem publikálási jóváhagyás.

A konkrét repository-rendrakási feladat külön dokumentuma:
[cleanup session](repository-cleanup-session-hu.md).
