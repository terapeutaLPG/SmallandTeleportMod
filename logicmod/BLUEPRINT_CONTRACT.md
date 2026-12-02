# Kontrakt LogicModu UMG

Backend Lua wymaga prawdziwego Widget Blueprintu. W repozytorium nie ma
binarnego `.uasset`, ponieważ lokalnie nie jest zainstalowany zgodny Unreal
Editor ani `UnrealPak`. Najpierw uruchom Smalland z UE4SS i odczytaj wersję
Unreal z `UE4SS.log`; projekt i cook muszą używać dokładnie tej wersji.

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

1. Przy otwieraniu: zapisz `PlayerController.ShowMouseCursor`, utwórz
   `WBP_SMT_Teleport`, dodaj do viewport z ZOrder 10000, wywołaj
   `SMT_Refresh`, ustaw kursor true, `Set Input Mode UI Only` i focus na polu
   nazwy. Dzięki UI Only wpisywanie nie porusza postacią.
2. Przy zamykaniu: `Remove From Parent`, `Set Input Mode Game Only`, przywróć
   zapamiętany stan kursora i wyczyść referencję widżetu.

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

Nie rozpoznawaj wody po nazwie klasy. Woda Smalland wymaga danych runtime;
do tego czasu pinezka pozostaje wyłączona. Zapisane punkty pochodzą z miejsc,
w których Pawn już stał.

## WBP_SMT_Teleport

Widget około 390×430 px, lewy górny róg, margines 24 px. Ciemny Border
`#11151BDD`, padding 14. Elementy:

- tytuł `Teleportacja`,
- EditableTextBox `NameInput` z hintem `Nazwa punktu`,
- Button `Zapisz obecną pozycję`,
- ScrollBox listy punktów,
- Buttony `Teleportuj` i `Usuń`,
- nieaktywny Button `Teleportuj do pinezki z mapy`,
- tekst `Pinezki z mapy jeszcze niedostępne`,
- zawijany tekst statusu.

Zmienna `SelectedId:String`. Brak wyboru wyłącza Teleport/Delete. Wybrany
wiersz ma tło `#2D6CDFCC`, pozostałe ciemne.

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
`WBP_SMT_PointRow`. Po Save/Teleport/Delete ustawia status i przebudowuje listę
z nowego payloadu. `PinButton.IsEnabled=PinAvailable`.

## WBP_SMT_PointRow

Button z tekstami Name i XYZ, zmienna `Id:String`, dispatcher
`Selected(Id:String, Row:WBP_SMT_PointRow)`. Kliknięcie wywołuje dispatcher.
Funkcja `SetSelected(Boolean)` zmienia kolor tła.

## Cook i instalacja

Cook dla `WindowsNoEditor`; mount point `/Game/`. Pak musi zawierać trzy
assety pod `../../../SMALLAND/Content/Mods/SmallandMapTeleport/`. Nazwij go
`SmallandMapTeleport.pak`. Umieść pak i `config.lua` w:

```text
SMALLAND/Content/Paks/LogicMods/SmallandMapTeleport/
```

Aktywny `BPModLoaderMod` załaduje Actor po wejściu do świata.
