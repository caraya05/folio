import SwiftUI
import AppKit
import PDFKit
import Quartz
import Vision
import UniformTypeIdentifiers

/// Qué hace un clic en la página.
enum Modo: Equatable {
    case normal, firma, texto, nota, tapar, recortar
}

@MainActor
final class Documento: ObservableObject {
    static let compartido = Documento()

    @Published var pdf: PDFDocument?
    @Published var url: URL?
    @Published var seleccion: Set<Int> = []
    @Published var actual = 0
    @Published var version = 0
    @Published var cambios = false

    @Published var modo: Modo = .normal
    /// Lo elegido en la página: una firma, un texto, una nota, un resaltado…
    @Published var elegida: PDFAnnotation?
    @Published var pidiendoFirma = false
    @Published var pidiendoSellos = false
    /// Texto que se pondrá con el próximo clic (modo texto).
    @Published var textoPendiente = ""
    /// Zona marcada para recortar, a la espera de confirmar.
    @Published var recortePendiente: (pagina: PDFPage, rect: CGRect)?
    /// Trabajo largo en marcha (OCR…), con su progreso.
    @Published var trabajando: String?

    // Búsqueda
    @Published var busqueda = ""
    @Published var resultados: [PDFSelection] = []
    @Published var resultadoActual = 0

    // Firmas guardadas
    @Published var firmas: [URL] = []
    @Published var firma: NSImage?

    /// Deshacer y rehacer (lo pone la ventana).
    var deshacer: UndoManager?
    /// La vista del PDF (para leer el texto seleccionado).
    weak var vista: VistaPDF?

    let carpetaFirmas: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Folio", isDirectory: true)
        let firmas = dir.appendingPathComponent("Firmas", isDirectory: true)
        try? FileManager.default.createDirectory(at: firmas, withIntermediateDirectories: true)
        // Antes había una sola firma: se pasa a la carpeta de firmas.
        let vieja = dir.appendingPathComponent("firma.png")
        if FileManager.default.fileExists(atPath: vieja.path) {
            try? FileManager.default.moveItem(at: vieja, to: firmas.appendingPathComponent("firma.png"))
        }
        return firmas
    }()

    init() { cargarFirmas() }

    var paginas: Int { pdf?.pageCount ?? 0 }
    var nombre: String { url?.deletingPathExtension().lastPathComponent ?? "Documento nuevo" }
    var elegidas: [Int] { seleccion.isEmpty ? [actual] : seleccion.sorted() }
    /// Páginas sobre las que actúan exportar y OCR: las elegidas si hay varias, si no todas.
    var paginasDeTrabajo: [Int] { seleccion.count > 1 ? seleccion.sorted() : Array(0..<paginas) }

    func cambio() {
        version += 1
        cambios = true
    }

    // MARK: Deshacer

    /// Una foto del documento: qué páginas, en qué orden, giradas y recortadas cómo, y con qué anotaciones.
    struct Foto {
        var paginas: [PDFPage]
        var rotaciones: [Int]
        var recortes: [CGRect]
        var anotaciones: [[(PDFAnnotation, CGRect, String?, String?)]]
    }

    func foto() -> Foto? {
        guard let pdf else { return nil }
        var f = Foto(paginas: [], rotaciones: [], recortes: [], anotaciones: [])
        for i in 0..<pdf.pageCount {
            guard let p = pdf.page(at: i) else { continue }
            f.paginas.append(p)
            f.rotaciones.append(p.rotation)
            f.recortes.append(p.bounds(for: .cropBox))
            f.anotaciones.append(p.annotations.map { a in (a, a.bounds, a.contents, (a as? AnotacionTexto)?.texto) })
        }
        return f
    }

    private func restaurar(_ f: Foto) {
        guard let pdf else { return }
        elegir(nil)
        while pdf.pageCount > 0 { pdf.removePage(at: pdf.pageCount - 1) }
        for (i, p) in f.paginas.enumerated() {
            pdf.insert(p, at: i)
            p.rotation = f.rotaciones[i]
            p.setBounds(f.recortes[i], for: .cropBox)
            let deseadas = f.anotaciones[i]
            for a in p.annotations where !deseadas.contains(where: { $0.0 === a }) { p.removeAnnotation(a) }
            for (a, r, contenido, texto) in deseadas {
                if !p.annotations.contains(where: { $0 === a }) { p.addAnnotation(a) }
                if let t = a as? AnotacionTexto, let texto { t.texto = texto }
                a.bounds = r
                if a.esNota { a.contents = contenido }
            }
        }
        actual = min(actual, max(pdf.pageCount - 1, 0))
        seleccion = []
        cambio()
        if busqueda.count >= 2 { buscar() }
    }

    /// Guarda cómo está todo antes de un cambio, para poder deshacerlo.
    func registrar(_ accion: String, foto: Foto? = nil) {
        guard let um = deshacer, let f = foto ?? self.foto() else { return }
        um.registerUndo(withTarget: self) { d in MainActor.assumeIsolated { d.volver(a: f, accion) } }
        um.setActionName(accion)
    }

    private func volver(a f: Foto, _ accion: String) {
        if let ahora = foto(), let um = deshacer {
            um.registerUndo(withTarget: self) { d in MainActor.assumeIsolated { d.volver(a: ahora, accion) } }
            um.setActionName(accion)
        }
        restaurar(f)
    }

    // MARK: Abrir y añadir

    func abrir() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.pdf, .image]
        p.message = "Elige uno o varios PDF o imágenes. Si eliges varios, se unirán en uno."
        guard p.runModal() == .OK else { return }
        if pdf != nil, cambios,
           !confirmar("¿Abrir sin guardar?", "Perderás los cambios de «\(nombre)».", boton: "Abrir sin guardar") { return }
        pdf = nil
        url = nil
        elegida = nil
        modo = .normal
        limpiarBusqueda()
        deshacer?.removeAllActions()
        anadir(p.urls)
        cambios = p.urls.count > 1
    }

    func elegirParaAnadir() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.pdf, .image]
        p.prompt = "Añadir al final"
        if p.runModal() == .OK { anadir(p.urls) }
    }

    func anadir(_ urls: [URL]) {
        let doc = pdf ?? PDFDocument()
        let eraNuevo = pdf == nil
        let antes = eraNuevo ? nil : foto()
        let paginasAntes = doc.pageCount
        for u in urls {
            let tipo = (try? u.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            if tipo?.conforms(to: .pdf) == true, let otro = PDFDocument(url: u) {
                if otro.isLocked && !desbloquear(otro, nombre: u.lastPathComponent) { continue }
                for i in 0..<otro.pageCount {
                    if let pg = otro.page(at: i)?.copy() as? PDFPage { doc.insert(pg, at: doc.pageCount) }
                }
                if eraNuevo && url == nil && urls.count == 1 { url = u }
            } else if tipo?.conforms(to: .image) == true, let img = NSImage(contentsOf: u),
                      let pg = PDFPage(image: img) {
                doc.insert(pg, at: doc.pageCount)
            }
        }
        if doc.pageCount == paginasAntes { return }
        if let antes { registrar("Añadir páginas", foto: antes) }
        pdf = doc
        if !eraNuevo || urls.count > 1 || url == nil { cambio() } else { version += 1 }
    }

    /// Pide la contraseña de un PDF protegido. Al guardarlo después, se guarda sin contraseña.
    private func desbloquear(_ doc: PDFDocument, nombre: String) -> Bool {
        var aviso = "Escribe la contraseña para abrirlo. Si luego lo guardas, se guardará sin contraseña (puedes ponerle otra con «Guardar con contraseña…»)."
        while true {
            let a = NSAlert()
            a.messageText = "«\(nombre)» tiene contraseña"
            a.informativeText = aviso
            let campo = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            a.accessoryView = campo
            a.addButton(withTitle: "Abrir")
            a.addButton(withTitle: "Cancelar")
            a.window.initialFirstResponder = campo
            guard a.runModal() == .alertFirstButtonReturn else { return false }
            if doc.unlock(withPassword: campo.stringValue) { return true }
            aviso = "La contraseña no es correcta. Inténtalo otra vez."
        }
    }

    // MARK: Páginas

    func rotar() {
        guard let pdf else { return }
        registrar("Girar")
        for i in elegidas { if let p = pdf.page(at: i) { p.rotation = (p.rotation + 90) % 360 } }
        cambio()
    }

    func borrar() {
        guard let pdf else { return }
        let ids = elegidas
        if ids.count >= pdf.pageCount {
            avisar("No puedes borrar todas las páginas", "Un PDF necesita al menos una página.")
            return
        }
        registrar(ids.count == 1 ? "Borrar página" : "Borrar páginas")
        elegir(nil)
        for i in ids.sorted(by: >) { pdf.removePage(at: i) }
        seleccion = []
        actual = min(actual, pdf.pageCount - 1)
        cambio()
    }

    func mover(desde: Int, hasta: Int) {
        guard let pdf, desde != hasta, let p = pdf.page(at: desde) else { return }
        registrar("Mover página")
        pdf.removePage(at: desde)
        pdf.insert(p, at: min(hasta, pdf.pageCount))
        seleccion = [hasta]
        actual = hasta
        cambio()
    }

    func tocar(_ i: Int) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if seleccion.contains(i) { seleccion.remove(i) } else { seleccion.insert(i) }
        } else if mods.contains(.shift), let ancla = seleccion.min() ?? Optional(actual) {
            seleccion = Set(min(ancla, i)...max(ancla, i))
        } else {
            seleccion = [i]
        }
        actual = i
    }

    /// Página en blanco del mismo tamaño, justo después de la actual.
    func paginaEnBlanco() {
        guard let pdf else { return }
        registrar("Página en blanco")
        let tamano = pdf.page(at: actual)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 595, height: 842)
        let p = PDFPage()
        p.setBounds(CGRect(origin: .zero, size: tamano.size), for: .mediaBox)
        p.setBounds(CGRect(origin: .zero, size: tamano.size), for: .cropBox)
        let donde = min(actual + 1, pdf.pageCount)
        pdf.insert(p, at: donde)
        actual = donde
        seleccion = [donde]
        cambio()
    }

    func recortar(todas: Bool) {
        guard let pdf, let (pagina, rect) = recortePendiente else { return }
        registrar("Recortar")
        let paginas = todas ? (0..<pdf.pageCount).compactMap { pdf.page(at: $0) } : [pagina]
        for p in paginas {
            let r = rect.intersection(p.bounds(for: .mediaBox))
            if r.width > 10, r.height > 10 { p.setBounds(r, for: .cropBox) }
        }
        recortePendiente = nil
        modo = .normal
        cambio()
    }

    func quitarRecorte() {
        guard let pdf else { return }
        registrar("Quitar recorte")
        for i in elegidas { if let p = pdf.page(at: i) { p.setBounds(p.bounds(for: .mediaBox), for: .cropBox) } }
        cambio()
    }

    // MARK: Elegir, mover y borrar lo que hay en la página

    func elegir(_ a: PDFAnnotation?) {
        if elegida === a { return }
        elegida = a
        version += 1
    }

    func borrarElegida() {
        guard let a = elegida, let p = a.page else { return }
        registrar("Borrar \(a.nombreParaUsuario.lowercased())")
        p.removeAnnotation(a)
        elegida = nil
        cambio()
    }

    /// Doble clic o «Editar»: cambia el texto de un texto o de una nota.
    func editarElegida() {
        guard let a = elegida else { return }
        if let t = a as? AnotacionTexto {
            guard let nuevo = pedirTexto("Cambiar el texto", inicial: t.texto), !nuevo.isEmpty else { return }
            registrar("Cambiar texto")
            t.cambiar(nuevo)
            cambio()
        } else if a.esNota {
            guard let nuevo = pedirTexto("Cambiar la nota", inicial: a.contents ?? "", largo: true) else { return }
            registrar("Cambiar nota")
            a.contents = nuevo
            cambio()
        }
    }

    func pedirTexto(_ titulo: String, inicial: String = "", largo: Bool = false) -> String? {
        let a = NSAlert()
        a.messageText = titulo
        let campo = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: largo ? 80 : 24))
        campo.stringValue = inicial
        if largo { campo.usesSingleLineMode = false; campo.cell?.wraps = true }
        a.accessoryView = campo
        a.addButton(withTitle: "Aceptar")
        a.addButton(withTitle: "Cancelar")
        a.window.initialFirstResponder = campo
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return campo.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Poner cosas en la página (lo llama la vista con el clic)

    func clic(en pagina: PDFPage, punto: CGPoint) {
        guard let pdf else { return }
        switch modo {
        case .firma:
            guard let firma, let cg = firma.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            registrar("Poner firma")
            let caja = pagina.bounds(for: .cropBox)
            let ancho = min(180, caja.width * 0.4)
            let alto = ancho * firma.size.height / max(firma.size.width, 1)
            poner(AnotacionFirma(imagen: cg, bounds: CGRect(x: punto.x - ancho / 2, y: punto.y - alto / 2, width: ancho, height: alto)), en: pagina)
        case .texto:
            guard !textoPendiente.isEmpty else { return }
            registrar("Poner texto")
            poner(AnotacionTexto(texto: textoPendiente, en: punto, tamano: 12), en: pagina)
        case .nota:
            modo = .normal
            guard let texto = pedirTexto("Escribe la nota", largo: true), !texto.isEmpty else { return }
            registrar("Poner nota")
            let n = PDFAnnotation(bounds: CGRect(x: punto.x - 10, y: punto.y - 10, width: 20, height: 20), forType: .text, withProperties: nil)
            n.contents = texto
            n.color = .systemYellow
            n.iconType = .comment
            poner(n, en: pagina)
        default:
            return
        }
        actual = pdf.index(for: pagina)
    }

    private func poner(_ a: PDFAnnotation, en pagina: PDFPage) {
        pagina.addAnnotation(a)
        modo = .normal
        elegir(a)
        cambio()
    }

    /// Zona arrastrada en modo tapar.
    func tapar(_ rect: CGRect, en pagina: PDFPage) {
        guard rect.width > 3, rect.height > 3 else { return }
        registrar("Tapar")
        pagina.addAnnotation(AnotacionTapa(bounds: rect))
        cambio()
    }

    func empezarTexto(_ t: String) {
        guard pdf != nil, !t.isEmpty else { return }
        textoPendiente = t
        elegir(nil)
        modo = .texto
    }

    func escribirTexto() {
        guard let t = pedirTexto("¿Qué quieres escribir?"), !t.isEmpty else { return }
        empezarTexto(t)
    }

    static var fechaDeHoy: String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy"
        return f.string(from: Date())
    }

    // MARK: Resaltar, subrayar, tachar

    func marcar(_ tipo: PDFAnnotationSubtype) {
        guard let sel = vista?.currentSelection, !(sel.string ?? "").isEmpty else {
            avisar("Selecciona primero el texto", "Arrastra sobre el texto de la página para elegirlo y vuelve a pulsar.")
            return
        }
        registrar(tipo == .highlight ? "Resaltar" : tipo == .underline ? "Subrayar" : "Tachar")
        for linea in sel.selectionsByLine() {
            for p in linea.pages {
                let r = linea.bounds(for: p)
                guard r.width > 0, r.height > 0 else { continue }
                let a = PDFAnnotation(bounds: r, forType: tipo, withProperties: nil)
                a.color = tipo == .highlight ? NSColor.systemYellow.withAlphaComponent(0.45)
                    : tipo == .underline ? .systemBlue : .systemRed
                // Puntos relativos a la caja, en el orden que pide el formato PDF.
                a.quadrilateralPoints = [NSValue(point: NSPoint(x: 0, y: r.height)), NSValue(point: NSPoint(x: r.width, y: r.height)),
                                         NSValue(point: NSPoint(x: 0, y: 0)), NSValue(point: NSPoint(x: r.width, y: 0))]
                p.addAnnotation(a)
            }
        }
        vista?.clearSelection()
        cambio()
    }

    // MARK: Buscar

    func buscar() {
        guard let pdf, busqueda.count >= 2 else { limpiarBusqueda(); return }
        resultados = pdf.findString(busqueda, withOptions: [.caseInsensitive, .diacriticInsensitive])
        resultadoActual = 0
        irAResultado()
    }

    func limpiarBusqueda() {
        guard !resultados.isEmpty else { return }
        resultados = []
        resultadoActual = 0
        version += 1
    }

    func siguienteResultado(_ paso: Int) {
        guard !resultados.isEmpty else { return }
        resultadoActual = (resultadoActual + paso + resultados.count) % resultados.count
        irAResultado()
    }

    private func irAResultado() {
        if let pdf, resultados.indices.contains(resultadoActual), let p = resultados[resultadoActual].pages.first {
            actual = pdf.index(for: p)
        }
        version += 1
    }

    // MARK: Firmas guardadas

    func cargarFirmas() {
        let fm = FileManager.default
        firmas = ((try? fm.contentsOfDirectory(at: carpetaFirmas, includingPropertiesForKeys: [.creationDateKey])) ?? [])
            .filter { $0.pathExtension == "png" }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return a > b
            }
    }

    /// Guarda una firma nueva y la deja lista para ponerla.
    func guardarFirma(_ img: NSImage) {
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: carpetaFirmas.appendingPathComponent(UUID().uuidString + ".png"))
        }
        cargarFirmas()
        usarFirma(img)
    }

    func usarFirma(_ img: NSImage) {
        firma = img
        elegir(nil)
        modo = .firma
    }

    func borrarFirmaGuardada(_ u: URL) {
        try? FileManager.default.removeItem(at: u)
        cargarFirmas()
    }

    // MARK: Números de página y marca de agua

    func ponerSellos(numeros: Bool, formato: Int, posicion: Int, marca: Bool, textoMarca: String, opacidad: Double) {
        guard let pdf else { return }
        registrar("Números y marca de agua")
        for i in 0..<pdf.pageCount {
            guard let p = pdf.page(at: i) else { continue }
            for a in p.annotations where a is AnotacionSello { p.removeAnnotation(a) }
            let caja = p.bounds(for: .cropBox)
            if numeros {
                let ancho: CGFloat = 120, alto: CGFloat = 20, margen: CGFloat = 18
                let x: CGFloat = posicion == 0 ? caja.midX - ancho / 2 : caja.maxX - ancho - margen + 40
                let y: CGFloat = posicion == 2 ? caja.maxY - margen - alto : caja.minY + margen
                p.addAnnotation(AnotacionSello(tipo: .numero(formato: formato), bounds: CGRect(x: x, y: y, width: ancho, height: alto)))
            }
            if marca, !textoMarca.isEmpty {
                p.addAnnotation(AnotacionSello(tipo: .marca(texto: textoMarca, opacidad: opacidad), bounds: caja))
            }
        }
        cambio()
    }

    // MARK: Guardar y exportar

    /// Copia de la página con lo de Folio impreso dentro (para guardar, extraer o dividir).
    /// Si hay zonas tapadas, la página se guarda como imagen: así el texto tapado desaparece de verdad.
    func paginaFinal(_ pagina: PDFPage) -> PDFPage? {
        let propias = pagina.annotations.compactMap { $0 as? AnotacionPropia }
        guard !propias.isEmpty else { return pagina.copy() as? PDFPage }
        if propias.contains(where: { $0 is AnotacionTapa }) { return paginaComoImagen(pagina, ppp: 200) }

        let otras = pagina.annotations.filter { !$0.esPropia }
        // Se dibuja la página sin sus anotaciones; las de PDF (formularios, notas…) se copian después.
        otras.forEach { $0.shouldDisplay = false }
        propias.forEach { pagina.removeAnnotation($0) }
        let rotacion = pagina.rotation
        pagina.rotation = 0
        defer {
            pagina.rotation = rotacion
            propias.forEach { pagina.addAnnotation($0) }
            otras.forEach { $0.shouldDisplay = true }
        }
        var mb = pagina.bounds(for: .mediaBox)
        let datos = NSMutableData()
        guard let consumidor = CGDataConsumer(data: datos as CFMutableData),
              let ctx = CGContext(consumer: consumidor, mediaBox: &mb, nil) else { return nil }
        ctx.beginPDFPage(nil)
        pagina.draw(with: .mediaBox, to: ctx)
        for a in propias {
            ctx.saveGState()
            a.dibujar(en: ctx)
            ctx.restoreGState()
        }
        ctx.endPDFPage()
        ctx.closePDF()
        guard let nueva = PDFDocument(data: datos as Data)?.page(at: 0) else { return nil }
        nueva.rotation = rotacion
        nueva.setBounds(pagina.bounds(for: .cropBox), for: .cropBox)
        for a in otras { if let c = a.copy() as? PDFAnnotation { c.shouldDisplay = true; nueva.addAnnotation(c) } }
        return nueva
    }

    /// Dibuja la página (con todo lo que tiene encima) en una imagen.
    func imagen(de pagina: PDFPage, ppp: CGFloat) -> CGImage? {
        let caja = pagina.bounds(for: .cropBox)
        let escala = ppp / 72
        let girada = pagina.rotation % 180 != 0
        let ancho = Int((girada ? caja.height : caja.width) * escala), alto = Int((girada ? caja.width : caja.height) * escala)
        guard ancho > 0, alto > 0,
              let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
        ctx.scaleBy(x: escala, y: escala)
        // draw(with:to:) ya aplica el giro y el recorte de la página.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        pagina.draw(with: .cropBox, to: ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private func paginaComoImagen(_ pagina: PDFPage, ppp: CGFloat) -> PDFPage? {
        guard let cg = imagen(de: pagina, ppp: ppp) else { return nil }
        let caja = pagina.bounds(for: .cropBox)
        let girada = pagina.rotation % 180 != 0
        let tamano = NSSize(width: girada ? caja.height : caja.width, height: girada ? caja.width : caja.height)
        return PDFPage(image: NSImage(cgImage: cg, size: tamano))
    }

    private func tienePropias(_ doc: PDFDocument) -> Bool {
        (0..<doc.pageCount).contains { doc.page(at: $0)?.annotations.contains { $0.esPropia } == true }
    }

    /// El documento tal como se guardará: con lo de Folio impreso.
    func documentoFinal(_ doc: PDFDocument) -> PDFDocument {
        guard tienePropias(doc) else { return doc }
        let nuevo = PDFDocument()
        for i in 0..<doc.pageCount {
            if let p = doc.page(at: i), let f = paginaFinal(p) { nuevo.insert(f, at: nuevo.pageCount) }
        }
        return nuevo
    }

    private func panelGuardar(_ nombre: String) -> URL? {
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        p.nameFieldStringValue = nombre
        p.canCreateDirectories = true
        if let dir = url?.deletingLastPathComponent() { p.directoryURL = dir }
        return p.runModal() == .OK ? p.url : nil
    }

    private func escribir(_ doc: PDFDocument, en destino: URL, opciones: [PDFDocumentWriteOption: Any] = [:]) -> Bool {
        // Se escribe a un archivo temporal y luego se reemplaza (seguro aunque sea el mismo archivo abierto).
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        guard documentoFinal(doc).write(to: tmp, withOptions: opciones) else {
            avisar("No se pudo guardar", rutaCorta(destino))
            return false
        }
        do {
            if FileManager.default.fileExists(atPath: destino.path) {
                _ = try FileManager.default.replaceItemAt(destino, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: destino)
            }
            return true
        } catch {
            avisar("No se pudo guardar", error.localizedDescription)
            return false
        }
    }

    func guardar() {
        guard let pdf else { return }
        if let url { if escribir(pdf, en: url) { cambios = false } } else { guardarComo() }
    }

    func guardarComo() {
        guard let pdf, let destino = panelGuardar(nombre + ".pdf") else { return }
        if escribir(pdf, en: destino) {
            url = destino
            cambios = false
        }
    }

    func guardarConContrasena() {
        guard let pdf else { return }
        let a = NSAlert()
        a.messageText = "Guardar con contraseña"
        a.informativeText = "Hará falta esta contraseña para abrir el PDF. Se guarda como copia; apúntala bien: no se puede recuperar."
        let pila = NSStackView(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        pila.orientation = .vertical
        let uno = NSSecureTextField(), dos = NSSecureTextField()
        uno.placeholderString = "Contraseña"
        dos.placeholderString = "Repite la contraseña"
        [uno, dos].forEach { $0.widthAnchor.constraint(equalToConstant: 260).isActive = true; pila.addArrangedSubview($0) }
        a.accessoryView = pila
        a.addButton(withTitle: "Continuar")
        a.addButton(withTitle: "Cancelar")
        a.window.initialFirstResponder = uno
        guard a.runModal() == .alertFirstButtonReturn else { return }
        guard !uno.stringValue.isEmpty, uno.stringValue == dos.stringValue else {
            avisar("Las contraseñas no coinciden", "Vuelve a intentarlo.")
            return
        }
        guard let destino = panelGuardar("\(nombre) (con contraseña).pdf") else { return }
        let opciones: [PDFDocumentWriteOption: Any] = [.userPasswordOption: uno.stringValue, .ownerPasswordOption: uno.stringValue]
        if escribir(pdf, en: destino, opciones: opciones) { mostrarEnFinder([destino]) }
    }

    func extraer() {
        guard let pdf else { return }
        let nuevo = PDFDocument()
        for i in elegidas { if let p = pdf.page(at: i).flatMap(paginaFinal) { nuevo.insert(p, at: nuevo.pageCount) } }
        let rango = elegidas.count == 1 ? "página \(elegidas[0] + 1)" : "\(elegidas.count) páginas"
        guard let destino = panelGuardar("\(nombre) (\(rango)).pdf") else { return }
        if escribir(nuevo, en: destino) { mostrarEnFinder([destino]) }
    }

    private func elegirCarpeta(_ mensaje: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = "Guardar aquí"
        p.message = mensaje
        if let dir = url?.deletingLastPathComponent() { p.directoryURL = dir }
        return p.runModal() == .OK ? p.url : nil
    }

    func dividir() {
        guard let pdf, let dir = elegirCarpeta("Se creará un PDF por cada página.") else { return }
        var hechos: [URL] = []
        for i in 0..<pdf.pageCount {
            let uno = PDFDocument()
            if let pg = pdf.page(at: i).flatMap(paginaFinal) { uno.insert(pg, at: 0) }
            let d = urlLibre(dir.appendingPathComponent("\(nombre) - página \(i + 1).pdf"))
            if uno.write(to: d) { hechos.append(d) }
        }
        mostrarEnFinder(hechos)
    }

    func exportarImagenes(png: Bool) {
        guard let pdf else { return }
        let indices = paginasDeTrabajo
        let cuantas = indices.count == pdf.pageCount ? "todas las páginas" : "las \(indices.count) páginas elegidas"
        guard let dir = elegirCarpeta("Se guardará una imagen \(png ? "PNG" : "JPG") por cada página (\(cuantas)).") else { return }
        var hechos: [URL] = []
        for i in indices {
            guard let p = pdf.page(at: i), let cg = imagen(de: p, ppp: 200) else { continue }
            let d = urlLibre(dir.appendingPathComponent("\(nombre) - página \(i + 1).\(png ? "png" : "jpg")"))
            let rep = NSBitmapImageRep(cgImage: cg)
            let datos = png ? rep.representation(using: .png, properties: [:])
                            : rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
            if (try? datos?.write(to: d)) != nil { hechos.append(d) }
        }
        mostrarEnFinder(hechos)
    }

    /// Filtro de Quartz (el mismo mecanismo que «Reducir tamaño» de Vista Previa) con ajustes propios.
    private func filtro(dpi: Int, calidad: Double, maximo: Int) -> QuartzFilter? {
        QuartzFilter(properties: [
            "Domains": ["Applications": true],
            "FilterType": 1,
            "Name": "Folio",
            "FilterData": ["ColorSettings": ["ImageSettings": [
                "Compression Quality": calidad,
                "ImageCompression": "ImageJPEGCompress",
                "ImageScaleSettings": ["ImageResolution": dpi, "ImageScaleInterpolate": true,
                                       "ImageSizeMax": maximo, "ImageSizeMin": 0],
            ]]],
        ])
    }

    func comprimir(maximo: Bool) {
        guard let pdf, let destino = panelGuardar("\(nombre) (comprimido).pdf") else { return }
        let antes = documentoFinal(pdf).dataRepresentation()?.count ?? 0
        let f = maximo ? filtro(dpi: 96, calidad: 0.5, maximo: 1600) : filtro(dpi: 150, calidad: 0.75, maximo: 2400)
        let ok = escribir(pdf, en: destino, opciones: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): f as Any])
        guard ok else { return }
        let despues = Int(tamanoDe(destino))
        let ahorro = antes > 0 ? max(0, 100 - despues * 100 / antes) : 0
        avisar("PDF comprimido",
               "Antes: \(tamanoTexto(Int64(antes)))\nAhora: \(tamanoTexto(Int64(despues)))  (−\(ahorro) %)\n\nSe guardó como copia; el original no se ha tocado.")
        mostrarEnFinder([destino])
    }

    // MARK: Reconocer texto (OCR)

    /// Lee el texto de las páginas escaneadas y lo añade invisible encima: así se puede buscar, seleccionar y copiar.
    func reconocerTexto() {
        guard let pdf, trabajando == nil else { return }
        let indices = paginasDeTrabajo.filter { (pdf.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count < 20 }
        guard !indices.isEmpty else {
            avisar("Ya tiene texto", "Estas páginas ya tienen texto que se puede seleccionar. El reconocimiento es para documentos escaneados o fotos.")
            return
        }
        let foto = self.foto()
        trabajando = "Reconociendo texto…"
        Task {
            var hechas = 0
            for (n, i) in indices.enumerated() {
                trabajando = "Reconociendo texto… \(n + 1) de \(indices.count)"
                guard let p = pdf.page(at: i), let cg = imagen(de: p, ppp: 200) else { continue }
                let lineas = await Task.detached(priority: .userInitiated) { Documento.leerTexto(cg) }.value
                guard !lineas.isEmpty, let nueva = paginaConTexto(p, lineas: lineas) else { continue }
                // Las anotaciones pasan a la página nueva tal cual.
                for a in p.annotations { p.removeAnnotation(a); nueva.addAnnotation(a) }
                pdf.removePage(at: i)
                pdf.insert(nueva, at: i)
                hechas += 1
            }
            trabajando = nil
            if hechas > 0 {
                registrar("Reconocer texto", foto: foto)
                cambio()
                if busqueda.count >= 2 { buscar() }
                avisar("Texto reconocido", "\(hechas) página(s) ya tienen texto que se puede buscar, seleccionar y copiar.")
            } else {
                avisar("No se encontró texto", "No se pudo leer texto en esas páginas.")
            }
        }
    }

    /// Texto y posición (de 0 a 1, origen abajo a la izquierda) de cada línea de la imagen.
    nonisolated static func leerTexto(_ imagen: CGImage) -> [(String, CGRect)] {
        let pedido = VNRecognizeTextRequest()
        pedido.recognitionLevel = .accurate
        pedido.usesLanguageCorrection = true
        pedido.recognitionLanguages = ["es-ES", "en-US"]
        try? VNImageRequestHandler(cgImage: imagen).perform([pedido])
        return (pedido.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first?.string else { return nil }
            return (t, o.boundingBox)
        }
    }

    /// La misma página, con el texto reconocido invisible encima.
    private func paginaConTexto(_ pagina: PDFPage, lineas: [(String, CGRect)]) -> PDFPage? {
        let anotaciones = pagina.annotations
        anotaciones.forEach { $0.shouldDisplay = false }
        let rotacion = pagina.rotation
        pagina.rotation = 0
        defer { pagina.rotation = rotacion; anotaciones.forEach { $0.shouldDisplay = true } }
        var mb = pagina.bounds(for: .mediaBox)
        let caja = pagina.bounds(for: .cropBox)
        let datos = NSMutableData()
        guard let consumidor = CGDataConsumer(data: datos as CFMutableData),
              let ctx = CGContext(consumer: consumidor, mediaBox: &mb, nil) else { return nil }
        ctx.beginPDFPage(nil)
        pagina.draw(with: .mediaBox, to: ctx)
        // La imagen se leyó ya girada: se pasa cada línea al espacio de la página sin girar.
        for (texto, r) in lineas {
            var x = r.minX, y = r.minY, w = r.width, h = r.height
            switch rotacion {
            case 90: (x, y, w, h) = (1 - r.maxY, r.minX, r.height, r.width)
            case 180: (x, y) = (1 - r.maxX, 1 - r.maxY)
            case 270: (x, y, w, h) = (r.minY, 1 - r.maxX, r.height, r.width)
            default: break
            }
            let rect = CGRect(x: caja.minX + x * caja.width, y: caja.minY + y * caja.height, width: w * caja.width, height: h * caja.height)
            if rotacion == 0 {
                dibujarTextoInvisible(texto, en: rect, ctx: ctx)
            } else {
                // En la página sin girar, la línea va de lado o boca abajo: se dibuja girada.
                let angulo: CGFloat = rotacion == 90 ? .pi / 2 : rotacion == 180 ? .pi : -.pi / 2
                let deLado = rotacion % 180 != 0
                let largo = deLado ? rect.height : rect.width, alto = deLado ? rect.width : rect.height
                ctx.saveGState()
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: angulo)
                dibujarTextoInvisible(texto, en: CGRect(x: -largo / 2, y: -alto / 2, width: largo, height: alto), ctx: ctx)
                ctx.restoreGState()
            }
        }
        ctx.endPDFPage()
        ctx.closePDF()
        guard let nueva = PDFDocument(data: datos as Data)?.page(at: 0) else { return nil }
        nueva.rotation = rotacion
        nueva.setBounds(caja, for: .cropBox)
        return nueva
    }
}
