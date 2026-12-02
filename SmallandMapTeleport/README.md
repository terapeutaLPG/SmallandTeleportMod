# SmallandMapTeleport

Mod Lua dla UE4SS przeznaczony do **Smalland: Survive the Wilds** na Windows.
Obecna, bezpieczna wersja realizuje etap 1 (F6/F7). Etap 2 (F8) jest celowo
wyłączony, dopóki diagnostyka działającej gry nie potwierdzi klas, pól,
współrzędnych i rodzaju własnej pinezki Smalland.

## Zweryfikowane środowisko

- Steam AppID: `768200`
- lokalna instalacja znaleziona podczas przygotowania:
  `E:\SteamLibrary\steamapps\common\SMALLAND`
- plik gry:
  `SMALLAND\Binaries\Win64\SMALLAND-Win64-Shipping.exe`
- manifest Steam: build `26795477`
- UE4SS nie był zainstalowany w katalogu gry, więc nie dało się odczytać jego
  lokalnej wersji ani uruchomić testu w grze
- kod jest przygotowany pod stabilne UE4SS `4.0.0`; wersja zostanie wypisana
  w `UE4SS.log` przy starcie moda

## Instalacja

1. Zainstaluj stabilne UE4SS 4.0.0 zgodnie z oficjalną instrukcją. Dla tej gry
   katalog docelowy to:
   `E:\SteamLibrary\steamapps\common\SMALLAND\SMALLAND\Binaries\Win64`.
   W układzie UE4SS 4 plik `dwmapi.dll` leży obok pliku EXE, a pozostałe pliki
   znajdują się w podkatalogu `ue4ss`.
2. Skopiuj cały folder `SmallandMapTeleport` do:
   `...\Win64\ue4ss\Mods\SmallandMapTeleport`.
3. W `...\Win64\ue4ss\Mods\mods.txt`, przed wpisem `Keybinds`, dodaj:
   `SmallandMapTeleport : 1`.
4. Uruchom grę i wczytaj zapis w trybie solo. W `UE4SS.log` powinien pojawić
   się wiersz zaczynający się od `[SmallandMapTeleport] załadowano`.

Nie dodano `enabled.txt`, aby zachować jawną kolejność ładowania z `mods.txt`.

## Klawisze

- **F6** — zapisuje dokładne XYZ lokalnej postaci oraz bieżący świat.
- **F7** — wraca do zapisanego XYZ. Operacja jest anulowana, jeśli obiekt
  gracza/świata jest nieważny, zmieniono świat albo nie można potwierdzić trybu
  solo. Wywołanie Unreal odbywa się w game thread.
- **F8** — obecnie nie teleportuje; wypisuje przyczynę wyłączenia do logu.

F6/F7 nie zapisują niczego do plików zapisu gry. Punkt istnieje tylko w pamięci
procesu i znika po zamknięciu gry lub przeładowaniu moda.

## Test etapu F6/F7

1. Wczytaj świat solo i stań w bezpiecznym miejscu.
2. Naciśnij F6 i sprawdź wpis `F6: zapisano pozycję` w `UE4SS.log`.
3. Przejdź kilka metrów bez zmiany świata.
4. Naciśnij F7. Sprawdź wpis `F7: teleport potwierdzony` i pozycję postaci.
5. Powtórz próbę po przejściu do innego świata/instancji — teleport powinien
   zostać anulowany.
6. Nie testuj F7 w sesji wieloosobowej. Mod ma dodatkowo blokadę opartą na
   standardowych wskaźnikach `UWorld.NetDriver` i `GameState.PlayerArray`.

## Odinstalowanie

Zamknij grę, usuń wpis `SmallandMapTeleport : 1` z `mods.txt` (albo ustaw `0`),
a następnie usuń folder `...\ue4ss\Mods\SmallandMapTeleport`. Mod nie zmienia
zapisów gry, więc nie ma danych do migracji ani czyszczenia.

## Stan testów

Sprawdzono statycznie kontrolę poprawności obiektów, zgodność świata,
blokadę multiplayer, kolejkę game thread, obsługę błędów i składnię/strukturę
pakietu w zakresie dostępnym bez uruchomionego UE4SS. Nie wykonano testu w
Smalland, ponieważ UE4SS nie był zainstalowany i gra nie była uruchomiona w
środowisku przygotowania. F8 pozostaje wyłączone zgodnie z zasadą „nie zgaduj”.
