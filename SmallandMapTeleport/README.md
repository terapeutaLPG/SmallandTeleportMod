# SmallandMapTeleport

Mod Lua/UE4SS dla **Smalland: Survive the Wilds** na Windows, przeznaczony
wyłącznie do świata solo.

## Stan funkcji

- **F6** zapisuje tymczasową dokładną pozycję XYZ.
- **F7** wraca do pozycji F6 w tym samym świecie.
- **F8** teleportuje do ostatniej własnej pinezki mapy (`BP_SG_MapAnnotations`
  / fallback `*_MA.sav`), z bezpiecznym Z i `K2_TeleportTo`.
- Backend panelu zapisuje nazwane punkty do własnego pliku
  `Saved/points.tsv`, niezależnie od zapisów gry.
- Punkty mają nazwę, XYZ i identyfikator świata; lista jest filtrowana do
  bieżącego świata.
- **Insert** otwiera/zamyka panel UMG `Teleportacja`, jeśli zainstalowano
  LogicMod z [kontraktu Blueprintu](../logicmod/BLUEPRINT_CONTRACT.md).
- **Esc** zamyka panel, gdy jest otwarty.
- Przycisk `Teleportuj do pinezki` w panelu wywołuje ten sam backend co F8
  (`SMT_BackendTeleportPin`).

Sam UE4SS Lua nie udostępnia API do rysowania własnego klikalnego ImGui w
viewport gry. Zainstalowany `BPModLoaderMod` obsługuje LogicMody, dlatego UI
jest osobnym Widget Blueprintem, a Lua przechowuje dane i wykonuje teleport.

## Instalacja backendu Lua

Ścieżka:

```text
...\SMALLAND\Binaries\Win64\ue4ss\Mods\SmallandMapTeleport\
```

1. Skopiuj folder `SmallandMapTeleport` (z `scripts/` i `Saved/`) do ścieżki
   powyżej.
2. W `ue4ss\Mods\mods.txt`, przed `Keybinds`, dodaj:
   `SmallandMapTeleport : 1`.
3. Dodaj analogiczny wpis do `mods.json`, jeśli używany eksperymentalny build
   UE4SS odczytuje oba pliki.
4. `BPModLoaderMod : 1` musi pozostać aktywny.

## Instalacja panelu UMG (LogicMod)

Ścieżka:

```text
...\SMALLAND\Content\Paks\LogicMods\SmallandMapTeleport\
```

W tym katalogu muszą znaleźć się:

- `SmallandMapTeleport.pak` (ugotowane `BP_SMT_ModActor`, `WBP_SMT_Teleport`,
  `WBP_SMT_PointRow`),
- `config.lua` z repozytorium (`logicmod/config.lua`).

Bez paku Insert bezpiecznie zapisze w logu, że panel nie jest zainstalowany.
F6/F7/F8 nadal działają samym modem Lua.

### Brakujące narzędzie do budowy paku

Na maszynie projektowej potwierdzono:

- Smalland / UE4SS: Unreal **4.27**, UE4SS **3.0.1**
- obecny `UnrealPak.exe` (pakowanie gotowych assetów)
- **brak Unreal Engine 4.27 Editor** — bez niego nie można utworzyć ani
  ugotować Widget Blueprintów

Żeby uzyskać działający panel:

1. Zainstaluj UE **4.27**.
2. Zbuduj assety według `logicmod/BLUEPRINT_CONTRACT.md`.
3. Cook `WindowsNoEditor`, spakuj do `SmallandMapTeleport.pak`.
4. Skopiuj pak + `config.lua` do ścieżki LogicModu powyżej.

## Obsługa

- **Insert** — otwiera/zamyka panel `Teleportacja` (tylko solo, tylko ze
  światem / Pawn; nie w menu głównym ani multiplayerze).
- **Esc** — zamyka otwarty panel (obsługa w widżecie `OnPreviewKeyDown`, także
  przy fokusie w polu nazwy; bez globalnego bindu Lua, żeby nie blokować pauzy).
- Wpisz nazwę i kliknij `Zapisz obecną pozycję`.
- Kliknij wiersz, aby zaznaczyć punkt.
- `Teleportuj` używa walidacji lądowania LogicModu (gdy pak jest obecny) i
  `K2_TeleportTo`.
- `Usuń` usuwa wybrany punkt z `points.tsv`.
- `Teleportuj do pinezki` = ta sama akcja co **F8**.
- `Zamknij` zamyka panel.

Panel ustawia UI-only input i kursor. Po zamknięciu wraca do game-only input
i przywraca poprzedni stan widoczności kursora.

## Diagnostyka pinezki

Opcjonalny pakiet `diagnostic/` (F5/F10) służy tylko do odkrywania klas.
Instrukcja: `diagnostic/README.md`. F8 działa niezależnie od diagnostyki.

## Wyłączenie

Zamknij grę, ustaw `SmallandMapTeleport : 0` w `mods.txt` i `mods.json`, a
następnie usuń folder moda. Usuń również katalog LogicModu z
`Content\Paks\LogicMods`. `Saved/points.tsv` można zachować lub usunąć; nie
jest częścią zapisu gry.

## Co przetestowano

### W grze (runtime, sam Lua)

- Ładowanie moda UE4SS 3.0.1 / Unreal 4.27.
- **F6** zapis pozycji (potwierdzony w `UE4SS.log`).
- **F8** teleport do pinezki (potwierdzony przez użytkownika jako działający).
- Porównanie światów przez `GetAddress()` w `same_object`.

### Lokalnie (bez panelu UMG)

- Backend zdarzeń `SMT_Backend*` i format `points.tsv` (SMT1).
- Skrót panelu zmieniony na `Key.INS`; Esc zamykania opisany w kontrakcie widżetu.
- Insert blokowany poza solo / bez Pawn (menu główne, multi).
- Kontrakt Blueprintu: prawy górny róg, Zamknij, Esc/Insert przy fokusie w
  polu tekstowym, `SMT_ClosePanel`, przycisk pinezki = F8.

### Nie przetestowano w grze

- Otwarcie/zamknięcie panelu Insert/Esc (brak `SmallandMapTeleport.pak`).
- Wpisywanie nazwy i blokada sterowania postacią.
- Powrót kursora / input mode po zamknięciu.
- Teleport z listy punktów UI.
- Przycisk `Teleportuj do pinezki` w UI.

Panelu nie można uznać za gotowy do gry, dopóki nie powstanie LogicMod UE 4.27
i nie przejdzie testów UI powyżej.
