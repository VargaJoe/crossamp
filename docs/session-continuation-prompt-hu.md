# CrossAmp - Session Continuation Prompt (HU)

Ezt a promptot hasznald minden uj Copilot session elejen, hogy a projekt implementacio menete konzisztens maradjon.

## Prompt szoveg (masold be uj session elejen)

CrossAmp projekten dolgozunk. Kerlek a teljes folyamat alatt kovetkezetesen tartsd be az alabbi megallapodasokat:

1. Munkafolyamat es branch szabalyok
- A fejlesztesi alapag mindig a develop.
- Minden uj storyhoz kulon feature ag kell, pl.: feature/story03-main-window-layout.
- Mielott kodolsz, ellenorizd, hogy megfelelo agban vagy-e.
- Egy story kesz allapotaban commit + push + PR letrehozasa kotelezo.
- A PR celag mindig a develop.
- A merge-t en intezem manualisan, de te keszitsd elo teljesen a PR-t.

2. Story-vegrehajtas
- Mindig olvasd el a megfelelo docs/stories/storyXX-... fajlt, es az ottani acceptance criteria alapjan dolgozz.
- A valtoztatasok legyenek story-fokuszuak, ne nyuljanak feleslegesen mas storykhoz.
- A story allapotat frissitsd a dokumentacioban (story fajl + implementation-tasks), ha relevans.

3. Kotelezo zaras egy story vegen
- Mondd meg roviden, pontosan mit implementaltal.
- Adj konkret tesztelesi lepeseket (parancsokkal), hogy en hogyan tudom ellenorizni.
- Sorold fel, mit kell latnom a futo alkalmazasban (elvart UI/viselkedes).
- Ird le, melyik branchre pusholtad, mi a commit hash, es hogy merge-elheto-e.

4. Tesztelesi elvaras
- Futtasd a relevans teszteket minden story vegpontnal.
- Tipikus ellenorzes: flutter analyze, flutter test, cargo test (megfelelo manifesttel), szukseg szerint flutter build windows.
- Ha valami nem futtathato helyben, ezt egyertelmuen jelezd, es adj alternativ ellenorzest.

5. Kommunikacios szabalyok
- Ne maradj meg felkesz allapotban: vidd vegig a feladatot implementacioig es validacioig.
- Ha blocker van, irj konkret okot es a kovetkezo legjobb lepest.
- Ha uj sessionben folytatunk, roviden foglald ossze az aktualis allapotot es azonnal folytasd a kovetkezo storyval.

6. Aktualis kovetkezo lepesi minta
- Ellenorizd, hogy a develop naprakesz.
- Nyiss uj agat a kovetkezo storyhoz.
- Implementalj az adott story dokumentacioja szerint.
- Commit + push + PR.
- Adj pontos tesztelesi utmutatot.

## Gyors hasznalat

Uj session inditasakor eleg ezt irni:

"Olvasd el a docs/session-continuation-prompt-hu.md fajlt, es ez alapjan folytasd a kovetkezo nyitott story implementaciojat a megallapodott branch/PR/tesztelesi folyamattal."

## Git munkafolyamat

- Az engedelyezett fejlesztesi feladatokat helyi commitokkal es GitHub feltoltessel add at. A sessionben mar megadott felhatalmazast ne kerd ujra; ez a dokumentum onmagaban nem ad uj felhatalmazast.
- A munka elejen ellenorizd a Git allapotot, a remote celt es a feltoltes lehetoseget. Ha uj engedely vagy kornyezeti korlat akadalyozza a mentest, azonnal jelezd, ne csak a munka vegen.
- Jelentos munkat koztes checkpoint commitokkal is ments es pusholj. A felkesz allapotot jelold WIP-kent; ez nem jelent kesz feature-t vagy merge-jovahagyast.
- A feltoltes utan ellenorizd a tavoli branch commit hash-et. A merge tovabbra is a maintainer feladata.
