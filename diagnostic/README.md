# Diagnostyka SmallandMapTeleport (to nie jest gotowy mod)

Ten pakiet służy wyłącznie do rozpoznania runtime Smalland. Nie teleportuje i
nie modyfikuje zapisów. Nie uruchamiaj go równocześnie z gotowym modem podczas
zbierania pierwszego logu.

## Co już wiemy (mod produkcyjny)

Główny mod (`SmallandMapTeleport/scripts/main.lua`) używa teraz tych nazw:

### Pinezki gracza

| Element | Nazwa |
| --- | --- |
| Klasa zapisu / runtime | `BP_SG_MapAnnotations` / `BP_SG_MapAnnotations_C` |
| Ścieżka assetu | `/Game/UI/Widgets/WorldMap/BP_SG_MapAnnotations` |
| Tablica pinezek | `MarkedLocations` |
| Struct wpisu | `S_MarkedLocation` |
| Pozycja (światowe XY, Z w zapisie często `0`) | `Position` albo `Position_4_6C69C0594D37355B7CD64FA5E6518127` |
| Etykieta | `String` albo `String_5_93B2D7AB406244468B34F8B6C31234F7` |
| Fallback dyskowy | `%LOCALAPPDATA%\SMALLAND\Saved\SaveGames\*_MA.sav` |

Przy Z≈0 teleport robi `LineTraceSingle` (KismetSystemLibrary), żeby nie
wpaść pod mapę. Fail-closed: bez potwierdzonego XYZ / bez gruntu — brak
teleportu.

W logu szukaj: `SCHEMA MAP_ANNOTATIONS`, `SCHEMA PIN_ENTRY`, `PIN_PROBE`,
`MAP_ANNOTATIONS`.

### Max staty (F4 / `tpmaxstats` / przycisk w panelu)

| Statystyka w grze | Pola / metody |
| --- | --- |
| Zdrowie | `Health` / `MaxHealth`, metody `GetHealth`, `GetMaxHealth`, `SetHealth`, `ChangeHealth` |
| Jedzenie (głód) | `Food` / `MaxFood` (to nie jest `Hunger`) |
| Stamina | `Energy` / `MaxEnergy` (w exeegu brak `MaxStamina`; `Stamina` tylko jako fallback) |
| Komponenty do introspekcji | `AttributeSet`, `SurvivalAttributeSet`, `StatusEffectAttributeSet`, `MovementAttributeSet` |

W logu szukaj: `SCHEMA PAWN_STATS`, `SCHEMA STAT_COMP`, oraz linię
`Max staty OK` / `Max staty częściowo` / `Max staty nieudane`.

## Instalacja tymczasowa

1. Skopiuj folder `SmallandMapTeleportDiagnostic` do
   `...\SMALLAND\Binaries\Win64\ue4ss\Mods\`.
2. Dodaj `SmallandMapTeleportDiagnostic : 1` do `ue4ss\Mods\mods.txt`.
3. Uruchom grę, wybierz tryb solo i wczytaj świat.

## Kroki w grze

1. Zamknij mapę i naciśnij **F5**. Poczekaj na wpis
   `[SmallandMapTeleport][DIAG] ===== END F5 =====`.
2. Otwórz mapę, usuń starą własną pinezkę (jeśli gra na to pozwala), postaw
   jedną nową własną pinezkę w łatwo rozpoznawalnym miejscu i zamknij mapę.
3. Odczekaj 2–3 sekundy i naciśnij **F10**. Poczekaj na wpis
   `[SmallandMapTeleport][DIAG] ===== END F10 =====`.
4. Zamknij grę.

Wklej do agenta fragment `UE4SS.log` od `===== BEGIN F5 =====` do
`===== END F10 =====`, łącznie ze wszystkimi wierszami `HOOK`. Jeżeli log jest
zbyt duży, wklej: nagłówek `ENV`, wiersze `CONTEXT`, `POSITION`, wszystkie
wiersze `CANDIDATE`, `PROPERTY`, `VALUE`, `HOOK` oraz oba znaczniki końcowe.

Jeżeli diagnostyk wypisze `zero kandydatów`, w UE4SS naciśnij dodatkowo
**Ctrl+J** (Object Dumper), zakończ grę i przekaż plik
`UE4SS_ObjectDump.txt`; to jest dopiero drugi krok, nie zamiennik logu F5/F10.

Po zebraniu danych ustaw wpis diagnostyka na `0` i usuń jego folder.
