# Diagnostyka SmallandMapTeleport (to nie jest gotowy mod)

Ten pakiet służy wyłącznie do rozpoznania runtime Smalland. Nie teleportuje i
nie modyfikuje zapisów. Nie uruchamiaj go równocześnie z gotowym modem podczas
zbierania pierwszego logu.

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

Wklej do Codexa fragment `UE4SS.log` od `===== BEGIN F5 =====` do
`===== END F10 =====`, łącznie ze wszystkimi wierszami `HOOK`. Jeżeli log jest
zbyt duży, wklej: nagłówek `ENV`, wiersze `CONTEXT`, `POSITION`, wszystkie
wiersze `CANDIDATE`, `PROPERTY`, `VALUE`, `HOOK` oraz oba znaczniki końcowe.

Jeżeli diagnostyk wypisze `zero kandydatów`, w UE4SS naciśnij dodatkowo
**Ctrl+J** (Object Dumper), zakończ grę i przekaż plik
`UE4SS_ObjectDump.txt`; to jest dopiero drugi krok, nie zamiennik logu F5/F10.

Po zebraniu danych ustaw wpis diagnostyka na `0` i usuń jego folder.
