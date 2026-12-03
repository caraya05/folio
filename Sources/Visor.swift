import SwiftUI
import AppKit
import PDFKit

/// La página en grande. Además de lo normal de PDFKit (seleccionar texto, rellenar formularios),
/// deja poner, mover, cambiar de tamaño y borrar lo de Folio, y marcar zonas para tapar o recortar.
final class VistaPDF: PDFView {
    private enum Gesto { case mover, tamano, zona }
    private var gesto: Gesto?
    private var arrastrada: PDFAnnotation?
    private var paginaGesto: PDFPage?
    private var inicio = CGPoint.zero
    private var original = CGRect.zero
    private var zona: CGRect?
    private var movida = false
    private var fotoAntes: Documento.Foto?

    private var d: Documento { MainActor.assumeIsolated { Documento.compartido } }

    /// Borde discontinuo y tirador de lo elegido, y la zona que se está marcando, dibujados encima del PDF.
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
        for c in [marco, tirador] {
            c.zPosition = 100
            c.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()]
            layer?.addSublayer(c)
        }
        if let clip = documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(avisoMarco), name: NSView.boundsDidChangeNotification, object: clip)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(avisoMarco), name: .PDFViewScaleChanged, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(avisoPagina), name: .PDFViewPageChanged, object: self)
    }

    @objc private func avisoMarco() { actualizarMarco() }

    @objc private func avisoPagina() {
        guard let p = currentPage, let doc = document else { return }
        let i = doc.index(for: p)
        MainActor.assumeIsolated { if d.actual != i { d.actual = i } }
    }

    func actualizarMarco() {
        let azul = NSColor.controlAccentColor.cgColor
        marco.strokeColor = azul
        tirador.fillColor = azul
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        marco.frame = bounds
        tirador.frame = bounds
        marco.path = nil
        tirador.path = nil
        // Zona que se está arrastrando o recorte pendiente.
        if let p = paginaGesto, let z = zona {
            marco.path = CGPath(rect: convert(z, from: p), transform: nil)
            return
        }
        if let (p, r) = MainActor.assumeIsolated({ d.recortePendiente }), p.document === document {
            marco.path = CGPath(rect: convert(r, from: p), transform: nil)
            return
        }
        guard let a = MainActor.assumeIsolated({ d.elegida }), let p = a.page, p.document === document else { return }
        marco.path = CGPath(rect: convert(a.bounds, from: p).insetBy(dx: -3, dy: -3), transform: nil)
        if (a as? AnotacionPropia)?.movible == true {
            let e = convert(CGPoint(x: a.bounds.maxX, y: a.bounds.minY), from: p)
            tirador.path = CGPath(ellipseIn: CGRect(x: e.x - 4, y: e.y - 8, width: 12, height: 12), transform: nil)
        }
    }

    override func layout() { super.layout(); actualizarMarco() }

    /// Lo que hay bajo el ratón (y si es el tirador de la esquina).
    private func anotacion(en p: CGPoint) -> (PDFAnnotation, PDFPage, CGPoint, Bool)? {
        guard let pagina = page(for: p, nearest: false) else { return nil }
        let q = convert(p, to: pagina)
        let margen = 6 / max(scaleFactor, 0.1)
        for a in pagina.annotations.reversed() where a.seElige && a.shouldDisplay {
            if (a as? AnotacionPropia)?.movible == true {
                let esquina = CGPoint(x: a.bounds.maxX + 3 / max(scaleFactor, 0.1), y: a.bounds.minY - 3 / max(scaleFactor, 0.1))
                if hypot(q.x - esquina.x, q.y - esquina.y) <= 10 / max(scaleFactor, 0.1) { return (a, pagina, q, true) }
            }
            // Las marcas de agua ocupan toda la página: solo se eligen con clic sobre su centro.
            if let s = a as? AnotacionSello, !s.esNumero {
                if CGRect(x: a.bounds.midX - 60, y: a.bounds.midY - 30, width: 120, height: 60).contains(q) { return (a, pagina, q, false) }
                continue
            }
            if a.bounds.insetBy(dx: -margen, dy: -margen).contains(q) { return (a, pagina, q, false) }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let modo = MainActor.assumeIsolated { d.modo }
        switch modo {
        case .firma, .texto, .nota:
            guard let pagina = page(for: p, nearest: true) else { return }
            window?.makeFirstResponder(self)
            MainActor.assumeIsolated { d.clic(en: pagina, punto: convert(p, to: pagina)) }
            return
        case .tapar, .recortar:
            guard let pagina = page(for: p, nearest: true) else { return }
            window?.makeFirstResponder(self)
            gesto = .zona
            paginaGesto = pagina
            inicio = convert(p, to: pagina)
            zona = CGRect(origin: inicio, size: .zero)
            actualizarMarco()
            return
        case .normal:
            break
        }
        if let (a, pagina, q, esquina) = anotacion(en: p) {
            window?.makeFirstResponder(self)
            MainActor.assumeIsolated { d.elegir(a) }
            if event.clickCount == 2 {
                MainActor.assumeIsolated { d.editarElegida() }
                return
            }
            guard a.seMueve else { return }
            arrastrada = a
            paginaGesto = pagina
            gesto = esquina ? .tamano : .mover
            inicio = q
            original = a.bounds
            movida = false
            fotoAntes = MainActor.assumeIsolated { d.foto() }
            (esquina ? NSCursor.crosshair : NSCursor.closedHand).set()
            return
        }
        MainActor.assumeIsolated { d.elegir(nil) }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesto, let pagina = paginaGesto else { super.mouseDragged(with: event); return }
        let q = convert(convert(event.locationInWindow, from: nil), to: pagina)
        if gesto == .zona {
            zona = CGRect(x: min(inicio.x, q.x), y: min(inicio.y, q.y), width: abs(q.x - inicio.x), height: abs(q.y - inicio.y))
            actualizarMarco()
            return
        }
        guard let a = arrastrada else { return }
        let dx = q.x - inicio.x, dy = q.y - inicio.y
        var r = original
        if gesto == .mover {
            r.origin.x += dx
            r.origin.y += dy
        } else {
            // La esquina de arriba a la izquierda queda fija.
            let ancho = min(max(12, original.width + dx), pagina.bounds(for: .mediaBox).width)
            let proporcional = (a as? AnotacionPropia)?.proporcional ?? true
            let alto = proporcional ? ancho * original.height / max(original.width, 1) : max(6, original.height - dy)
            r = CGRect(x: original.minX, y: original.maxY - alto, width: ancho, height: alto)
        }
        a.bounds = r
        movida = true
        annotationsChanged(on: pagina)
        needsDisplay = true
        actualizarMarco()
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            gesto = nil
            arrastrada = nil
            paginaGesto = nil
            zona = nil
            fotoAntes = nil
            window?.invalidateCursorRects(for: self)
            actualizarMarco()
        }
        guard let gesto else { super.mouseUp(with: event); return }
        if gesto == .zona, let pagina = paginaGesto, let z = zona {
            // Un clic suelto (sin arrastrar) no hace nada ni borra la zona ya marcada.
            guard z.width > 3, z.height > 3 else { return }
            MainActor.assumeIsolated {
                if d.modo == .tapar {
                    d.tapar(z, en: pagina)
                } else if z.width > 10, z.height > 10 {
                    d.recortePendiente = (pagina, z)
                }
            }
            return
        }
        if movida, let a = arrastrada {
            let f = fotoAntes
            MainActor.assumeIsolated {
                d.registrar((a as? AnotacionPropia) != nil && gesto == .tamano ? "Cambiar tamaño" : "Mover", foto: f)
                d.cambio()
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        let hayElegida = MainActor.assumeIsolated { d.elegida != nil }
        switch event.keyCode {
        case 51 where hayElegida, 117 where hayElegida:   // ⌫ y suprimir
            MainActor.assumeIsolated { d.borrarElegida() }
        case 53:   // esc
            MainActor.assumeIsolated {
                if d.modo != .normal { d.modo = .normal; d.recortePendiente = nil } else { d.elegir(nil) }
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        let modo = MainActor.assumeIsolated { d.modo }
        if modo != .normal { addCursorRect(bounds, cursor: .crosshair); return }
        for pagina in visiblePages {
            for a in pagina.annotations where a.seMueve && a.shouldDisplay {
                addCursorRect(convert(a.bounds, from: pagina), cursor: .openHand)
            }
        }
    }
}

struct VisorPDF: NSViewRepresentable {
    @ObservedObject var d: Documento

    func makeNSView(context: Context) -> VistaPDF {
        let v = VistaPDF()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displaysPageBreaks = true
        v.backgroundColor = .clear
        d.vista = v
        return v
    }

    func updateNSView(_ v: VistaPDF, context: Context) {
        if v.document !== d.pdf { v.document = d.pdf }
        let c = context.coordinator
        if c.version != d.version {
            c.version = d.version
            v.layoutDocumentView()
            // PDFKit guarda las anotaciones ya dibujadas: hay que pedirle que las repinte.
            if let doc = v.document {
                for p in v.visiblePages where !p.annotations.isEmpty { v.annotationsChanged(on: p) }
                _ = doc
            }
            v.needsDisplay = true
            // Resultados de la búsqueda.
            v.highlightedSelections = d.resultados.isEmpty ? nil : d.resultados
            if d.resultados.indices.contains(d.resultadoActual) {
                let s = d.resultados[d.resultadoActual]
                if c.resultado !== s {
                    c.resultado = s
                    v.setCurrentSelection(s, animate: true)
                    v.go(to: s)
                }
            } else {
                c.resultado = nil
            }
        }
        v.window?.invalidateCursorRects(for: v)
        v.actualizarMarco()
        if c.actual != d.actual, let p = d.pdf?.page(at: d.actual) {
            c.actual = d.actual
            if v.currentPage !== p { v.go(to: p) }
        }
    }

    func makeCoordinator() -> Coordinador { Coordinador() }
    final class Coordinador { var version = -1; var actual = -1; var resultado: PDFSelection? }
}
