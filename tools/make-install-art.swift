// Zeichnet, was Leute durch den ersten Start führt: den Hintergrund des DMG-Fensters und die Bilder fürs README.
// Die Wortlaute stammen aus macOS selbst. Aufruf: swift tools/make-install-art.swift
import AppKit
import SwiftUI

let ink = Color(red: 0.10, green: 0.095, blue: 0.09)
let quiet = Color(red: 0.40, green: 0.39, blue: 0.375)
let line = Color(red: 0.16, green: 0.13, blue: 0.08).opacity(0.14)
let well = Color(red: 0.16, green: 0.13, blue: 0.08).opacity(0.07)
let faint = Color(red: 0.16, green: 0.13, blue: 0.08).opacity(0.13)
let icon = NSImage(contentsOfFile: "Resources/AppIcon.icns") ?? NSImage()

struct Words {
    let tag, first, why, done, trash, notOpened, notVerified, trustworthy, settings, privacy, security, blocked, anyway, open: String
    let step1, step2, step3, step4: String
    /// Schritt 3 und 4 in einem, fürs DMG-Fenster.
    let last: String
}

let words: [String: Words] = [
    "en": Words(tag: "EN", first: "First launch", why: "macOS blocks it: Steno has no paid Apple Developer ID, so Apple hasn’t checked it.",
                done: "Done", trash: "Move to Trash", notOpened: "“Steno” Not Opened",
                notVerified: "Apple could not verify “Steno” is free of malware that may harm your Mac or compromise your privacy.",
                trustworthy: "Apple is not able to verify that it is free from malware that could harm your Mac or compromise your privacy. Don’t open this unless you are certain it is from a trustworthy source.",
                settings: "System Settings", privacy: "Privacy & Security", security: "Security",
                blocked: "“Steno” was blocked to protect your Mac.", anyway: "Open Anyway", open: "Open “Steno”?",
                step1: "Open Steno in your Applications folder. Click **Done** or **OK**, not Move to Trash.", step2: "Open System Settings › **Privacy & Security**.",
                step3: "Scroll down and click **Open Anyway**.", step4: "Click **Open Anyway** again and enter your password.",
                last: "Scroll down, click **Open Anyway**, then **Open Anyway** again."),
    "de": Words(tag: "DE", first: "Erster Start", why: "macOS blockiert ihn: ohne kostenpflichtige Apple Developer ID prüft Apple Steno nicht.",
                done: "Fertig", trash: "In den Papierkorb legen", notOpened: "„Steno“ nicht geöffnet",
                notVerified: "Apple konnte nicht überprüfen, ob „Steno“ frei von Schadsoftware ist, die deinen Mac beschädigen oder deine Privatsphäre verletzen kann.",
                trustworthy: "Apple kann nicht verifizieren, dass dieses Objekt keine Schadsoftware enthält, die deinen Mac beschädigen oder deine Privatsphäre verletzen könnte. Öffne es nicht, außer du bist sicher, dass die Quelle vertrauenswürdig ist.",
                settings: "Systemeinstellungen", privacy: "Datenschutz & Sicherheit", security: "Sicherheit",
                blocked: "„Steno“ wurde blockiert, um deinen Mac zu schützen.", anyway: "Dennoch öffnen", open: "„Steno“ öffnen?",
                step1: "Steno im Ordner „Programme“ öffnen. **Fertig** oder **OK** klicken, nicht den Papierkorb.", step2: "Systemeinstellungen › **Datenschutz & Sicherheit** öffnen.",
                step3: "Nach unten scrollen, **Dennoch öffnen** klicken.", step4: "Nochmals **Dennoch öffnen** klicken, Passwort eingeben.",
                last: "Unten auf **Dennoch öffnen** klicken, danach nochmals auf **Dennoch öffnen**."),
    "fr": Words(tag: "FR", first: "Premier lancement", why: "macOS le bloque : sans identifiant Apple Developer payant, Apple ne vérifie pas Steno.",
                done: "Terminé", trash: "Placer dans la corbeille", notOpened: "Élément « Steno » non ouvert",
                notVerified: "Apple n’a pas pu confirmer que « Steno » ne contenait pas de logiciel malveillant susceptible d’endommager votre Mac ou de porter atteinte à votre vie privée.",
                trustworthy: "Apple ne peut pas confirmer que l’élément ne contient pas de logiciel malveillant susceptible d’endommager votre Mac ou de porter atteinte à votre vie privée. Ne l’ouvrez que si vous avez la certitude qu’il provient d’une source de confiance.",
                settings: "Réglages Système", privacy: "Confidentialité et sécurité", security: "Sécurité",
                blocked: "« Steno » a été bloqué pour protéger votre Mac.", anyway: "Ouvrir quand même", open: "Ouvrir « Steno » ?",
                step1: "Ouvrez Steno dans le dossier Applications. Cliquez sur **Terminé** ou **OK**, pas sur la corbeille.", step2: "Ouvrez Réglages Système › **Confidentialité et sécurité**.",
                step3: "Faites défiler et cliquez sur **Ouvrir quand même**.", step4: "Cliquez encore sur **Ouvrir quand même** et saisissez votre mot de passe.",
                last: "En bas, cliquez sur **Ouvrir quand même**, puis encore sur **Ouvrir quand même**."),
]

// MARK: Bausteine

/// Ein angedeutetes Fenster.
struct Pane<Content: View>: View {
    var radius: CGFloat = 9
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background {  // der Schatten gehört zum Fenster, nicht zur Schrift darin
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.white).shadow(color: .black.opacity(0.10), radius: 7, y: 3)
            }
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(line, lineWidth: 1))
    }
}

struct Pointer: View {
    var size: CGFloat = 17
    var body: some View {
        Image(systemName: "cursorarrow").font(.system(size: size, weight: .semibold)).foregroundStyle(ink)
            .shadow(color: .white, radius: 0.5).shadow(color: .white, radius: 0.5).shadow(color: .white, radius: 1)
    }
}

struct Bar: View {
    let width: CGFloat
    var height: CGFloat = 5
    var body: some View { Capsule().fill(faint).frame(width: width, height: height) }
}

struct Hand: View {
    var size: CGFloat = 14
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Color(red: 0.0, green: 0.48, blue: 1.0)).frame(width: size, height: size)
            .overlay(Image(systemName: "hand.raised.fill").font(.system(size: size * 0.6)).foregroundStyle(.white))
    }
}

// MARK: Hintergrund des DMG-Fensters: ohne Worte im Bild, damit er in jeder Sprache stimmt

struct AlertSign: View {
    var body: some View {
        Pane {
            VStack(spacing: 7) {
                Image(nsImage: icon).resizable().frame(width: 26, height: 26)
                Bar(width: 62)
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(well).frame(width: 44, height: 17)
                        .overlay(Image(systemName: "trash").font(.system(size: 9, weight: .medium)).foregroundStyle(quiet))
                    RoundedRectangle(cornerRadius: 5).fill(ink).frame(width: 44, height: 17)
                        .overlay(Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
                }
            }
            .frame(width: 128, height: 84)
        }
        .overlay(alignment: .bottomTrailing) { Pointer().offset(x: -14, y: 5) }
    }
}

struct SettingsSign: View {
    var body: some View {
        Pane {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) { RoundedRectangle(cornerRadius: 3).fill(faint).frame(width: 11, height: 11); Bar(width: 28, height: 4) }
                    HStack(spacing: 5) { Hand(size: 13); Bar(width: 28, height: 4) }
                        .padding(.vertical, 4).padding(.horizontal, 5)
                        .background(ink.opacity(0.13), in: RoundedRectangle(cornerRadius: 5)).padding(.horizontal, -5)
                    HStack(spacing: 5) { RoundedRectangle(cornerRadius: 3).fill(faint).frame(width: 11, height: 11); Bar(width: 24, height: 4) }
                }
                .frame(width: 60, height: 84)
                .background(well.opacity(0.6))
                Spacer(minLength: 0)
                Image(systemName: "gearshape.fill").font(.system(size: 27)).foregroundStyle(faint)
                Spacer(minLength: 0)
            }
            .frame(width: 128, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .overlay(alignment: .leading) { Pointer().offset(x: 38, y: 9) }
    }
}

struct AnywaySign: View {
    var body: some View {
        Pane {
            VStack(alignment: .leading, spacing: 9) {
                Bar(width: 40)
                HStack(spacing: 6) {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                    Bar(width: 24)
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 5).fill(ink).frame(width: 40, height: 17)
                        .overlay(Image(systemName: "arrow.up.forward").font(.system(size: 8, weight: .bold)).foregroundStyle(.white))
                }
                .padding(6)
                .background(well, in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(9)
            .frame(width: 128, height: 84)
        }
        .overlay(alignment: .bottomTrailing) { Pointer().offset(x: -13, y: -7) }
    }
}

struct Background: View {
    /// Etwas höher als das Fenster (siehe make-dmg-template.py), damit unten nie die Fensterfarbe hervorschaut.
    static let size = CGSize(width: 880, height: 720)

    private func number(_ n: Int) -> some View {
        Text("\(n)").font(.system(size: 13, weight: .semibold, design: .serif)).foregroundStyle(ink)
            .frame(width: 22, height: 22).overlay(Circle().strokeBorder(ink, lineWidth: 1))
    }

    private func cell(_ text: String) -> some View {
        Text(.init(text)).font(.system(size: 11.5)).foregroundStyle(ink).lineSpacing(1.5)
            .frame(width: 174, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            // Steno liegt links, „Programme“ in der Mitte; der Pfeil verbindet beide.
            Image(systemName: "arrow.right").font(.system(size: 34, weight: .light)).foregroundStyle(ink)
                .position(x: 320, y: 98)
            Rectangle().fill(line).frame(width: 1, height: 116).position(x: 600, y: 106)
            Rectangle().fill(line).frame(width: 788, height: 1).position(x: 430, y: 206)

            Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 13) {
                GridRow {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(["en", "de", "fr"], id: \.self) { Text(words[$0]!.first) }
                    }
                    .font(.system(size: 17, weight: .semibold, design: .serif)).foregroundStyle(ink).padding(.top, 8)
                    ForEach(Array([AnyView(AlertSign()), AnyView(SettingsSign()), AnyView(AnywaySign())].enumerated()), id: \.offset) { n, sign in
                        HStack(alignment: .top, spacing: 8) { number(n + 1); sign }
                    }
                }
                .padding(.bottom, 4)
                ForEach(["en", "de", "fr"], id: \.self) { language in
                    let w = words[language]!
                    Rectangle().fill(line).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(w.tag).font(.system(size: 10, weight: .semibold)).foregroundStyle(quiet).frame(width: 18, alignment: .leading)
                            Text(w.why).font(.system(size: 11.5)).foregroundStyle(quiet).lineSpacing(1.5)
                                .frame(width: 180, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        }
                        cell(w.step1)
                        cell(w.step2)
                        cell(w.last)
                    }
                }
            }
            .frame(width: 788, alignment: .topLeading)
            .offset(x: 36, y: 224)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

/// Symbol der Verknüpfung zur Hilfeseite.
struct HelpIcon: View {
    var body: some View {
        Circle().fill(.white).overlay(Circle().strokeBorder(ink, lineWidth: 12))
            .overlay(Text("?").font(.system(size: 240, weight: .medium)).foregroundStyle(ink))
            .padding(56).frame(width: 512, height: 512)
    }
}

// MARK: README: dieselben Schritte mit den Worten von macOS

struct Guide: View {
    let w: Words

    private func button(_ title: String, primary: Bool = false) -> some View {
        Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(primary ? .white : ink)
            .frame(maxWidth: .infinity).frame(height: 27)
            .background(primary ? ink : well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func alert(_ title: String, _ text: String, _ buttons: some View) -> some View {
        Pane(radius: 13) {
            VStack(spacing: 10) {
                Image(nsImage: icon).resizable().frame(width: 46, height: 46)
                Text(title).font(.system(size: 13, weight: .bold)).multilineTextAlignment(.center)
                Text(text).font(.system(size: 11)).multilineTextAlignment(.center).lineSpacing(1).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                buttons
            }
            .foregroundStyle(ink).padding(16).frame(width: 238, height: 336)
        }
    }

    private var settings: some View {
        Pane(radius: 13) {
            VStack(alignment: .leading, spacing: 9) {
                Text(w.settings).font(.system(size: 12, weight: .semibold)).padding(.bottom, 4)
                ForEach([92, 70, 104] as [CGFloat], id: \.self) { row(Bar(width: $0), RoundedRectangle(cornerRadius: 5).fill(faint)) }
                HStack(spacing: 9) { Hand(size: 20); Text(w.privacy).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                    .padding(.vertical, 6).padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 7)).padding(.horizontal, -8)
                    .overlay(alignment: .bottomTrailing) { Pointer(size: 20).offset(x: -8, y: 10) }
                ForEach([80, 60] as [CGFloat], id: \.self) { row(Bar(width: $0), RoundedRectangle(cornerRadius: 5).fill(faint)) }
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink).padding(18).frame(width: 238, height: 336, alignment: .topLeading)
        }
    }

    private func row(_ bar: some View, _ symbol: some View) -> some View { HStack(spacing: 9) { symbol.frame(width: 20, height: 20); bar } }

    private var anyway: some View {
        Pane(radius: 13) {
            VStack(alignment: .leading, spacing: 11) {
                Bar(width: 150); Bar(width: 120)
                Rectangle().fill(line).frame(height: 1)
                Text(w.security).font(.system(size: 13, weight: .bold)).padding(.top, 4)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 9) {
                        Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                        Text(w.blocked).font(.system(size: 11.5)).lineSpacing(1).fixedSize(horizontal: false, vertical: true)
                    }
                    button(w.anyway, primary: true).overlay(alignment: .bottomTrailing) { Pointer(size: 20).offset(x: -10, y: 10) }
                }
                .padding(11).background(well, in: RoundedRectangle(cornerRadius: 9))
                Spacer(minLength: 0)
            }
            .foregroundStyle(ink).padding(18).frame(width: 238, height: 336, alignment: .topLeading)
        }
    }

    private func step(_ n: Int, _ text: String, _ picture: some View) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            picture
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("\(n)").font(.system(size: 20, weight: .semibold, design: .serif))
                Text(.init(text)).font(.system(size: 14)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(ink).frame(width: 238, alignment: .leading)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            step(1, w.step1, alert(w.notOpened, w.notVerified, VStack(spacing: 6) {
                button(w.done, primary: true).overlay(alignment: .bottomTrailing) { Pointer(size: 20).offset(x: -10, y: 10) }
                button(w.trash)
            }))
            step(2, w.step2, settings)
            step(3, w.step3, anyway)
            step(4, w.step4, alert(w.open, w.trustworthy, VStack(spacing: 6) {
                button(w.anyway, primary: true).overlay(alignment: .bottomTrailing) { Pointer(size: 20).offset(x: -10, y: 10) }
                button(w.trash)
                button(w.done)
            }))
        }
        .padding(36)
        .background(Color(red: 0.965, green: 0.961, blue: 0.953))
    }
}

@MainActor func render(_ view: some View, scale: CGFloat, to path: String) {
    let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
    renderer.scale = scale
    guard let image = renderer.cgImage else { fatalError("Rendern fehlgeschlagen: \(path)") }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

MainActor.assumeIsolated {
    let temp = NSTemporaryDirectory() + "steno-dmg-\(ProcessInfo.processInfo.processIdentifier)"
    render(Background(), scale: 1, to: temp + ".png")
    render(Background(), scale: 2, to: temp + "@2x.png")
    let tiff = Process()
    tiff.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
    tiff.arguments = ["-cathidpicheck", temp + ".png", temp + "@2x.png", "-out", "Resources/dmg/background.tiff"]
    try! tiff.run()
    tiff.waitUntilExit()
    for suffix in [".png", "@2x.png"] { try? FileManager.default.removeItem(atPath: temp + suffix) }

    // Eigene Symbole liegen in der Ressourcengabel der Datei; release.sh legt sie dort wieder hinein.
    render(HelpIcon(), scale: 1, to: temp + ".png")
    FileManager.default.createFile(atPath: temp + ".webloc", contents: Data())
    NSWorkspace.shared.setIcon(NSImage(contentsOfFile: temp + ".png"), forFile: temp + ".webloc")
    try! Data(contentsOf: URL(fileURLWithPath: temp + ".webloc/..namedfork/rsrc")).write(to: URL(fileURLWithPath: "Resources/dmg/help-icon.rsrc"))
    for suffix in [".png", ".webloc"] { try? FileManager.default.removeItem(atPath: temp + suffix) }

    for language in ["en", "de"] { render(Guide(w: words[language]!), scale: 2, to: "docs/first-launch-\(language).png") }
}
