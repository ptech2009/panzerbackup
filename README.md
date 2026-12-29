# 🛡️ Panzerbackup

**Bare-Metal-Backup für Linux und Proxmox VE — ein Backup ist eine Datei.**

Panzerbackup sichert ein laufendes System auf eine USB-Platte und stellt es im
Ernstfall mit demselben Skript von einem Linux-Live-USB auf eine leere Disk
wieder her. Kein Backup-Server, kein zusätzliches Werkzeug, kein manuelles
Entpacken.

```
Proxmox läuft  →  Backup erstellen  →  eine .pzb-Datei auf der Backup-Platte

Systemdisk defekt  →  neue Disk  →  Live-USB booten  →  Backup wiederherstellen
                   →  Datei wählen  →  Zieldisk wählen  →  Proxmox bootet wieder
```

> **Version 3.0.11 · Hinweis zu PVE-DR-Sicherungen vor Version 3.0.7**
>
> Versionen vor 3.0.7 konnten trotz gewählter GPG-Verschlüsselung eine
> unverschlüsselte `.pzb` schreiben. Behandle betroffene Dateien als
> vertraulich. Erstelle und prüfe eine neue verschlüsselte Sicherung.
> Das Update ändert bestehende Dateien nicht.
>
> Bei `od -An -tx1 -N4 -- "/Pfad/zur/Sicherung.pzb"` zeigt `28 b5 2f fd`
> einen direkten zstd-Datenstrom ohne äußere GPG-Verschlüsselung an.
> Andere Anfangsbytes allein belegen keine erfolgreiche Verschlüsselung.

Teste den vollständigen Restore auf separater Hardware. Die Anleitung steht in
[docs/DISASTER-RECOVERY-TEST.md](docs/DISASTER-RECOVERY-TEST.md).

---

## Zwei Betriebsarten, ein Programm

### RAW — universell

Sichert die komplette Systemdisk als Rohabbild: `dd → zstd → optional GPG`.
Funktioniert auf **jedem** Linux, unabhängig vom Dateisystem, und ist der
Fallback für alles, was PVE-DR nicht abdeckt.

Ein laufendes System liefert dabei ein absturzkonsistentes Abbild — so, als wäre
in dem Moment der Strom ausgefallen. Journaling-Dateisysteme kommen damit klar.

### PVE-DR — konsistent für Proxmox

Der eigentliche Fortschritt in Version 3. Statt stundenlang eine sich ändernde
Disk zu lesen:

```
VM kurz anhalten (Sekunden)  →  Momentaufnahme  →  VM sofort weiter
                             →  Momentaufnahme in Ruhe sichern
```

Erfasst wird der Systemdatenträger, jeder VM- und Container-Datenträger, die
Partitionstabelle, der Startbereich und die Proxmox-Konfiguration — alles in
**einer** `.pzb`-Datei.

| | RAW | PVE-DR |
|---|---|---|
| Läuft auf | jedem Linux | Proxmox VE |
| Gäste angehalten | gar nicht | Sekunden je Gast |
| Konsistenz Host | absturzkonsistent | absturzkonsistent (journalfähig) |
| Konsistenz Gäste | absturzkonsistent | Dateisystem-konsistent über den Gastagenten |
| Ergebnis | eine `.img.zst[.gpg]` | eine `.pzb` |
| Restore | Disk-Abbild zurückschreiben | Partitionen, LVM, Volumes, Startbereich |

---

## Support-Matrix

PVE-DR ist für Version 1 bewusst eng gefasst. Alles außerhalb dieser Liste führt
im Preflight zu **NICHT BEREIT** mit Verweis auf RAW — es gibt keine halbherzige
Unterstützung.

**Unterstützt**

- Proxmox VE, ein einzelner Knoten
- eine Systemdisk, GPT
- Root auf einem klassischen LVM-Volume
- Gast-Datenträger auf LVM-Thin in derselben Volume-Group
- UEFI mit `proxmox-boot-tool`, UEFI mit GRUB, UEFI mit systemd-boot, Legacy BIOS mit GRUB
- QEMU-VMs mit erreichbarem Gastagenten; gestoppte Gäste
- LXC-Container mit Datenträgern auf LVM-Thin

**Nicht unterstützt (→ RAW)**

- ZFS- oder BTRFS-Root, Root auf einer normalen Partition
- Verschlüsselung, Software-RAID oder Multipath zwischen Partition und LVM
- Volume-Group über mehrere Datenträger
- Gast-Datenträger auf NFS, CIFS, Ceph, ZFS oder Verzeichnis-Speicher
- LXC-Bind-Mounts und externe Mountpoints
- mehrere Thin-Pools
- Cluster-Knoten (Sicherung möglich, Wiederherstellung braucht Handarbeit — wird gemeldet)
- VMs mit `freeze-fs=0` (Aliase `freeze-fs-on-backup`, `guest-fsfreeze`), sofern kein
  Herunterfahren erlaubt wurde

---

## Installation

```bash
sudo mkdir -p /root/bin
sudo cp panzerbackup.sh /root/bin/panzerbackup.sh
sudo chown root:root /root/bin/panzerbackup.sh
sudo chmod 700 /root/bin/panzerbackup.sh
```

Die Backup-Platte braucht ein Dateisystem-Label, das `PANZERBACKUP` enthält.
Panzerbackup findet und mountet sie dann selbst.

Beim Einhängen kann Linux einige Minuten brauchen, um das Dateisystem
wiederherzustellen. Panzerbackup zeigt alle zehn Sekunden die Wartezeit an.
Mit **Strg+C** brichst du den Start ab. Lass die Platte angeschlossen,
bis der Einhängevorgang beendet ist. Falls Linux sie dabei noch eingehängt
hat, wirf sie vor dem Abziehen aus.

**Voraussetzungen:** `bash`, `dd`, `zstd`, `sha256sum`, `sfdisk`, `lvm2`;
für Verschlüsselung `gnupg`. Auf einem Live-System für den Restore fehlt davon
meist `lvm2` — Panzerbackup installiert dort fehlende Pakete selbst nach, ohne
zu fragen. Es genügt also, das Skript zu starten.

---

## Signierte Updates

Installiere einmalig eine vertrauenswürdige Kopie ab **v3.0.10**. Im Hauptmenü
steht die Skriptversion direkt über der Eingabe. Beim interaktiven Start prüft
Panzerbackup im Hintergrund, ob es ein neueres stabiles
[GitHub-Release](https://github.com/ptech2009/panzerbackup/releases/latest) gibt.
Mit `CHECK_UPDATES=no` lässt sich diese Abfrage abschalten. Kommandozeilenaufrufe
und Hintergrundjobs führen sie nie aus.

Mit **U** prüfst du manuell. Vergleiche die Versionen und den angezeigten
Installationspfad. Enter bricht ab. Mit **j** bestätigst du den Download von
`panzerbackup.sh` und `panzerbackup.sh.sig`. Benötigt werden `curl`, OpenSSH
mit `ssh-keygen -Y verify`, `flock` und Schreibrechte im Skriptverzeichnis.
Panzerbackup prüft die Signatur mit dem eingebauten öffentlichen Schlüssel für
dieses Projekt und diese Version. Zusätzlich prüft es Versionsangabe und
Bash-Syntax. Bei einem Fehler oder laufenden Backup oder Restore bleibt die
Skriptdatei unverändert.

Vor dem Austausch entsteht eine Kopie namens
`<Skript>.bak-<Version>-<Zeitstempel>`. Der lokale Dateiname, der Eigentümer
und die Zugriffsrechte bleiben beim atomaren Austausch erhalten. Starte das
Skript anschließend neu. Für eine Rückkehr zur vorherigen Version beende
Panzerbackup und kopiere die Sicherung zurück. Eigene Codeänderungen solltest
du separat aufbewahren.

Für neue Releases signieren die Maintainer das fertige Skript lokal mit
`RELEASE_SIGNING_KEY=/Pfad/zum/Schlüssel bash tools/sign-release.sh --sign`.
Skript und öffentliche `.sig` gehören in denselben Commit. Der Release-Workflow
prüft die Signatur und veröffentlicht beide Dateien. Den privaten Schlüssel
außerhalb des Repositorys aufbewahren und gesondert sichern.

## Bedienung

Ohne Argumente startet ein Menü. Mehr muss man nicht kennen:

```
1) Backup erstellen
2) Backup wiederherstellen
3) Backup prüfen
4) Status / Fortschritt
5) Log anzeigen

E) Erweiterte Optionen
U) Update prüfen und installieren
0) Beenden
```

Das Hauptmenü und **4** zeigen den laufenden oder letzten Status in der
beim Öffnen gewählten Sprache. Du kannst einen auf Deutsch gestarteten
Lauf auch auf Englisch verfolgen und umgekehrt. Die Logzeilen darunter
bleiben im Original.

Auf einem Proxmox-Host fragt „Backup erstellen" nur noch, welche Art:

```
1) Proxmox Disaster-Recovery Backup
2) Klassisches RAW-Backup
3) Nur prüfen, ob Proxmox gesichert werden kann
```

Beim Wiederherstellen und Prüfen erkennt Panzerbackup selbst, ob eine Datei ein
RAW-Abbild oder ein PVE-DR-Backup ist. Nach Volume-Groups, Thin-Pools,
Mountpunkten oder Bootloadern wird nie gefragt — das wird erkannt.

### Für Automatisierung

```bash
panzerbackup.sh backup --mode pve-dr                   # sichern
panzerbackup.sh backup --mode pve-dr --dry-run         # nur prüfen, ändert nichts
panzerbackup.sh backup --mode raw --encrypt --passfile /root/.pb-pass
panzerbackup.sh verify                                 # letzte Sicherung prüfen
panzerbackup.sh verify --passfile /root/.pb-pass       # mit Passphrase aus Datei
panzerbackup.sh restore --dry-run                      # Plan zeigen, nichts schreiben
panzerbackup.sh restore --target /dev/sdX --passfile …
panzerbackup.sh status | log | stop | diag
```

Der Rückgabewert von `--dry-run` ist `0` für bereit und `1` für nicht bereit —
brauchbar für Überwachung.

Ein automatisches Herunterfahren von Gästen passiert **nie** von selbst. Es
braucht `PVE_DR_ALLOW_SHUTDOWN=1`, und auch dann nur für Gäste, bei denen das
Anhalten der Dateisysteme abgeschaltet ist.

---

## Preflight: im Zweifel Nein

Vor jeder Proxmox-Sicherung prüft Panzerbackup das System und sagt im
Zweifelsfall ab. Ein „BEREIT" bedeutet, dass jeder Datenbereich zugeordnet
werden konnte — nicht nur, dass nichts aufgefallen ist.

```
  System:                unterstützt (Proxmox VE 9.2.11)
  Virtuelle Maschinen:   7 geprüft
  Container:             0 geprüft
  Momentaufnahme:        möglich
  Speicherpool:          ausreichend
  Backup-Ziel:           ausreichend (3,9TiB frei)

Ergebnis: NICHT BEREIT

Es wurde 1 Problem gefunden:

  - VM 105 kann nicht konsistent gesichert werden
```

Jeder Befund nennt **Grund**, **Lösung** und den technischen Hintergrund. Mit
`[D]` gibt es den vollständigen technischen Bericht.

Geprüft werden unter anderem: Proxmox-Version, Systemdisk, Partitionierung,
Startverfahren, PV/VG/Root-LV/Thin-Pool, alle Gast-Datenträger, vorhandene
Sicherungspunkte und VM-Zustandsabbilder, **unbekannte Logical Volumes**,
Gastagent, `freeze-fs`-Einstellung, Bind-Mounts, fremde Speicher,
Thin-Pool-Belegung und -Metadaten, freier Platz in der Volume-Group für die
Momentaufnahme und Platz auf dem Backup-Ziel.

---

## Schutz beim Aufräumen und Wiederherstellen

Für einen Restore wählst du eine inaktive Zieldisk im Menü oder mit `--target`.
Hänge vorher alle Partitionen des Ziels aus und deaktiviere dessen aktive
Gerätezuordnungen. Prüfe genau, welche Disk überschrieben werden soll.
Bei PVE-DR liest Panzerbackup vor dem ersten Schreibzugriff den vollständigen
Datenstrom und prüft Prüfsummen, Volume-Namen und Größen. Plane dafür einen
zusätzlichen Lesedurchlauf ein.

### Platz für ein neues Backup

Die Bereinigung startet erst beim Erstellen einer Sicherung. Einhängen,
Statusanzeige, Diagnose und Dry-Run löschen keine Sicherungsdateien.
RAW und PVE-DR verwenden `zstd` (Standardstufe 6). Der Platzbedarf ist
eine Schätzung einschließlich Reserve.

1. **Gesamtkapazität prüfen.** Wäre schon das leere Zieldateisystem zu
   klein, bricht Panzerbackup vor jeder Dateilöschung ab.
2. **Abgebrochene Sicherungen aufräumen.** Beim Stoppen mit `S` entfernt
   der laufende Prozess seine Teildateien. Nach einem harten Abbruch
   bereinigt der nächste Lauf passende `.part`-Dateien und verwaiste
   Prüfsummen und Partitionstabellen der Serie ohne 24 Stunden Wartezeit.
3. **Bei Platzmangel das älteste Backup entfernen.** Nach jeder Sicherung
   samt zugehörigen Metadaten misst Panzerbackup den freien Platz erneut.
   Es berücksichtigt nur Sicherungen derselben Serie und desselben Typs,
   die älter als die letzte bestätigte Sicherung `LATEST_OK` sind.
   Diese bleibt geschützt. Fehlt der Link oder gehört er zu einer anderen
   Serie oder einem anderen Typ, bleiben die fertigen Sicherungen erhalten.

Für eine Serie kannst du einen festen Namen wie `rechner` verwenden. Das
Skript ergänzt den Zeitstempel selbst. Auch `rechner-20122026` und
`rechner-24122026` zählen bei der Platzprüfung als eine Serie, wenn das
Datum am Ende (`-TTMMJJJJ` oder `_TTMMJJJJ`) jeweils dem Sicherungstag
entspricht.

**Fremde Dateien nur mit Zustimmung.** Fehlt Platz und gibt es noch kein
Panzerbackup auf der Platte, zeigt das Skript im Terminal einen Vorschlag
mit Dateipfaden und belegtem Platz an. Es wählt die ältesten regulären
Dateien direkt am Einhängepunkt zuerst. Ordner wie `timeshift`, versteckte
Dateien, Links und Panzerbackup-Dateien sind ausgenommen. Reicht die Auswahl
nicht, erfolgt keine Löschung. **Enter bedeutet Nein.** Nur die angezeigten
Dateien dürfen nach Bestätigung endgültig gelöscht werden. Ohne Terminal
bleiben fremde Dateien erhalten.

`AUTO_DELETE_OLDEST=0` schaltet die Platzbereinigung für fertige Backups
und den Löschvorschlag aus. Die Bereinigung abgebrochener Läufe und die
Aufbewahrungsregeln nach erfolgreicher Sicherung bleiben aktiv.

## Verschlüsselung

Optional AES-256 über GnuPG. Die ganze `.pzb` wird als ein Strom verschlüsselt —
die Passphrase wird einmal abgefragt.

Die Passphrase erreicht `gpg` über eine Datei in `/run/panzerbackup` mit Modus
`0600` auf einem tmpfs. Sie steht **nie** in der Kommandozeile, ist damit nicht
in `ps` sichtbar und wird nirgends von einer Shell interpretiert. Sonderzeichen
funktionieren vollständig — geprüft mit Anführungszeichen, `$`, Backticks,
Kommandosubstitution, Backslash, `;`, `&&`, `!`, `#`, Tabulatoren und Umlauten.

> **Sicherheitshinweis zu Versionen bis 2.7.0:** dort wurde die Passphrase in
> einen `bash -c`-String eingesetzt. Sie war dadurch für jeden lokalen Benutzer
> in `ps auxww` lesbar, und eine Passphrase mit `` ` `` oder `$(…)` wurde
> ausgeführt. Wer eine ältere Version einsetzt, sollte aktualisieren und die
> Passphrase wechseln. Das Dateiformat ist unverändert; alte Backups bleiben
> lesbar.

---

## Sicherheitsvorkehrungen

- Live-Medium, Backup-Platte und die Disk, von der das Skript läuft, sind als
  Wiederherstellungsziel gesperrt.
- Auf ein laufendes System wird nicht zurückgeschrieben.
- Eine zu kleine Zieldisk führt zum Abbruch, **bevor** irgendetwas partitioniert wird.
- Momentaufnahmen von Panzerbackup tragen eine eindeutige LVM-Markierung.
  Aufgeräumt wird ausschließlich darüber — ein Proxmox-eigener Sicherungspunkt
  kann nicht getroffen werden.
- Ein unabhängiger Wächter gibt angehaltene Gäste auch dann frei, wenn der
  Sicherungsvorgang abstürzt oder hart beendet wird.
- Läuft der Thin-Pool oder der Momentaufnahme-Bereich voll, bricht die Sicherung
  kontrolliert ab: Gäste werden freigegeben, eigene Momentaufnahmen entfernt,
  `LATEST_OK` nicht gesetzt.
- `panzerbackup.sh diag` erzeugt einen Diagnosebericht, aus dem Kennwörter,
  Tokens, Cloud-Init-Zugangsdaten, `sshkeys` und private Schlüssel **vor** dem
  Schreiben entfernt werden. `/etc/pve/priv` wird nie gelesen.

---

## Prüfen

```bash
panzerbackup.sh verify
```

Für ein PVE-DR-Backup wird der komplette Strom gelesen und geprüft: Format,
Version, jeder Bestandteil einzeln gegen seine Prüfsumme, die Prüfsummenliste,
die angekündigte Anzahl und Gesamtgröße sowie der Abschluss.

Ein Erfolg bedeutet: **strukturell vollständig und byteweise unversehrt.**
Er bedeutet ausdrücklich nicht „startet garantiert" — das bestätigt nur ein
echter Restore-Test.

---

## Tests

```bash
./tests/run-tests.sh              # ohne root, ohne echte Datenträger
./tests/run-tests.sh startup      # Start, Einhängen und Abbruch mit Strg+C
./tests/run-tests.sh space        # Platzbedarf, Bereinigung und Rückfragen
bash tests/restore-safety.sh      # Verschlüsselung, Restore und Stopp der Worker
./tests/run-tests.sh container    # einzelne Gruppe
sudo ./tests/requires-root/lvm-thin.sh   # echte LVM-/Thin-Pool-Tests auf Loop-Geräten
```

Der Test mit root legt eine eigene Volume-Group auf einer temporären Loop-Datei
an und fasst kein vorhandenes Gerät an. Er weist unter anderem nach, dass das
sparsame Zurückschreiben einen Thin-Pool nicht vollständig belegt.

---

## Bekannte Einschränkungen

- **Der vollständige Bare-Metal-Restore (echtes PVE sichern → auf leere Disk
  zurückspielen → booten) sollte einmal in deiner Umgebung durchlaufen werden,
  bevor du dich im Ernstfall darauf verlässt.** Die riskanteste Einzelmechanik —
  der Sparse-Thin-Restore — ist auf echtem LVM nachgewiesen; die Kette als
  Ganzes bestätigt aber erst dein eigener Restore-Test.
- Die Snapshot-Historie von Proxmox wird nicht mitgesichert. Wiederhergestellt
  wird der jeweils aktuelle Stand jedes Gastes. Beim ersten Start räumt ein
  einmaliger Dienst die verwaisten Verweise mit Proxmox' eigenen Mitteln auf.
- Die Zieldisk muss mindestens so groß sein wie die ursprüngliche. Zusätzlicher
  Platz bleibt zunächst ungenutzt.
- Ein Thin-Volume wird in voller logischer Größe **gelesen**. Nicht belegte
  Blöcke liefern Nullen und komprimieren auf fast nichts — die Sicherungsdatei
  bleibt klein, die Lesezeit richtet sich aber nach der logischen Größe.
- Gastagent-Freeze erzeugt Dateisystem-Konsistenz, nicht automatisch
  Anwendungskonsistenz. Datenbanken mit eigenen Anforderungen brauchen weiterhin
  ihr eigenes Sicherungsverfahren.
- Hardwareunterschiede beim Restore (andere Netzwerkkartennamen, anderer
  Controller) werden nicht automatisch aufgelöst.
- LXC ist vollständig implementiert, konnte aber gegen kein reales System
  geprüft werden — auf dem Referenzhost gibt es keine Container.

---

## Dokumentation

- [Das `.pzb`-Format](docs/PZB-FORMAT.md)
- [Abnahmetest für die Wiederherstellung](docs/DISASTER-RECOVERY-TEST.md)
- [CHANGELOG](CHANGELOG.md)

## Lizenz

Siehe [LICENSE](LICENSE).
