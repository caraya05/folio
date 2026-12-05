import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { Documento.compartido.anadir(urls) }
    }
}

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var doc = Documento.compartido

    var body: some Scene {
        Window("Folio", id: "principal") {
            VistaPrincipal().environmentObject(doc)
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            ComandosAcercaDe()
            CommandGroup(replacing: .newItem) {
                Button("Abrir…") { doc.abrir() }.keyboardShortcut("o")
                Button("Añadir PDF o imágenes…") { doc.elegirParaAnadir() }.disabled(doc.pdf == nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Guardar") { doc.guardar() }.keyboardShortcut("s").disabled(doc.pdf == nil)
                Button("Guardar como…") { doc.guardarComo() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(doc.pdf == nil)
                Button("Guardar con contraseña…") { doc.guardarConContrasena() }.disabled(doc.pdf == nil)
                Divider()
                Button("Exportar como imágenes JPG…") { doc.exportarImagenes(png: false) }.disabled(doc.pdf == nil)
                Button("Exportar como imágenes PNG…") { doc.exportarImagenes(png: true) }.disabled(doc.pdf == nil)
            }
            CommandMenu("Herramientas") {
              Group {
                Button("Firmar…") { doc.pidiendoFirma = true }.keyboardShortcut("f", modifiers: [.command, .option])
                Button("Escribir texto…") { doc.escribirTexto() }.keyboardShortcut("t", modifiers: [.command, .option])
                Button("Fecha de hoy") { doc.empezarTexto(Documento.fechaDeHoy) }
                Divider()
                Button("Resaltar") { doc.marcar(.highlight) }.keyboardShortcut("h", modifiers: [.command, .control])
                Button("Subrayar") { doc.marcar(.underline) }.keyboardShortcut("u", modifiers: [.command, .control])
                Button("Tachar") { doc.marcar(.strikeOut) }
                Button("Añadir nota") { doc.elegir(nil); doc.modo = .nota }
                Button("Tapar datos") { doc.elegir(nil); doc.modo = .tapar }
                Divider()
                Button("Insertar página en blanco") { doc.paginaEnBlanco() }
                Button("Recortar márgenes") { doc.elegir(nil); doc.recortePendiente = nil; doc.modo = .recortar }
                Button("Números de página y marca de agua…") { doc.pidiendoSellos = true }
                Button("Reconocer texto (OCR)") { doc.reconocerTexto() }
              }
              .disabled(doc.pdf == nil)
            }
        }
    }
}
