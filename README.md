# RMax2Hub

iPhone-App für XR-Brillen wie die Rokid Max 2. Du steckst die Brille per USB-C ans iPhone. Die Brille spiegelt dann nicht das Handy, sie zeigt die Funktion, die du gerade brauchst. Gesteuert wird auf dem iPhone oder mit der Apple Watch.

## Funktionen

- Live-Untertitel mit Übersetzung, beides läuft auf dem iPhone
- Teleprompter, der beim Sprechen mitscrollt
- Assistent mit Apple Intelligence, wahlweise mit eigenem API-Key für Claude oder ChatGPT
- Video-Player für 2D und Side-by-Side-3D, Spatial Videos werden in SBS umgewandelt
- Kamera und Lupe mit Filtern und Texterkennung
- Navigation mit Abbiegehinweisen, ohne Route ein Kompass
- Schritt-für-Schritt-Anleitungen, weiter per Sprache oder Watch
- Info-Anzeige mit Uhrzeit, Wetter, nächstem Termin und laufendem Titel
- Browser

## Installation

Die App gibt es als Beta über TestFlight:

1. Auf dem iPhone die App [TestFlight](https://apps.apple.com/app/testflight/id899247664) aus dem App Store laden.
2. Auf dem iPhone den [Einladungslink](https://testflight.apple.com/join/9cfJsdmf) öffnen.
3. In TestFlight auf „Installieren“ tippen. Die Watch-App kommt automatisch mit, wenn eine Apple Watch gekoppelt ist.

Ein Beta-Build läuft 90 Tage. Neue Builds zeigt TestFlight von selbst an.

## Voraussetzungen

iOS 27 und eine XR-Brille mit USB-C-Videoeingang. Getestet ist die App mit der Rokid Max 2. Für den Assistenten brauchst du ein iPhone mit Apple Intelligence oder einen eigenen API-Key von Anthropic oder OpenAI.

## Datenschutz

Kein Konto, kein Tracking, keine Werbung. Spracherkennung und Übersetzung laufen auf dem Gerät. Wählst du im Assistenten Claude oder ChatGPT, gehen deine Fragen an Anthropic bzw. OpenAI. Fürs Wetter geht der auf etwa einen Kilometer gerundete Standort an Open-Meteo.

## Selbst bauen

Das Xcode-Projekt entsteht aus `project.yml` mit [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
xcodegen generate
open RokidHub.xcodeproj
```

In `project.yml` steht mein Apple-Team. Für einen eigenen Build dort das eigene Team eintragen.

## Lizenz

MIT, siehe [LICENSE](LICENSE).

Rokid und Rokid Max sind Marken ihrer jeweiligen Inhaber. RMax2Hub ist keine offizielle App von Rokid.
