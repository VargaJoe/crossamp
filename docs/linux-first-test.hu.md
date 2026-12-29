# CrossAmp kipróbálása Windowsról, virtuális gépen

Az első próba célja, hogy lásd az ablakokat és hallj zenét. A Windows és a saját fájljaid a helyükön maradnak. Virtuális gépen belül indítunk egy ideiglenes Debian asztalt. A próba idejére nincs szükség a Windows átalakítására, Linux-partícióra vagy Raspberry Pi-re.

## 1. Készítsd elő a Windowst

1. Nyisd meg a **Feladatkezelő → Teljesítmény → CPU** nézetet. Keresd a **Virtualizáció** sort. Ha le van tiltva, a virtuális gép indítása előtt a géped gyártójának útmutatója alapján kell engedélyezni. A Windows biztonsági funkcióit hagyd bekapcsolva.
2. Töltsd le a [VirtualBox Windows hosts telepítőjét](https://www.virtualbox.org/wiki/Downloads). Futtasd a telepítőt az alapértelmezett beállításokkal. A virtuális hálózati illesztő telepítése rövid időre megszakíthatja a kapcsolatot. Az Extension Pack nem szükséges.
3. Töltsd le a [Debian 12.15 Live Xfce amd64 ISO-t](https://cdimage.debian.org/mirror/cdimage/archive/12.15.0-live/amd64/iso-hybrid/debian-live-12.15.0-amd64-xfce.iso) a Windows Letöltések mappájába. Az ISO maradjon egyben. Az [archívumban](https://cdimage.debian.org/mirror/cdimage/archive/12.15.0-live/amd64/iso-hybrid/) megtalálod az ellenőrzőösszegeket is.

## 2. Indítsd el a Debian asztalt

1. A VirtualBoxban válaszd a **New** lehetőséget. A név legyen **CrossAmp Debian**. Az **ISO Image** mezőben válaszd ki az imént letöltött fájlt.
2. A rendszer típusa Linux, a változat Debian 64-bit. Kapcsold ki az automatikus telepítést. A verziótól függően jelöld be a **Skip Unattended Installation** lehetőséget, vagy vedd ki a pipát az automatikus telepítés mellől.
3. Kiindulásként adj 2 processzormagot és 4096 MB memóriát. Ha van elég szabad memóriád, 8192 MB kényelmesebb. A Live rendszer a memóriában dolgozik. Virtuális lemezt nem kell létrehoznod.
4. A gép beállításainál a **Display** alatt válaszd a **VMSVGA** vezérlőt, 128 MB videomemóriával. Az **Audio** alatt engedélyezd a hangkimenetet. A **Network** maradhat **NAT** módban.
5. Kattints a **Start** gombra. A Debian menüjében a **Live** indítást válaszd. A telepítőt hagyd ki. Várd meg az Xfce asztalt.
6. Ha az egér a virtuális gépben marad, az alapértelmezett feloldó billentyű a jobb oldali Ctrl.

[Az Oracle útmutatója a virtuális gép létrehozásához](https://docs.oracle.com/en/virtualization/virtualbox/7.2/user/create-vm.html)

## 3. Telepítsd az RC.6 lejátszót a virtuális gépen

A Debianon belül nyiss terminált a Ctrl+Alt+T billentyűkkel vagy az alkalmazásmenüből. Az alábbi parancsokat ott futtasd, sorban. Ha az ellenőrzőösszeg nem egyezik, állj meg a telepítés előtt.

```bash
cd /tmp
sudo apt update
sudo apt install -y wget
wget -O crossamp.deb https://github.com/VargaJoe/crossamp/releases/download/v0.1.0-rc.6/CrossAmp-0.1.0-rc.6-linux-amd64.deb
echo '45e50edb4e1168e5470a53f71884cb46a7962d5542dfa7a84e427c5136d0202f  crossamp.deb' | sha256sum -c -
```

A `crossamp.deb: OK` eredmény után futtasd a következő két parancsot.

```bash
sudo apt install ./crossamp.deb
crossamp
```

A [kiadott RC.6](https://github.com/VargaJoe/crossamp/releases/tag/v0.1.0-rc.6) a Linux alapfunkcióinak kipróbálására alkalmas. A most fejlesztett eszközkapcsolatot későbbi, egymással kompatibilis verziókon lehet próbálni.

## 4. Próbáld ki öt perc alatt

1. A Windows hangerőkeverőjében először vedd halkra a VirtualBox hangját.
2. Egy második Debian terminálban készíts halk, 20 másodperces teszthangot. Ha az ffmpeg parancs hiányzik, előbb futtasd a `sudo apt install ffmpeg` parancsot.
   ```bash
   ffmpeg -f lavfi -i sine=frequency=440:duration=20 -af volume=0.15 "$HOME/crossamp-test.wav"
   ```
3. A CrossAmpban nyomj Ctrl+O-t, és válaszd ki a saját mappádból a **crossamp-test.wav** fájlt. Ellenőrizd a hangot, a szünetet, a folytatást, a hangerőt és a tekerést.
4. A Ctrl+E az EQ-t, a Ctrl+L a lejátszási listát kapcsolja. Próbáld meg húzni és összeilleszteni az ablakokat.
5. Próbáld ki a rádiót, majd a Ctrl+Shift+V vizualizációt. A MilkDrophoz OpenGL 3.3 kell. Ha csak ez hibás, írd fel külön. A virtuális grafika eltérhet a valódi videokártyától.

## 5. Ha elakad, vagy végeztél

- Ha nincs hang, ellenőrizd a Debian saját hangkimenetét és a Windows hangerőkeverőjét. Ha a Debian más alkalmazása is néma, előbb a virtuális hangkártyát kell beállítani.
- Grafikai hiba esetén a `sudo apt install mesa-utils`, majd a `glxinfo -B` megmutatja a meghajtót és az OpenGL-verziót. A megjelenítő külön kipróbálható a virtuális gép kikapcsolása után engedélyezett 3D gyorsítással is.
- Ha később valódi telefonról is tesztelnél, megbízható otthoni hálózaton használhatsz **Bridged Adapter** módot a fizikai hálózati kártyával. Az alappróbához ez felesleges.
- Jegyezd fel, hogy elindult-e az alkalmazás, volt-e hang, együtt mozogtak-e az ablakok, működött-e a rádió és a vizualizáció. Hiba esetén mentsd el a terminál üzenetét a Windows oldalán.
- A Debian menüjében válaszd a leállítást. A lemez nélküli Live próba során telepített programok és beállítások ilyenkor elvesznek. Ha később ugyanonnan folytatnád, a VirtualBox ablakának bezárásakor a gép állapotának mentését válaszd.
