#!/usr/bin/env python3
"""Baut Resources/dmg/template.dmg: das leere DMG mit fertigem Fenster, in das release.sh nur noch Steno.app legt.

Hintergrund und Layout müssen in demselben Volume entstanden sein, sonst zeigt der Finder den Hintergrund nicht. Deshalb
eine Vorlage statt einzelner Dateien; der Paketbau selbst braucht so weder den Finder noch Python-Pakete. Nur nötig, wenn
sich Fenster, Hintergrund (tools/make-install-art.swift) oder die Adresse der Hilfeseite ändern:

    python3 -m venv /tmp/dmg && /tmp/dmg/bin/pip install ds_store mac_alias
    /tmp/dmg/bin/python tools/make-dmg-template.py
"""
import os
import pathlib
import plistlib
import shutil
import subprocess
import tempfile

from ds_store import DSStore
from mac_alias import Alias, Bookmark

HELP_NAME = "Hilfe · Help · Aide.webloc"
HELP_URL = "https://www.majores.store/steno/start/"  # leitet nach der Sprache des Browsers weiter

art = pathlib.Path(__file__).resolve().parent.parent / "Resources/dmg"
mount = pathlib.Path("/Volumes/Steno")  # wie später beim Nutzer: Der Pfad steht mit im Verweis auf den Hintergrund
if mount.exists():
    raise SystemExit(f"{mount} ist schon eingehängt – erst auswerfen.")


def hdiutil(*arguments):
    subprocess.run(["hdiutil", *map(str, arguments)], check=True, capture_output=True)


with tempfile.TemporaryDirectory() as temp:
    image = pathlib.Path(temp) / "template.dmg"
    hdiutil("create", "-size", "200m", "-fs", "HFS+", "-volname", mount.name, image)  # leerer Platz kostet gepackt nichts
    hdiutil("attach", "-nobrowse", "-noautoopen", image)
    try:
        background = mount / ".background" / "background.tiff"
        background.parent.mkdir()
        shutil.copy(art / "background.tiff", background)
        os.symlink("/Applications", mount / "Applications")

        help_link = mount / HELP_NAME
        help_link.write_bytes(plistlib.dumps({"URL": HELP_URL}))
        shutil.copyfile(art / "help-icon.rsrc", f"{help_link}/..namedfork/rsrc")
        # Finder-Angaben: 0x0400 eigenes Symbol, 0x0010 Endung ausgeblendet
        info = (bytes(8) + (0x0410).to_bytes(2, "big") + bytes(22)).hex()
        subprocess.run(["xattr", "-wx", "com.apple.FinderInfo", info, help_link], check=True)

        with DSStore.open(str(mount / ".DS_Store"), "w+") as layout:
            layout["."]["vSrn"] = ("long", 1)
            layout["."]["bwsp"] = {
                "ShowStatusBar": False, "ShowToolbar": False, "ShowTabView": False, "ShowPathbar": False,
                "ShowSidebar": False, "ContainerShowSidebar": False, "PreviewPaneVisibility": False, "SidebarWidth": 0,
                # Unten Platz für Pfad- und Statusleiste: Wer sie im Finder eingeschaltet hat, sieht sie auch hier.
                "WindowBounds": "{{240, 120}, {860, 676}}",
            }
            layout["."]["icvp"] = {
                "viewOptionsVersion": 1, "backgroundType": 2,
                "backgroundImageAlias": Alias.for_file(str(background)).to_bytes(),
                "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
                "arrangeBy": "none", "iconSize": 96.0, "textSize": 13.0, "labelOnBottom": True,
                "showIconPreview": False, "showItemInfo": False, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
                "gridSpacing": 100.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
            }
            layout["."]["pBBk"] = Bookmark.for_file(str(background))
            layout["."]["icvl"] = ("type", b"icnv")
            layout["Steno.app"]["Iloc"] = (190, 94)
            layout["Applications"]["Iloc"] = (450, 94)
            layout[HELP_NAME]["Iloc"] = (730, 94)
            layout[".background"]["Iloc"] = (170, 1200)  # wer versteckte Dateien einblendet, sieht ihn nicht im Bild
    finally:
        hdiutil("detach", mount)
    hdiutil("convert", image, "-format", "UDZO", "-ov", "-o", art / "template.dmg")
print("Resources/dmg/template.dmg")
