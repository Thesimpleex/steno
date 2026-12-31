<p align="center"><img src="docs/banner.png" alt="Steno – hold Option, speak, release" width="100%"></p>

<p align="center">
  <b>Free, open-source dictation and meeting notes for macOS.</b> Hold a key, talk, and your words appear wherever you<br>
  type – transcribed on your Mac by NVIDIA Parakeet or OpenAI Whisper. No cloud, no account, no subscription.
</p>

<p align="center">
  <a href="https://github.com/Thesimpleex/steno/releases/latest/download/Steno.dmg"><b>Download for Mac</b></a> ·
  <a href="https://www.majores.store/steno/">Website</a> · <a href="#features">Features</a> ·
  <a href="#privacy">Privacy</a> · <a href="#build-from-source">Build</a> · <a href="#deutsch">Deutsch</a>
</p>

<p align="center"><img src="docs/demo.gif" alt="Hold the key, speak, release: the text appears at the cursor" width="720"></p>

---

## Why Steno

Speaking is about three times faster than typing, and dictation apps have made that workflow popular. Most of them
are subscriptions, though, and some send your voice to a server. Steno does the same job on your Mac, for free:

- Your audio and your text never leave the Mac. The only network request is the one-time model download from
  Hugging Face, pinned to a fixed revision and verified by SHA-256.
- Parakeet runs on the Neural Engine and transcribes while you speak. When you let go, at most the last 14 seconds are
  left, so even a minute of dictation is ready in about half a second (measured on an M5).
- It works in any text field – chat apps, AI assistants, mail, editors, terminals.
- It is MIT-licensed, about 20,000 lines of Swift, with no telemetry and no dependencies beyond whisper.cpp.

## Who it's for

People who write a lot: prompts for AI assistants and coding agents, commit messages, notes and emails. People who
can't or won't send their voice to the cloud, for example because they work under professional confidentiality. And
anyone for whom typing is tiring or painful – because of RSI, dyslexia, or simply long days at the keyboard.

## Features

<p align="center"><img src="docs/screenshot.png" alt="Steno's main window: the key to hold, recent dictations and meetings" width="820"></p>

### Dictation

- Hold ⌥ (Option), speak, release – the text is pasted at your cursor. Double-tap the key for hands-free mode and tap
  once to finish; you can click, switch apps and move windows in the meantime.
- Prefer another key? Choose right ⌥, right ⌘, left or right ⌃, right ⇧ or the 🌐/fn key. Quick shortcuts with that
  key, such as ⌥L for @ on German keyboards, don't trigger dictation.
- It forgives slips: let go in the middle of a sentence after three seconds or more and press again right away, and it
  is still the same recording. Canceled with Esc by accident? Press the key within 3 seconds to pick up where you left off.
- Press Return while you are still recording and Steno pastes the text and presses Return for you – handy for chat apps
  and AI assistants.
- ⌃⌥V pastes the last dictation again, for example when it landed in the wrong window. With the
  history switched on, the menu bar lists the last five: click one to paste it, ⌥-click to copy it.
- What you said isn't lost: if your microphone disappears mid-dictation – a headset is unplugged, say – Steno carries on
  with another one if there is one, and transcribes what it has if not. If the Mac locks, the text up to that point
  waits at the notch until you are back. An interrupted text is never sent with Return.
- A small display of light, see-through glass shows that Steno is listening and what it has understood so far. It
  floats just below the notch, or as a bubble above the Dock on Macs without one – automatically or as you prefer. A
  dark version that grows out of the notch is in the settings. The last few words may still change, and only the finished
  text is pasted; the live text can be switched off. If no text field is focused, the text waits there with a copy button.
- Steno adds a leading space when needed and restores your clipboard afterwards. Secrets from password managers and
  very large items are deliberately not put back, and the temporary clipboard stays on this Mac instead of going to
  your other devices via Universal Clipboard. While a password field is active, Steno neither records nor pastes.

### Editing by voice

- Say “new paragraph”, “new line” or “new bullet point” and Steno does it instead of typing it. In English and German,
  “scratch that” (“streich das”) removes the sentence before; this works best with Parakeet. Leave a clear pause before and
  after a command; in the middle of a sentence it stays text. The commands also exist in French, Italian and Spanish, where
  they are less tested. You can switch them off.
- Clean up text, off until you switch it on: no “um” or stutter, and blank lines in Apple Mail and Outlook. On macOS 26
  with Apple Intelligence it also removes filler words and slips of the tongue. The words always come from what you said;
  the model may only suggest punctuation, paragraphs and deletions. The history keeps the original; with the history off,
  the menu bar still has the one of the last dictation.
- Change selected text: select it, hold the right ⌥ key and say what should happen, such as “make this shorter” or
  “translate this into English”. ⌘Z takes it back. Pick another key in Settings, or none. Requires macOS 26 with Apple
  Intelligence.

### Meetings

- Transcribe a conversation with timestamps: your microphone is "You", the sound of your Mac – Teams, Zoom, the
  browser – is "Others", renamable per meeting ("Ms Meyer"). Either source can be switched off. Spotify and Apple
  Music are left out, so music doesn't end up in the transcript.
- Tell people apart, if you like: Steno separates up to eight voices in the Mac's sound and in recordings – "Person 1",
  "Person 2" – even when several people share one microphone. Rename someone once and it applies everywhere, give a
  paragraph to someone else, or merge two people. Where Steno can't tell, it says "Others". It can still get
  someone wrong, mostly with short interjections. Off until you switch it on in Settings, which downloads a second model
  (199 MB).
- ⌃⌥N adds a note while the meeting runs. An empty note sets a marker, a leading "!" makes it a task. A screenshot taken
  with ⌘⌃⇧4 lands in the timeline at that moment.
- Or click the meeting display at the notch: the note field opens right below it. Hovering shows two small buttons,
  note and screenshot; the latter starts the ⌘⌃⇧4 area selection. The Steno window stays closed.
- Every meeting is a folder in a place you choose: `Protokoll.md`, `meeting.json` and the images. The Markdown reads
  well as plain text, opens in any editor, and the list in Steno searches all of it. Audio is never saved.
- Already have a recording? Drop a voice memo or a finished Teams recording on the Meetings page, or on the Steno app in
  Finder or the Dock, and it becomes a transcript with timestamps like any meeting. Several files run one after the
  other, each with its own progress. The files themselves stay where they are.
- Only record when everyone involved agrees (§ 201 StGB in Germany).

### Recognition

- NVIDIA Parakeet TDT 0.6b v3 (483 MB) by default: the fastest, and about as accurate as Whisper Large v3 Turbo in our
  tests with German, English, French, Italian and Spanish speakers. It is a little less careful with punctuation.
- Or one of five official whisper.cpp models (148 MB – 3.1 GB) – Whisper Large v3 Turbo is the better choice for Swiss
  German. Download, switch and delete models in the app, or use your own ggml model.
- German, Swiss German (written as Standard German with “ss”), English, French, Italian and Spanish, or automatic
  detection.
- Silero VAD removes Whisper's typical hallucinations on silence, such as “Subtitles by the Amara.org community”.

### Personal dictionary

- Add names and terms. The model gets them as a hint, and similar-sounding mishearings are corrected automatically
  (Levenshtein similarity plus Kölner Phonetik) – “Meyr” becomes “Meyer”, “Kubernetis” becomes “Kubernetes”. Words
  that macOS knows are left alone unless the sentence marks them as a name, so “Meer” doesn't turn into “Meyer”, and
  endings are kept (“Meyers”, “E-Mails”).
- Fixed replacements cover everything else, with a field to try them out.

### Everyday comfort

- A searchable history, grouped by day and kept for 1, 7 or 30 days – or not at all.
- Spotify and Apple Music pause while you dictate.
- Optional sounds, a copy-only mode and Open at Login.
- A setup assistant walks through language, permissions, the model download and a first test.
- The interface is available in English, German and French.

## Install

You need a Mac with Apple silicon (M1 or later), macOS 14.2 or later and 1.5 GB of free space (2.2 GB for Whisper
Large v3 Turbo, about 4 GB for the largest model).

1. Download [`Steno.dmg`](https://github.com/Thesimpleex/steno/releases/latest/download/Steno.dmg) from the
   [latest release](../../releases/latest) or from the [website](https://www.majores.store/steno/), open it and drag Steno
   to Applications. Or with [Homebrew](https://brew.sh): `brew install --cask thesimpleex/tap/steno`
2. Open Steno in your Applications folder. macOS blocks the first launch: Steno has no paid Apple Developer ID, so Apple hasn't checked it, and macOS
   leaves the decision to you. These four steps let it through:

   <img src="docs/first-launch-en.png" alt="Drawing of the four steps: close the message with Done, open Privacy &amp; Security in System Settings, click Open Anyway, then Open Anyway again" width="820">

   - Close the message with **Done** or **OK**, depending on your macOS version – not with **Move to Trash**.
   - Open **System Settings › Privacy & Security**.
   - Scroll down to **Security**. Next to the note that Steno was blocked, click **Open Anyway**. The button is there for
     about an hour after step one; if it's gone, open Steno again.
   - macOS asks once more, and this time the answer is **Open Anyway**, not **Done**. Then enter your password or use
     Touch ID.

   The same steps are on the [help page](https://www.majores.store/steno/open/). Leave Gatekeeper, the macOS feature
   behind the message, switched on; Steno doesn't need any Terminal command. If you'd
   rather not trust a download, you can read the code and [build it yourself](#build-from-source).
3. The setup assistant takes care of the rest: microphone, Accessibility and the model download. The first meeting asks
   once for permission to hear your Mac's sound.

> **Why Accessibility?** Steno needs it to notice the dictation key, to check whether a text field is focused (and
> whether the character before the cursor needs a space) and to paste the text. Key presses are never recorded or
> stored.
>
> **Updating:** every release is signed with the same certificate, so macOS keeps Steno's permissions when you
> install a new version.

## Privacy

- Audio is recorded **only while you dictate or a meeting runs** and is never written to disk.
- Transcription runs **entirely on your Mac** (Core ML on the Neural Engine, or whisper.cpp with Metal).
- History and dictionary are plain JSON files in `~/Library/Application Support/Steno/` – yours to inspect or delete.
  Meetings are ordinary folders in the place you chose.
- Telling people apart also happens on your Mac. What Steno learns about a voice stays in memory while a meeting or
  recording is being transcribed and is then forgotten. It is never saved, and nobody is recognised across meetings.
- No analytics, no crash reporting, no accounts. The only connection is the model download from Hugging Face
  ([Parakeet](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml),
  [Whisper](https://huggingface.co/ggerganov/whisper.cpp) and, if you tell people apart,
  [Nemotron 3 Diarization](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml)), pinned to a fixed
  revision and verified by SHA-256.

## How it works

```
Hotkey ──▶ HotKeyMonitor ──▶ Dictation (state machine) ──▶ Microphone (16 kHz mono)
                                          │
                                          ▼
          Transcriber (Parakeet on the Neural Engine, or whisper.cpp + Silero VAD on the GPU)
                                          │  while recording: LiveTranscript ──▶ NotchOverlay
                                          ▼
                             TextCleanup (dictionary, phonetics)
                                          │
                                          ▼
                    DictationCommands (“new line”) · DictationPolish (optional)
                                          │
                                          ▼
                      TextInsertion (paste at cursor) · NotchOverlay (copy) · HistoryStore
```

| File | Responsibility |
| --- | --- |
| `HotKeyMonitor.swift` | Event tap on its own thread: hold, tap, chords, Esc, ⌃⌥V |
| `HotKey.swift` | The selectable dictation keys (⌥, ⌘, ⌃, ⇧, fn) |
| `Dictation.swift` | Recording state machine: hold, hands-free, resume after Esc or an early release, interruptions |
| `Microphone.swift` | Captures from the chosen microphone via AVCaptureSession, so AirPods stay out of headset mode |
| `Transcriber.swift` | Queue for the loaded model: dictations first, then meetings; reuses segments finished while recording |
| `SpeechEngine.swift` | What a model has to offer, and cutting long recordings at pauses |
| `Parakeet.swift` | Parakeet TDT via Core ML: greedy decoding with a bonus for dictionary words |
| `WhisperEngine.swift` | whisper.cpp wrapper |
| `LiveTranscript.swift` | Turns successive versions into live text that doesn't jump |
| `GermanNumbers.swift` | “zwei tausend acht” → “2008” for Parakeet |
| `TextCleanup.swift` | Hallucination filter, fuzzy name correction, replacements |
| `DictationCommands.swift` | “New line”, “scratch that”: finds spoken commands and carries them out |
| `Polish/` | Cleans up a dictation; the model only suggests, the rules decide |
| `VoiceEdit.swift`, `VoiceRewriter.swift` | Changes selected text the way you say it |
| `TextModels.swift` | Apple's on-device language model, where available |
| `TextInsertion.swift` | Focus detection via Accessibility, paste with clipboard restore |
| `RecentDictations.swift` | The last five dictations in the menu bar |
| `ScreenLock.swift` | Is the Mac locked, or is someone else using it? |
| `ModelStore.swift` | Model catalog, verified downloads, switching |
| `NotchOverlay.swift` | The recording display: below the notch, grown out of it (dark) or as a bubble |
| `LiveSign.swift` | The mark and the voice line in that display |
| `Glass.swift` | See-through surfaces, and the solid ones when transparency is reduced |
| `Meeting/MeetingSession.swift` | Meetings: cuts microphone and Mac sound at pauses, transcribes in the background, keeps the timeline |
| `Meeting/SystemAudio.swift` | The sound of the Mac through a Core Audio tap |
| `Meeting/RecordingImport.swift` | Existing recordings to transcripts, one after the other |
| `Meeting/RecordingDrop.swift` | Drop area and file list on the Meetings page |
| `Meeting/RecordingReader.swift` | Reads audio and video files piece by piece as 16 kHz mono |
| `Meeting/SpeakerModel.swift` | Hears which voice speaks when (Core ML), in memory only |
| `Meeting/SpeakerTurns.swift` | Splits a chunk where someone else goes on speaking |
| `Meeting/SpeakerModelStore.swift` | The switch for it and its verified download |
| `Meeting/MeetingPeople.swift` | Rename, reassign and merge people |
| `Meeting/MeetingStore.swift` | Meeting folders: `meeting.json`, `Protokoll.md`, images |

## Build from source

```bash
git clone https://github.com/Thesimpleex/steno.git && cd steno
./build.sh --install          # builds Steno.app and copies it to /Applications
./release.sh                  # builds build/Steno.dmg
swift tools/make-install-art.swift   # redraws the DMG background and the first-launch pictures
python3 tools/make-dmg-template.py   # puts the new background into the DMG template
swift test                    # dictation, dictionary, hotkeys, meetings, chunker, store and Markdown
python3 tools/check-strings.py   # every UI string translated?
tools/screenshots.sh /tmp/steno-shots en   # renders every window (light and dark) without screen recording
```

Requires Xcode 26.4 or later (macOS 26.4 SDK). SwiftPM fetches the official, checksum-pinned whisper.cpp XCFramework.

Useful while developing:

```bash
build/app.noindex/Steno.app/Contents/MacOS/Steno --test recording.wav              # transcribe a file, no hotkey needed
STENO_DATA=/tmp/steno-test build/app.noindex/Steno.app/Contents/MacOS/Steno --setup  # setup assistant with separate data
```

`STENO_DATA` separates history, dictionary and models; settings (UserDefaults) are shared with your normal install.
Ad-hoc signed builds lose the Accessibility permission after every rebuild. Sign with your own certificate to keep it:
`STENO_SIGN_IDENTITY="Your Certificate" ./build.sh --install`.

## Contributing

Issues and pull requests are welcome. Please keep the app small and dependency-free, run `swift test`, and run
`python3 tools/check-strings.py` when you add UI text.

## License

MIT © 2026 Thesimpleex. Parakeet model by NVIDIA (CC BY 4.0), converted to Core ML by
[FluidInference](https://huggingface.co/FluidInference). Whisper models by OpenAI (MIT), via [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
by the ggml authors (MIT). Voice activity detection: [Silero VAD](https://github.com/snakers4/silero-vad) (MIT).
Telling voices apart: [Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization) by NVIDIA (OpenMDW-1.1),
converted to Core ML by [Fluid Inference](https://github.com/FluidInference/FluidAudio).
Full notices: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Deutsch

**Steno ist eine kostenlose, quelloffene Diktier-App für den Mac, die auch Meetings mitschreibt.** Taste halten, sprechen, loslassen – der Text
steht dort, wo dein Cursor ist. Das Sprachmodell (NVIDIA Parakeet oder OpenAI Whisper) läuft komplett auf deinem Mac: keine Cloud, kein Konto, kein Abo.

- ⌥ halten zum Diktieren, zweimal tippen für den Freihandmodus, Esc bricht ab (innerhalb von 3 Sekunden geht es
  weiter), ⌃⌥V fügt das letzte Diktat noch einmal ein. Die Taste ist frei wählbar: ⌥, ⌘, ⌃, ⇧ oder fn.
- Schon beim Sprechen liest du mit, was Steno versteht. Nach dem Loslassen fehlen Parakeet höchstens
  die letzten 14 Sekunden: Selbst eine Minute Diktat ist in rund einer halben Sekunde fertig (gemessen auf einem M5).
- Die letzten fünf Diktate stehen bei eingeschaltetem Verlauf in der Menüleiste: Klick fügt ein, ⌥-Klick kopiert.
- Nichts geht verloren: Fällt das Mikrofon mitten im Diktat aus (etwa ein abgezogenes Headset), nimmt Steno mit einem
  anderen weiter auf, falls es eins gibt. Wird der Mac gesperrt, wartet der Text bis dahin an der Notch.
- Mitten im Satz losgelassen? Ab drei Sekunden Aufnahme genügt sofortiges Drücken, dann läuft dieselbe Aufnahme weiter.
- Return während der Aufnahme fügt den Text ein und drückt danach selbst Return – praktisch für Chats und KI-Assistenten.
- „Neuer Absatz“, „neue Zeile“, „neuer Punkt“ und „streich das“ führt Steno aus, statt es zu schreiben. Mach davor und
  danach eine deutliche Pause; mitten im Satz bleibt es Text. „Streich das“ klappt am besten mit Parakeet.
- Auf Wunsch glättet Steno den Text (ohne „ähm“ und Gestotter, mit Leerzeilen in Apple Mail und Outlook) oder ändert markierten Text auf Zuruf:
  rechte ⌥-Taste halten und etwa „mach das kürzer“ sagen. Füllwörter, Versprecher und das Ändern brauchen Apple Intelligence ab macOS 26.
- Meetings mit Zeitstempeln: dein Mikrofon ist „Du“, der Ton des Macs (Teams, Zoom, Browser) sind „Andere“,
  Spotify und Apple Music bleiben außen vor. Mit ⌃⌥N kommen Notizen, Markierungen und Aufgaben dazu, ein Screenshot
  mit ⌘⌃⇧4 landet in der Zeitleiste. Jedes Meeting ist ein Ordner mit `Protokoll.md`; der Ton wird nie gespeichert. Nur aufnehmen, wenn alle zustimmen (§ 201 StGB).
- Auf Wunsch unterscheidet Steno im Mac-Ton und in Aufnahmen bis zu acht Stimmen („Person 1“, „Person 2“), auch wenn mehrere über
  ein Mikrofon sprechen. Umbenennen gilt überall, Absätze lassen sich umhängen, zwei Personen zusammenlegen. Ist Steno
  unsicher, steht dort „Andere“; kurze Einwürfe landen trotzdem oft bei der falschen Person. Merkmale der Stimmen bleiben
  nur während der Umwandlung im Arbeitsspeicher, gespeichert wird davon nichts. Einschalten in den Einstellungen lädt
  einmalig ein zweites Modell (199 MB).
- Sprachmemos und fertige Aufnahmen, etwa aus Teams, werden ebenfalls zu Protokollen: auf die Meetings-Seite ziehen
  oder im Finder oder Dock auf Steno.
- Die Anzeige aus hellem, durchscheinendem Glas schwebt unter der Notch – auf Macs ohne Notch als Blase über dem Dock –
  und zeigt schon beim Sprechen, was Steno versteht. In den Einstellungen gibt es sie auch dunkel.
- Ein eigenes Wörterbuch korrigiert ähnlich klingende Namen automatisch; Wörter, die macOS kennt, bleiben stehen.
- Voreingestellt ist Parakeet (483 MB); für Schweizerdeutsch eignet sich Whisper Large v3 Turbo besser. Dazu Verlauf mit wählbarer Aufbewahrung, Musikpause und ein Einrichtungsassistent.
- Die App gibt es auf Deutsch, Englisch und Französisch. Diktieren lässt sich auf Deutsch, Schweizerdeutsch,
  Englisch, Französisch, Italienisch und Spanisch.

**Installieren:** [`Steno.dmg`](https://www.majores.store/steno/de/) von der Webseite oder aus den
[Releases](../../releases/latest) laden, Steno in „Programme“ ziehen, öffnen – oder per Homebrew:
`brew install --cask thesimpleex/tap/steno`.

**Erster Start:** Steno im Ordner „Programme“ öffnen. macOS blockiert das beim ersten Mal, weil Steno keine kostenpflichtige Apple Developer ID hat. Apple hat die App also nicht
geprüft, und macOS überlässt dir die Entscheidung. So lässt du sie zu:

<img src="docs/first-launch-de.png" alt="Zeichnung der vier Schritte: Meldung mit Fertig schließen, in den Systemeinstellungen Datenschutz &amp; Sicherheit öffnen, auf Dennoch öffnen klicken, danach nochmals auf Dennoch öffnen" width="820">

1. Die Meldung mit **Fertig** oder **OK** schließen (je nach macOS-Version), nicht mit **In den Papierkorb legen**.
2. **Systemeinstellungen › Datenschutz & Sicherheit** öffnen.
3. Nach unten zu **Sicherheit** scrollen und neben dem Hinweis, dass Steno blockiert wurde, auf **Dennoch öffnen** klicken.
   Der Knopf steht dort nach Schritt 1 etwa eine Stunde lang; fehlt er, Steno noch einmal öffnen.
4. macOS fragt noch einmal nach: Jetzt **Dennoch öffnen** wählen, nicht **Fertig**, und mit dem Mac-Passwort oder Touch ID
   bestätigen.

Dieselben Schritte stehen auf der [Hilfeseite](https://www.majores.store/steno/de/open/). Gatekeeper, die Schutzfunktion
hinter der Meldung, bleibt dabei eingeschaltet, und Terminal-Befehle braucht es nicht. Den Rest erledigt der
Einrichtungsassistent.

Voraussetzung: Mac mit Apple-Chip (M1 oder neuer), macOS 14.2 oder neuer und 1,5 GB freier Speicher (2,2 GB für Whisper
Large v3 Turbo, rund 4 GB für das größte Modell).
