# 3MF Quick Look

Anteprime dei file `.3mf` nel Finder di macOS: miniature al posto dell'icona generica e anteprima 3D ruotabile con la barra spaziatrice.

*Quick Look thumbnails and an interactive 3D preview for `.3mf` files in the macOS Finder. Free and open source.*

## Cosa fa

- **Miniature** nelle finestre del Finder. Se il file contiene già un'immagine (Bambu Studio, OrcaSlicer, MakerWorld) viene usata quella; altrimenti il modello viene disegnato dalla geometria.
- **Anteprima 3D** con la barra spaziatrice: il modello si ruota e si ingrandisce con mouse o trackpad. In basso compaiono dimensioni e numero di triangoli.
- **Colori**: filamenti assegnati per oggetto o per parte nei progetti Bambu Studio / OrcaSlicer, e colori standard 3MF (`basematerials`, `colorgroup`). La pittura multicolore triangolo per triangolo è approssimata.
- Nessuna dipendenza esterna: Swift, SceneKit e un lettore ZIP/XML interno.

## Installazione

1. Scarica `3MF-Quick-Look.dmg` dalla pagina [Releases](../../releases/latest) e aprilo con un doppio clic.
2. Trascina **3MF Quick Look** sulla cartella **Applicazioni** nella finestra che si apre.
3. Apri l'app una volta dalla cartella Applicazioni: serve a registrare le estensioni. Poi puoi chiuderla.
4. Se le anteprime non compaiono, attiva le due estensioni in *Impostazioni di Sistema → Generali → Elementi login ed estensioni → Quick Look*.

L'app è firmata ma non notarizzata da Apple: al primo avvio macOS può bloccarla. In quel caso vai in *Impostazioni di Sistema → Privacy e sicurezza* e scegli *Apri comunque*.

Richiede macOS 13 o successivo.

## Limiti noti

- L'estensione è agganciata al tipo `com.bambulab.3mf`, quello che macOS assegna ai `.3mf` quando è installato Bambu Studio (l'app lo dichiara anche da sola se Bambu Studio manca). Se un altro programma registra un tipo diverso per `.3mf`, va aggiunto a `QLSupportedContentTypes` in `project.yml`.
- Modelli con XML oltre 400 MB (miniature) o 1,5 GB (anteprima) non vengono disegnati.

## Compilare dal sorgente

Servono Xcode e [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
xcodebuild -project ThreeMFQuickLook.xcodeproj -scheme ThreeMFQuickLook -configuration Release build
```

In `project.yml` sostituisci `DEVELOPMENT_TEAM` e `CODE_SIGN_IDENTITY` con i tuoi (oppure usa `CODE_SIGN_IDENTITY: "-"` per una firma locale).

## Licenza

MIT — vedi [LICENSE](LICENSE).
