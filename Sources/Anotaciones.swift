import AppKit
import PDFKit
import CoreText

// MARK: - Anotaciones propias de Folio
//
// Mientras editas, las firmas, textos, zonas tapadas, números de página y marcas de agua son anotaciones
// que puedes mover o borrar. Al guardar se imprimen dentro de la página (ver `Documento.paginaFinal`).

class AnotacionPropia: PDFAnnotation {
    /// Se puede arrastrar y cambiar de tamaño.
    var movible: Bool { true }
    /// Al cambiar el tamaño se mantiene la proporción.
    var proporcional: Bool { true }
    /// Nombre para la barra de ayuda.
    var descripcion: String { "Elemento" }

    init(bounds: CGRect) {
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }
    required init?(coder: NSCoder) { nil }

    /// Dibuja el contenido en coordenadas de la página.
    func dibujar(en ctx: CGContext) {}

    override func draw(with box: PDFDisplayBox, in ctx: CGContext) {
        ctx.saveGState()
        dibujar(en: ctx)
        ctx.restoreGState()
    }
}

final class AnotacionFirma: AnotacionPropia {
    let imagen: CGImage
    override var descripcion: String { "Firma" }

    init(imagen: CGImage, bounds: CGRect) {
        self.imagen = imagen
        super.init(bounds: bounds)
    }
    required init?(coder: NSCoder) { nil }

    override func dibujar(en ctx: CGContext) { ctx.draw(imagen, in: bounds) }
}

/// Texto de una línea (tu nombre, la fecha, ✓…). El tamaño de letra sigue al alto de la caja.
final class AnotacionTexto: AnotacionPropia {
    var texto: String
    override var descripcion: String { "Texto" }

    static let proporcionAlto: CGFloat = 1.3   // alto de la caja / tamaño de letra

    init(texto: String, en punto: CGPoint, tamano: CGFloat) {
        self.texto = texto
        let ancho = AnotacionTexto.ancho(texto, tamano: tamano)
        let alto = tamano * AnotacionTexto.proporcionAlto
        super.init(bounds: CGRect(x: punto.x - ancho / 2, y: punto.y - alto / 2, width: ancho, height: alto))
    }
    required init?(coder: NSCoder) { nil }

    static func fuente(_ tamano: CGFloat) -> CTFont { CTFontCreateWithName("Helvetica" as CFString, tamano, nil) }

    static func ancho(_ texto: String, tamano: CGFloat) -> CGFloat {
        let linea = CTLineCreateWithAttributedString(atributos(texto, tamano: tamano, color: .black))
        return max(CGFloat(CTLineGetTypographicBounds(linea, nil, nil, nil)), tamano * 0.6) + 2
    }

    static func atributos(_ texto: String, tamano: CGFloat, color: CGColor) -> NSAttributedString {
        NSAttributedString(string: texto, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): fuente(tamano),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
    }

    /// Cambia el texto manteniendo el tamaño de letra y la esquina de arriba a la izquierda.
    func cambiar(_ nuevo: String) {
        let tamano = bounds.height / AnotacionTexto.proporcionAlto
        texto = nuevo
        let ancho = AnotacionTexto.ancho(nuevo, tamano: tamano)
        bounds = CGRect(x: bounds.minX, y: bounds.minY, width: ancho, height: bounds.height)
    }

    override func dibujar(en ctx: CGContext) {
        let tamano = bounds.height / AnotacionTexto.proporcionAlto
        let linea = CTLineCreateWithAttributedString(AnotacionTexto.atributos(texto, tamano: tamano, color: NSColor.black.cgColor))
        var ascenso: CGFloat = 0, descenso: CGFloat = 0
        let ancho = CGFloat(CTLineGetTypographicBounds(linea, &ascenso, &descenso, nil))
        ctx.textMatrix = .identity
        ctx.translateBy(x: bounds.minX + 1, y: bounds.minY + (bounds.height - ascenso - descenso) / 2 + descenso)
        // Si la caja se estiró, el texto la llena.
        if ancho > 0 { ctx.scaleBy(x: max((bounds.width - 2) / ancho, 0.1), y: 1) }
        ctx.textPosition = .zero
        CTLineDraw(linea, ctx)
    }
}

/// Zona tapada en negro. Al guardar, la página se convierte en imagen para que lo de debajo no se pueda recuperar.
final class AnotacionTapa: AnotacionPropia {
    override var proporcional: Bool { false }
    override var descripcion: String { "Zona tapada" }
    override func dibujar(en ctx: CGContext) {
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(bounds)
    }
}

/// Número de página o marca de agua, en todas las páginas.
final class AnotacionSello: AnotacionPropia {
    enum Tipo { case numero(formato: Int), marca(texto: String, opacidad: CGFloat) }
    let tipo: Tipo
    override var movible: Bool { false }
    override var descripcion: String {
        if case .numero = tipo { return "Número de página" }
        return "Marca de agua"
    }
    var esNumero: Bool { if case .numero = tipo { return true }; return false }

    init(tipo: Tipo, bounds: CGRect) {
        self.tipo = tipo
        super.init(bounds: bounds)
    }
    required init?(coder: NSCoder) { nil }

    static let formatos = ["1", "Página 1 de 9", "1 / 9"]

    /// El número se calcula al dibujar: si reordenas las páginas, sigue siendo correcto.
    var textoNumero: String {
        guard case .numero(let formato) = tipo, let p = page, let doc = p.document else { return "" }
        let n = doc.index(for: p) + 1, total = doc.pageCount
        switch formato {
        case 1: return "Página \(n) de \(total)"
        case 2: return "\(n) / \(total)"
        default: return "\(n)"
        }
    }

    override func dibujar(en ctx: CGContext) {
        switch tipo {
        case .numero:
            let linea = CTLineCreateWithAttributedString(AnotacionTexto.atributos(textoNumero, tamano: 10, color: NSColor.darkGray.cgColor))
            let ancho = CGFloat(CTLineGetTypographicBounds(linea, nil, nil, nil))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: bounds.midX - ancho / 2, y: bounds.minY + 4)
            CTLineDraw(linea, ctx)
        case .marca(let texto, let opacidad):
            let diagonal = hypot(bounds.width, bounds.height)
            var tamano: CGFloat = 100
            let anchoBase = AnotacionTexto.ancho(texto, tamano: tamano)
            tamano = min(tamano * diagonal * 0.75 / max(anchoBase, 1), 160)
            let color = NSColor(white: 0.5, alpha: opacidad).cgColor
            let linea = CTLineCreateWithAttributedString(AnotacionTexto.atributos(texto, tamano: tamano, color: color))
            var ascenso: CGFloat = 0
            let ancho = CGFloat(CTLineGetTypographicBounds(linea, &ascenso, nil, nil))
            ctx.translateBy(x: bounds.midX, y: bounds.midY)
            ctx.rotate(by: atan2(bounds.height, bounds.width))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: -ancho / 2, y: -ascenso / 3)
            CTLineDraw(linea, ctx)
        }
    }
}

extension PDFAnnotation {
    var esPropia: Bool { self is AnotacionPropia }
    /// Anotaciones de PDF que se pueden elegir y borrar en Folio (marcas de texto y notas).
    var esMarca: Bool {
        ["Highlight", "Underline", "StrikeOut"].contains(type ?? "")
    }
    var esNota: Bool { type == "Text" }
    /// Lo que Folio deja elegir con un clic. Los campos de formulario y los enlaces funcionan como siempre.
    var seElige: Bool { esPropia || esMarca || esNota }
    var seMueve: Bool { (self as? AnotacionPropia)?.movible ?? esNota }
    var nombreParaUsuario: String {
        if let p = self as? AnotacionPropia { return p.descripcion }
        switch type {
        case "Highlight": return "Resaltado"
        case "Underline": return "Subrayado"
        case "StrikeOut": return "Tachado"
        case "Text": return "Nota"
        default: return "Anotación"
        }
    }
}

/// Dibuja texto invisible (para que se pueda buscar y copiar) estirado para llenar `rect`.
func dibujarTextoInvisible(_ texto: String, en rect: CGRect, ctx: CGContext) {
    guard rect.width > 1, rect.height > 1, !texto.isEmpty else { return }
    let tamano = rect.height * 0.85
    let linea = CTLineCreateWithAttributedString(AnotacionTexto.atributos(texto, tamano: tamano, color: NSColor.black.cgColor))
    var descenso: CGFloat = 0
    let ancho = CGFloat(CTLineGetTypographicBounds(linea, nil, &descenso, nil))
    guard ancho > 0 else { return }
    ctx.saveGState()
    ctx.setTextDrawingMode(.invisible)
    ctx.textMatrix = .identity
    ctx.translateBy(x: rect.minX, y: rect.minY + descenso * 0.5)
    ctx.scaleBy(x: rect.width / ancho, y: 1)
    ctx.textPosition = .zero
    CTLineDraw(linea, ctx)
    ctx.restoreGState()
}
