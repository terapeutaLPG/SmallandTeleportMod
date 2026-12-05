# Kontrakt LogicModu UMG

Backend Lua wymaga prawdziwego Widget Blueprintu. W repozytorium nie ma
binarnego `.uasset` ani `SmallandMapTeleport.pak`, ponieważ lokalnie nie ma
zgodnego **Unreal Engine 4.27 Editor** do cookowania assetów. Jest dostępny
sam `UnrealPak.exe`, który tylko pakuje już ugotowane pliki — bez Editora
nie da się zbudować panelu.

Środowisko docelowe (z `UE4SS.log`):

- Smalland Steam Windows, Unreal **4.27**
- UE4SS **3.0.1**
- aktywny `BPModLoaderMod`

Projekt i cook muszą używać dokładnie UE **4.27**.

Assety muszą mieć ścieżki:

```text
/Game/Mods/SmallandMapTeleport/BP_SMT_ModActor
/Game/Mods/SmallandMapTeleport/WBP_SMT_Teleport
/Game/Mods/SmallandMapTeleport/WBP_SMT_PointRow
```

## BP_SMT_ModActor

Blueprint klasy `Actor`, generowana klasa `BP_SMT_ModActor_C`. Zmienne:

- `SMT_Widget`: `WBP_SMT_Teleport` object reference,
- `SMT_ValidatedDestination`: Vector,
- `SMT_ValidationMessage`: String,
- `SMT_PreviousShowMouseCursor`: Boolean.

Publiczna funkcja `SMT_TogglePanel`:

1. Jeśli `SMT_Widget` jest poprawny, wywołaj `SMT_ClosePanel` i zakończ.
2. Przy otwieraniu: zapisz `PlayerController.ShowMouseCursor`, utwórz
   `WBP_SMT_Teleport`, dodaj do viewport z ZOrder 10000, wywołaj
   `SMT_Refresh`, ustaw kursor true, `Set Input Mode UI Only` i focus na polu
   nazwy. Dzięki UI Only klikanie i wpisywanie nie poruszają postacią ani nie
   uruchamiają skrótów ruchu gry.
3. Nie otwieraj panelu, gdy brak lokalnego Pawn (menu główne) — backend Lua
   i tak blokuje Insert poza solo światem.

Publiczna funkcja `SMT_ClosePanel`:

1. Jeśli brak `SMT_Widget`, nic nie rób.
2. `Remove From Parent`, `Set Input Mode Game Only`, przywróć zapamiętany stan
   kursora i wyczyść referencję widżetu.

Publiczna funkcja:

```text
SMT_ValidateLanding(TargetPawn: Pawn, Destination: Vector) -> Boolean
```

Ma działać fail-closed:

1. Sprawdź poprawność Pawn i zgodność świata.
2. `Line Trace By Channel` Visibility od `Destination+(0,0,500)` do
   `Destination-(0,0,2000)`, Trace Complex, ignoruj Pawn. Brak blocking hit:
   ustaw `SMT_ValidationMessage="Brak wczytanego gruntu"` i zwróć false.
3. Odrzuć `ImpactNormal.Z < 0.65` jako zbyt strome podłoże.
4. Pobierz rozmiar CapsuleComponent Pawn. Kandydat to
   `ImpactPoint+(0,0,HalfHeight+5)`.
5. Wykonaj Capsule Trace w miejscu kandydata z rozmiarem Pawn. Kolizja ze
   skałą/ścianą oznacza brak miejsca i false.
6. Gdy miejsce jest wolne, zapisz kandydat do `SMT_ValidatedDestination`,
   komunikat `OK`, zwróć true.

`SMT_ValidateLanding` służy zapisanych punktów z listy. Teleport F8/pinezki
ma własną ścieżkę Lua (line trace / walidator) — nie zmieniaj jej na potrzeby
panelu.

## WBP_SMT_Teleport

Widget około 390×460 px, **prawy górny róg**, margines 24 px od prawej i
góry. Ciemny Border `#11151BDD`, padding 14. Elementy:

- wiersz tytułu: tekst `Teleportacja` + Button `Zamknij` (wywołuje
  `SMT_ClosePanel` na owner Actorze albo usuwa siebie i prosi Actor o cleanup),
- EditableTextBox `NameInput` z hintem `Nazwa punktu`,
- Button `Zapisz obecną pozycję`,
- ScrollBox listy punktów,
- Buttony `Teleportuj` i `Usuń`,
- Button `Teleportuj do pinezki` (ten sam backend co F8:
  `SMT_BackendTeleportPin`),
- zawijany tekst statusu z wynikiem akcji / powodem odmowy.

Zmienna `SelectedId:String`. Brak wyboru wyłącza Teleport/Delete. Wybrany
wiersz ma tło `#2D6CDFCC`, pozostałe ciemne.

### Skróty w widżecie

Nadpisz `OnPreviewKeyDown` (albo równoważne przechwytywanie przed polem
tekstowym), aby **Insert** i **Escape** działały także przy fokusie w
`NameInput`:

- Escape → zamknij panel (`SMT_ClosePanel`), handled = true.
- Insert → zamknij panel (toggle off), handled = true.

Esc **musi** być obsłużony w widżecie: globalny bind Esc w Lua przejąłby
klawisz pauzy gry, gdy panel jest zamknięty. Insert otwiera/zamyka panel
przez `Key.INS` w Lua; przy otwartym UI Only widżet też zamyka Insertem.

Dodaj pięć pustych funkcji o dokładnych nazwach i sygnaturach. Backend Lua
przechwytuje je przez `RegisterCustomEvent`:

```text
SMT_BackendGetState(
  OUT PointsPayload:String, OUT PinAvailable:Boolean, OUT Message:String)
SMT_BackendSavePoint(
  Name:String, OUT Success:Boolean, OUT Message:String, OUT PointsPayload:String)
SMT_BackendTeleportPoint(
  Id:String, OUT Success:Boolean, OUT Message:String, OUT PointsPayload:String)
SMT_BackendDeletePoint(
  Id:String, OUT Success:Boolean, OUT Message:String, OUT PointsPayload:String)
SMT_BackendTeleportPin(
  OUT Success:Boolean, OUT Message:String)
```

`SMT_Refresh` wywołuje GetState. `PointsPayload` dzieli najpierw po newline,
potem po tab; pola to `Id`, `Name`, `XYZ`. Dla każdego rekordu tworzy
`WBP_SMT_PointRow`. Po Save/Teleport/Delete/Pin ustawia status i przebudowuje
listę z nowego payloadu. `PinButton.IsEnabled=PinAvailable`.

`Teleportuj do pinezki` wywołuje wyłącznie `SMT_BackendTeleportPin` — tę samą
akcję co F8. Nie implementuj osobnego odczytu `_MA.sav` ani osobnej walidacji
w Blueprintcie.

## WBP_SMT_PointRow

Button z tekstami Name i XYZ, zmienna `Id:String`, dispatcher
`Selected(Id:String, Row:WBP_SMT_PointRow)`. Kliknięcie wywołuje dispatcher.
Funkcja `SetSelected(Boolean)` zmienia kolor tła.

## Cook i instalacja

1. Zainstaluj **Unreal Engine 4.27** (ten sam major.minor co Smalland).
2. Utwórz projekt blank UE4.27 i assety według ścieżek powyżej.
3. Cook dla `WindowsNoEditor`; mount point `/Game/`.
4. Spakuj trzy ugotowane assety pod
   `../../../SMALLAND/Content/Mods/SmallandMapTeleport/` do
   `SmallandMapTeleport.pak` (`UnrealPak` wystarczy na etap pakowania).
5. Umieść pak oraz [config.lua](config.lua) w:

```text
SMALLAND/Content/Paks/LogicMods/SmallandMapTeleport/
```

Aktywny `BPModLoaderMod` załaduje Actor po wejściu do świata. Sam skrót
Insert w Lua bez tego paku tylko zapisze w logu, że panel nie jest
zainstalowany.
