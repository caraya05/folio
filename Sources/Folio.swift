import SwiftUI
import AppKit
import PDFKit
import Quartz
import UniformTypeIdentifiers

// MARK: - Modelo

@MainActor
final class Documento: ObservableObject {
    static let compartido = Documento()

    @Published var pdf: PDFDocument?
    @Published var url: URL?
    @Published var seleccion: Set<Int> = []
    @Published var actual = 0
    @Published var version = 0
    @Published var cambios = false
    @Published var modoFirma = false
    @Published var firma: NSImage?
    @Published var pidiendoFirma = false
    /// La firma elegida en la página (se puede mover, cambiar de tamaño o borrar).
    @Published var firmaElegida: AnotacionFirma?

    let archivoFirma: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Folio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("firma.png")
    }()

    init() { firma = NSImage(contentsOf: archivoFirma) }

    var paginas: Int { pdf?.pageCount ?? 0 }
    var nombre: String { url?.deletingPathExtension().lastPathComponent ?? "Documento nuevo" }
    var elegidas: [Int] { seleccion.isEmpty ? [actual] : seleccion.sorted() }

    private func cambio() {
        version += 1
        cambios = true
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
        firmaElegida = nil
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
        for u in urls {
            let tipo = (try? u.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            if tipo?.conforms(to: .pdf) == true, let otro = PDFDocument(url: u) {
                if otro.isLocked {
                    avisar("«\(u.lastPathComponent)» tiene contraseña", "Ábrelo con Vista Previa, quita la contraseña y vuelve a intentarlo.")
                    continue
                }
                for i in 0..<otro.pageCount {
                    if let pg = otro.page(at: i)?.copy() as? PDFPage { doc.insert(pg, at: doc.pageCount) }
                }
                if eraNuevo && url == nil && urls.count == 1 { url = u }
            } else if tipo?.conforms(to: .image) == true, let img = NSImage(contentsOf: u),
                      let pg = PDFPage(image: img) {
                doc.insert(pg, at: doc.pageCount)
            }
        }
        if doc.pageCount == 0 { return }
        pdf = doc
        if !eraNuevo || urls.count > 1 || url == nil { cambio() } else { version += 1 }
    }

    // MARK: Páginas

    func rotar() {
        guard let pdf else { return }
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
        for i in ids.sorted(by: >) { pdf.removePage(at: i) }
        seleccion = []
        actual = min(actual, pdf.pageCount - 1)
        cambio()
    }

    func mover(desde: Int, hasta: Int) {
        guard let pdf, desde != hasta, let p = pdf.page(at: desde) else { return }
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

    // MARK: Guardar y exportar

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

    func extraer() {
        guard let pdf else { return }
        let nuevo = PDFDocument()
        for i in elegidas { if let p = pdf.page(at: i).flatMap(paginaFinal) { nuevo.insert(p, at: nuevo.pageCount) } }
        let rango = elegidas.count == 1 ? "página \(elegidas[0] + 1)" : "\(elegidas.count) páginas"
        guard let destino = panelGuardar("\(nombre) (\(rango)).pdf") else { return }
        if escribir(nuevo, en: destino) { mostrarEnFinder([destino]) }
    }

    func dividir() {
        guard let pdf else { return }
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = "Guardar aquí"
        p.message = "Se creará un PDF por cada página."
        guard p.runModal() == .OK, let dir = p.url else { return }
        var hechos: [URL] = []
        for i in 0..<pdf.pageCount {
            let uno = PDFDocument()
            if let pg = pdf.page(at: i).flatMap(paginaFinal) { uno.insert(pg, at: 0) }
            let d = urlLibre(dir.appendingPathComponent("\(nombre) - página \(i + 1).pdf"))
            if uno.write(to: d) { hechos.append(d) }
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

    // MARK: Firma

    func guardarFirma(_ img: NSImage) {
        firma = img
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: archivoFirma)
        }
        modoFirma = true
    }

    /// Pone la firma en la página. Hasta que guardes, la puedes mover, cambiar de tamaño o borrar;
    /// al guardar queda impresa dentro del PDF.
    func ponerFirma(en pagina: PDFPage, punto: CGPoint) {
        guard let pdf, let firma, let cg = firma.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let caja = pagina.bounds(for: .mediaBox)
        let ancho = min(180, caja.width * 0.4)
        let alto = ancho * firma.size.height / max(firma.size.width, 1)
        let rect = CGRect(x: punto.x - ancho / 2, y: punto.y - alto / 2, width: ancho, height: alto)
        let a = AnotacionFirma(imagen: cg, bounds: rect)
        pagina.addAnnotation(a)
        modoFirma = false
        actual = pdf.index(for: pagina)
        elegirFirma(a)
        cambio()
    }

    func elegirFirma(_ a: AnotacionFirma?) {
        if firmaElegida === a { return }
        firmaElegida?.elegida = false
        a?.elegida = true
        firmaElegida = a
        version += 1
    }

    func firmaMovida() { cambio() }

    func borrarFirma() {
        guard let a = firmaElegida else { return }
        a.page?.removeAnnotation(a)
        firmaElegida = nil
        cambio()
    }

    var hayFirmas: Bool {
        guard let pdf else { return false }
        return (0..<pdf.pageCount).contains { i in pdf.page(at: i)?.annotations.contains { $0 is AnotacionFirma } == true }
    }

    /// Copia de la página con las firmas impresas dentro (para guardar, extraer o dividir).
    func paginaFinal(_ pagina: PDFPage) -> PDFPage? {
        let firmas = pagina.annotations.compactMap { $0 as? AnotacionFirma }
        guard !firmas.isEmpty else { return pagina.copy() as? PDFPage }
        firmas.forEach { pagina.removeAnnotation($0) }
        defer { firmas.forEach { pagina.addAnnotation($0) } }
        let rotacion = pagina.rotation
        pagina.rotation = 0
        defer { pagina.rotation = rotacion }
        var mb = pagina.bounds(for: .mediaBox)
        let datos = NSMutableData()
        guard let consumidor = CGDataConsumer(data: datos as CFMutableData),
              let ctx = CGContext(consumer: consumidor, mediaBox: &mb, nil) else { return nil }
        ctx.beginPDFPage(nil)
        pagina.draw(with: .mediaBox, to: ctx)
        for f in firmas { ctx.draw(f.imagen, in: f.bounds) }
        ctx.endPDFPage()
        ctx.closePDF()
        guard let nueva = PDFDocument(data: datos as Data)?.page(at: 0) else { return nil }
        nueva.rotation = rotacion
        return nueva
    }

    /// El documento tal como se guardará: con las firmas impresas.
    func documentoFinal(_ doc: PDFDocument) -> PDFDocument {
        guard hayFirmas else { return doc }
        let nuevo = PDFDocument()
        for i in 0..<doc.pageCount {
            if let p = doc.page(at: i), let f = paginaFinal(p) { nuevo.insert(f, at: nuevo.pageCount) }
        }
        return nuevo
    }
}

/// Una firma puesta en la página, que todavía se puede mover y cambiar de tamaño.
final class AnotacionFirma: PDFAnnotation {
    let imagen: CGImage
    var elegida = false

    init(imagen: CGImage, bounds: CGRect) {
        self.imagen = imagen
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(with box: PDFDisplayBox, in ctx: CGContext) {
        ctx.saveGState()
        ctx.draw(imagen, in: bounds)
        ctx.restoreGState()
    }
}

// MARK: - Vista del PDF

final class VistaPDFFirma: PDFView {
    var alFirmar: ((PDFPage, CGPoint) -> Void)?
    var firmando = false

    private enum Gesto { case mover, tamano }
    private var gesto: Gesto?
    private var arrastrada: AnotacionFirma?
    private var inicio = CGPoint.zero
    private var original = CGRect.zero
    private var movida = false

    private var documento: Documento { MainActor.assumeIsolated { Documento.compartido } }

    /// Borde discontinuo y tirador de la firma elegida, dibujados encima del PDF.
    private let marco = CAShapeLayer()
    private let tirador = CAShapeLayer()
    private var observando = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !observando, window != nil else { return }
        observando = true
        wantsLayer = true
        marco.fillColor = nil
        marco.lineWidth = 1.5
        marco.lineDashPattern = [5, 3]
        tirador.lineWidth = 2
        tirador.strokeColor = NSColor.white.cgColor
        for c in [marco, tirador] { c.zPosition = 100; c.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()]; layer?.addSublayer(c) }
        if let clip = documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(actualizarMarcoAviso), name: NSView.boundsDidChangeNotification, object: clip)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(actualizarMarcoAviso), name: .PDFViewScaleChanged, object: self)
    }

    @objc private func actualizarMarcoAviso() { actualizarMarco() }

    func actualizarMarco() {
        let azul = NSColor.controlAccentColor.cgColor
        marco.strokeColor = azul
        tirador.fillColor = azul
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let f = MainActor.assumeIsolated({ documento.firmaElegida }), let pagina = f.page, pagina.document === document else {
            marco.path = nil; tirador.path = nil; return
        }
        let r = convert(f.bounds, from: pagina).insetBy(dx: -3, dy: -3)
        marco.frame = bounds
        tirador.frame = bounds
        marco.path = CGPath(rect: r, transform: nil)
        let esquina = convert(CGPoint(x: f.bounds.maxX, y: f.bounds.minY), from: pagina)
        // La vista no está volteada: abajo a la derecha es (maxX, minY) también aquí.
        tirador.path = CGPath(ellipseIn: CGRect(x: esquina.x - 4, y: esquina.y - 8, width: 12, height: 12), transform: nil)
    }

    override func layout() { super.layout(); actualizarMarco() }

    /// La firma bajo el ratón (y si es en el tirador de la esquina).
    private func firma(en p: CGPoint) -> (AnotacionFirma, PDFPage, CGPoint, Bool)? {
        guard let pagina = page(for: p, nearest: false) else { return nil }
        let q = convert(p, to: pagina)
        let margen = 6 / max(scaleFactor, 0.1)
        for case let f as AnotacionFirma in pagina.annotations.reversed() {
            let esquina = CGPoint(x: f.bounds.maxX + 3 / max(scaleFactor, 0.1), y: f.bounds.minY - 3 / max(scaleFactor, 0.1))
            if hypot(q.x - esquina.x, q.y - esquina.y) <= 10 / max(scaleFactor, 0.1) {
                return (f, pagina, q, true)
            }
            if f.bounds.insetBy(dx: -margen, dy: -margen).contains(q) { return (f, pagina, q, false) }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if firmando {
            guard let pagina = page(for: p, nearest: true) else { return }
            alFirmar?(pagina, convert(p, to: pagina))
            window?.makeFirstResponder(self)
            return
        }
        if let (f, _, q, esquina) = firma(en: p) {
            window?.makeFirstResponder(self)
            MainActor.assumeIsolated { documento.elegirFirma(f) }
            arrastrada = f
            gesto = esquina ? .tamano : .mover
            inicio = q
            original = f.bounds
            movida = false
            (esquina ? NSCursor.crosshair : NSCursor.closedHand).set()
            return
        }
        MainActor.assumeIsolated { documento.elegirFirma(nil) }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let f = arrastrada, let pagina = f.page, let gesto else { super.mouseDragged(with: event); return }
        let q = convert(convert(event.locationInWindow, from: nil), to: pagina)
        let dx = q.x - inicio.x, dy = q.y - inicio.y
        var r = original
        switch gesto {
        case .mover:
            r.origin.x += dx
            r.origin.y += dy
        case .tamano:
            // Mantiene la proporción y la esquina de arriba a la izquierda fija.
            let proporcion = original.height / max(original.width, 1)
            let ancho = min(max(30, original.width + dx), pagina.bounds(for: .mediaBox).width)
            r.size = CGSize(width: ancho, height: ancho * proporcion)
            r.origin.y = original.maxY - r.height
        }
        f.bounds = r
        movida = true
        annotationsChanged(on: pagina)
        needsDisplay = true
        actualizarMarco()
    }

    override func mouseUp(with event: NSEvent) {
        guard arrastrada != nil else { super.mouseUp(with: event); return }
        if movida { MainActor.assumeIsolated { documento.firmaMovida() } }
        arrastrada = nil
        gesto = nil
        window?.invalidateCursorRects(for: self)
    }

    override func keyDown(with event: NSEvent) {
        let borrar = event.keyCode == 51 || event.keyCode == 117   // ⌫ y suprimir
        if borrar, MainActor.assumeIsolated({ documento.firmaElegida != nil }) {
            MainActor.assumeIsolated { documento.borrarFirma() }
            return
        }
        if event.keyCode == 53, MainActor.assumeIsolated({ documento.firmaElegida != nil }) {   // esc
            MainActor.assumeIsolated { documento.elegirFirma(nil) }
            return
        }
        super.keyDown(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if firmando { addCursorRect(bounds, cursor: .crosshair); return }
        guard let doc = document else { return }
        for pagina in visiblePages {
            for case let f as AnotacionFirma in pagina.annotations {
                let r = convert(f.bounds, from: pagina)
                addCursorRect(r, cursor: .openHand)
                if f.elegida {
                    let e = convert(CGPoint(x: f.bounds.maxX, y: f.bounds.minY), from: pagina)
                    addCursorRect(CGRect(x: e.x - 8, y: e.y - 8, width: 16, height: 16), cursor: .crosshair)
                }
            }
        }
        _ = doc
    }
}

struct VisorPDF: NSViewRepresentable {
    @ObservedObject var d: Documento

    func makeNSView(context: Context) -> VistaPDFFirma {
        let v = VistaPDFFirma()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.backgroundColor = .clear
        v.alFirmar = { pagina, punto in
            MainActor.assumeIsolated { Documento.compartido.ponerFirma(en: pagina, punto: punto) }
        }
        return v
    }

    func updateNSView(_ v: VistaPDFFirma, context: Context) {
        if v.document !== d.pdf { v.document = d.pdf }
        if context.coordinator.version != d.version {
            context.coordinator.version = d.version
            v.layoutDocumentView()
            // PDFKit guarda las anotaciones ya dibujadas: hay que pedirle que las repinte (borde de la firma elegida).
            if let doc = v.document {
                for i in 0..<doc.pageCount {
                    if let p = doc.page(at: i), p.annotations.contains(where: { $0 is AnotacionFirma }) { v.annotationsChanged(on: p) }
                }
            }
            v.needsDisplay = true
            v.window?.invalidateCursorRects(for: v)
            v.actualizarMarco()
        }
        if v.firmando != d.modoFirma {
            v.firmando = d.modoFirma
            v.window?.invalidateCursorRects(for: v)
        }
        if context.coordinator.actual != d.actual, let p = d.pdf?.page(at: d.actual) {
            context.coordinator.actual = d.actual
            v.go(to: p)
        }
    }

    func makeCoordinator() -> Coordinador { Coordinador() }
    final class Coordinador { var version = -1; var actual = -1 }
}

// MARK: - Vistas

struct VistaPrincipal: View {
    @EnvironmentObject var d: Documento
    @StateObject private var soltando = Caja(false)

    var body: some View {
        Group {
            if d.pdf == nil {
                ZonaSoltar(icono: "doc.on.doc", titulo: "Arrastra aquí PDFs o imágenes",
                           detalle: "Si sueltas varios, se unirán en un solo PDF.\nTambién puedes pulsar para elegirlos.",
                           activa: soltando.valor)
                    .padding(30)
                    .onTapGesture { d.abrir() }
            } else {
                HStack(spacing: 0) {
                    Miniaturas()
                        .frame(width: 300)
                    ZStack(alignment: .top) {
                        VisorPDF(d: d)
                        if d.firmaElegida != nil && !d.modoFirma {
                            HStack(spacing: 12) {
                                Image(systemName: "hand.draw")
                                Text("Arrastra la firma para moverla · tira del punto azul para cambiar el tamaño")
                                Button("Borrar firma", role: .destructive) { d.borrarFirma() }.buttonStyle(.glass)
                                Button("Listo") { d.elegirFirma(nil) }.buttonStyle(.glass)
                            }
                            .font(.callout)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .glassEffect(.regular, in: Capsule())
                            .padding(12)
                        }
                        if d.modoFirma {
                            HStack(spacing: 12) {
                                Image(systemName: "signature")
                                Text("Haz clic donde quieras poner la firma")
                                Button("Cancelar") { d.modoFirma = false }.buttonStyle(.glass)
                            }
                            .font(.headline)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .glassEffect(.regular.tint(.accentColor.opacity(0.25)), in: Capsule())
                            .padding(12)
                        }
                    }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in d.anadir(urls); return true } isTargeted: { soltando.valor = $0 }
        .frame(minWidth: 900, minHeight: 600)
        .tint(Color(red: 0.92, green: 0.3, blue: 0.3))
        .containerBackground(.ultraThinMaterial, for: .window)
        .navigationTitle(d.pdf == nil ? "Folio" : d.nombre + (d.cambios ? " — editado" : ""))
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { d.abrir() } label: { Label("Abrir", systemImage: "folder") }
                Button { d.elegirParaAnadir() } label: { Label("Añadir PDF o imágenes", systemImage: "doc.badge.plus") }
                    .disabled(d.pdf == nil)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { d.pidiendoFirma = true } label: { Label("Firmar", systemImage: "signature") }
                    .disabled(d.pdf == nil)
                Menu {
                    Button("Equilibrada (se ve bien, pesa menos)") { d.comprimir(maximo: false) }
                    Button("Máxima (para enviar por correo o WhatsApp)") { d.comprimir(maximo: true) }
                } label: { Label("Comprimir", systemImage: "arrow.down.right.and.arrow.up.left") }
                    .disabled(d.pdf == nil)
                Menu {
                    Button("Guardar") { d.guardar() }
                    Button("Guardar como…") { d.guardarComo() }
                } label: { Label("Guardar", systemImage: "square.and.arrow.down") }
                    .disabled(d.pdf == nil)
            }
        }
        .sheet(isPresented: $d.pidiendoFirma) { HojaFirma().environmentObject(d) }
    }
}

struct Miniaturas: View {
    @EnvironmentObject var d: Documento

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 12)], spacing: 14) {
                    ForEach(0..<d.paginas, id: \.self) { i in
                        Miniatura(i: i)
                            .id("\(d.version)-\(i)")
                    }
                }
                .padding(14)
            }

            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 8) {
                    Text(d.seleccion.count > 1 ? "\(d.seleccion.count) páginas elegidas" : "Página \(d.actual + 1) de \(d.paginas)")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        boton("Girar", "rotate.right") { d.rotar() }
                        boton("Borrar", "trash") { d.borrar() }
                    }
                    HStack(spacing: 8) {
                        boton("Extraer", "doc.on.doc") { d.extraer() }
                        boton("Dividir", "square.split.2x1") { d.dividir() }
                    }
                }
            }
            .padding(12)
        }
        .background(.background.opacity(0.25))
    }

    private func boton(_ t: String, _ icono: String, _ accion: @escaping () -> Void) -> some View {
        Button(action: accion) { Label(t, systemImage: icono).frame(maxWidth: .infinity) }
            .buttonStyle(.glass)
            .controlSize(.large)
    }
}

struct Miniatura: View {
    let i: Int
    @EnvironmentObject var d: Documento

    var body: some View {
        let elegida = d.seleccion.contains(i) || (d.seleccion.isEmpty && d.actual == i)
        VStack(spacing: 6) {
            if let p = d.pdf?.page(at: i) {
                Image(nsImage: p.thumbnail(of: CGSize(width: 220, height: 280), for: .mediaBox))
                    .resizable()
                    .scaledToFit()
                    .frame(height: 140)
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: elegida ? 3 : 0))
            }
            Text("\(i + 1)")
                .font(.caption.weight(elegida ? .bold : .regular))
                .foregroundStyle(elegida ? Color.accentColor : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { d.tocar(i) }
        .draggable("\(i)")
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first, let desde = Int(s) else { return false }
            d.mover(desde: desde, hasta: i)
            return true
        }
        .contextMenu {
            Button("Girar") { d.seleccion = [i]; d.rotar() }
            Button("Extraer esta página…") { d.seleccion = [i]; d.extraer() }
            Divider()
            Button("Borrar", role: .destructive) { d.seleccion = [i]; d.borrar() }
        }
    }
}

// MARK: - Firma

struct HojaFirma: View {
    @EnvironmentObject var d: Documento
    @Environment(\.dismiss) private var dismiss
    @StateObject private var modo = Caja(0)
    @StateObject private var trazos = Caja<[[CGPoint]]>([])
    @StateObject private var dibujando = Caja(false)
    @StateObject private var texto = Caja("")

    private let lienzo = CGSize(width: 520, height: 200)

    var body: some View {
        VStack(spacing: 16) {
            Text("Tu firma").font(.title2.bold())
            Picker("", selection: $modo.valor) {
                Text("Dibujar").tag(0)
                Text("Escribir").tag(1)
                if d.firma != nil { Text("Usar la guardada").tag(2) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 360)

            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.white)
                RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.3))
                switch modo.valor {
                case 0:
                    TrazoFirma(trazos: trazos.valor)
                    if trazos.valor.isEmpty {
                        Text("Firma aquí con el ratón o el trackpad").foregroundStyle(.gray)
                    }
                case 1:
                    TextField("Escribe tu nombre", text: $texto.valor)
                        .textFieldStyle(.plain)
                        .font(.custom("Snell Roundhand", size: 52))
                        .foregroundStyle(.black)
                        .multilineTextAlignment(.center)
                        .padding()
                default:
                    if let f = d.firma { Image(nsImage: f).resizable().scaledToFit().padding() }
                }
            }
            .frame(width: lienzo.width, height: lienzo.height)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard modo.valor == 0 else { return }
                    if !dibujando.valor { trazos.valor.append([]); dibujando.valor = true }
                    trazos.valor[trazos.valor.count - 1].append(v.location)
                }
                .onEnded { _ in dibujando.valor = false })

            HStack {
                if modo.valor == 0 { Button("Borrar") { trazos.valor = [] }.buttonStyle(.glass) }
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Button("Colocar firma") { aceptar() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(modo.valor == 0 ? trazos.valor.isEmpty : modo.valor == 1 ? texto.valor.isEmpty : false)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 580)
    }

    private func aceptar() {
        let vista: AnyView
        switch modo.valor {
        case 0:
            vista = AnyView(TrazoFirma(trazos: trazos.valor).frame(width: lienzo.width, height: lienzo.height))
        case 1:
            vista = AnyView(Text(texto.valor).font(.custom("Snell Roundhand", size: 72)).foregroundStyle(.black)
                .fixedSize().padding(8))
        default:
            d.modoFirma = true
            dismiss()
            return
        }
        let r = ImageRenderer(content: vista)
        r.scale = 3
        if let img = r.nsImage { d.guardarFirma(recortar(img)) }
        dismiss()
    }

    /// Quita el margen vacío alrededor de la firma dibujada.
    private func recortar(_ img: NSImage) -> NSImage {
        guard modo.valor == 0, let pts = Optional(trazos.valor.flatMap { $0 }), !pts.isEmpty,
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
        let escala = CGFloat(cg.width) / lienzo.width
        let minX = (pts.map(\.x).min()! - 8) * escala, maxX = (pts.map(\.x).max()! + 8) * escala
        let minY = (pts.map(\.y).min()! - 8) * escala, maxY = (pts.map(\.y).max()! + 8) * escala
        let rect = CGRect(x: max(0, minX), y: max(0, minY),
                          width: min(CGFloat(cg.width), maxX) - max(0, minX),
                          height: min(CGFloat(cg.height), maxY) - max(0, minY))
        guard let c = cg.cropping(to: rect) else { return img }
        return NSImage(cgImage: c, size: NSSize(width: rect.width / escala, height: rect.height / escala))
    }
}

struct TrazoFirma: View {
    let trazos: [[CGPoint]]
    var body: some View {
        Path { p in
            for t in trazos {
                guard let primero = t.first else { continue }
                p.move(to: primero)
                if t.count == 1 { p.addLine(to: CGPoint(x: primero.x + 0.5, y: primero.y)) }
                for q in t.dropFirst() { p.addLine(to: q) }
            }
        }
        .stroke(Color(red: 0.05, green: 0.1, blue: 0.35), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }
}

// MARK: - App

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
            CommandGroup(replacing: .newItem) {
                Button("Abrir…") { doc.abrir() }.keyboardShortcut("o")
                Button("Añadir PDF o imágenes…") { doc.elegirParaAnadir() }.disabled(doc.pdf == nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Guardar") { doc.guardar() }.keyboardShortcut("s").disabled(doc.pdf == nil)
                Button("Guardar como…") { doc.guardarComo() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(doc.pdf == nil)
            }
        }
    }
}

