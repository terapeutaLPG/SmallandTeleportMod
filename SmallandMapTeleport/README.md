# SmallandMapTeleport

Mod Lua/UE4SS dla **Smalland: Survive the Wilds** na Windows, przeznaczony
wyłącznie do świata solo.

## Stan funkcji

- F6 zapisuje tymczasową dokładną pozycję XYZ.
- F7 wraca do pozycji F6 w tym samym świecie.
- Backend panelu zapisuje nazwane punkty do własnego pliku
  `Saved/points.tsv`, niezależnie od zapisów gry.
- Punkty mają nazwę, XYZ i identyfikator świata; lista jest filtrowana do
  bieżącego świata.
- F9 wywołuje prawdziwy panel UMG, jeśli zainstalowano LogicMod opisany w
  [kontrakcie Blueprintu](../logicmod/BLUEPRINT_CONTRACT.md).
- Przycisk pinezki pozostaje nieaktywny z tekstem
  `Pinezki z mapy jeszcze niedostępne` do czasu diagnostyki runtime.

Sam UE4SS Lua nie udostępnia API do rysowania własnego klikalnego ImGui w
viewport gry. Zainstalowany `BPModLoaderMod` obsługuje LogicMody, dlatego UI
jest osobnym Widget Blueprintem, a Lua przechowuje dane i wykonuje teleport.

## Instalacja backendu Lua

1. Skopiuj folder `SmallandMapTeleport` do:
   `...\SMALLAND\Binaries\Win64\ue4ss\Mods\SmallandMapTeleport`.
2. W `ue4ss\Mods\mods.txt`, przed `Keybinds`, dodaj:
   `SmallandMapTeleport : 1`.
3. Dodaj analogiczny wpis do `mods.json`, jeśli używany eksperymentalny build
   UE4SS odczytuje oba pliki.
4. `BPModLoaderMod : 1` musi pozostać aktywny.

## Instalacja panelu UMG

Gotowy panel wymaga ugotowanego `SmallandMapTeleport.pak`. Na komputerze
projektowym nie ma zgodnego Unreal Editora ani UnrealPak, więc repozytorium
zawiera dokładny kontrakt budowy zamiast fałszywego lub niezgodnego `.uasset`.
Po zbudowaniu umieść pak oraz [config.lua](../logicmod/config.lua) w:

`SMALLAND\Content\Paks\LogicMods\SmallandMapTeleport\`

Bez tego assetu F9 bezpiecznie zapisze w logu, że panel nie jest zainstalowany.

## Obsługa

- **F9** — otwiera/zamyka panel `Teleportacja`.
- Wpisz nazwę i kliknij `Zapisz obecną pozycję`.
- Kliknij wiersz, aby zaznaczyć punkt.
- `Teleportuj` wykonuje walidację gruntu i miejsca dla kapsuły, potem używa
  tego samego rdzenia `K2_TeleportTo` co F7.
- `Usuń` usuwa wybrany punkt z pliku moda.

Panel ustawia UI-only input i kursor podczas edycji nazwy. Po zamknięciu wraca
do game-only input i przywraca poprzedni stan widoczności kursora.

Teleport jest anulowany, gdy nie można potwierdzić trybu solo, świat jest
inny, walidator nie widzi wczytanego gruntu, kapsuła się nie mieści albo
`K2_TeleportTo` odrzuci cel. Operacje na UObject odbywają się w game thread.

## Diagnostyka pinezki

Diagnostyk używa F5 i F10, więc nie koliduje z F9 panelu. Instrukcja znajduje
się w `diagnostic/README.md`.
Po zebraniu logu trzeba potwierdzić klasę własnej pinezki, jej właściciela,
kolejność/czas utworzenia, układ współrzędnych oraz sposób rozpoznania wody.

## Wyłączenie

Zamknij grę, ustaw `SmallandMapTeleport : 0` w `mods.txt` i `mods.json`, a
następnie usuń folder moda. Usuń również katalog LogicModu z
`Content\Paks\LogicMods`. `Saved/points.tsv` można zachować lub usunąć; nie
jest częścią zapisu gry.

## Co przetestowano

Statycznie sprawdzono istniejący kod F6/F7, wspólny rdzeń teleportacji,
walidację obiektów/świata/solo, format trwałego pliku, filtrowanie świata i
kontrakt Lua↔Blueprint. Potwierdzono lokalnie obecność `BPModLoaderMod`.

Nie uruchomiono gry: `UE4SS.log` nadal nie istnieje. Nie przetestowano więc
ładowania Lua, panelu UMG, kliknięć, wpisywania tekstu, teleportu ani pinezki
w działającym Smalland. Panelu nie można uznać za gotowy do gry, dopóki nie
zostanie zbudowany LogicMod i wykonany test runtime.
