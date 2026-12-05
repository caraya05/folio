import SwiftUI
import AppKit
import PDFKit

struct VistaPrincipal: View {
    @EnvironmentObject var d: Documento
    @Environment(\.undoManager) private var deshacer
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
                    ZStack(alignment: .bottom) {
                        VisorPDF(d: d)
                        Barras()
                    }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in d.anadir(urls); return true } isTargeted: { soltando.valor = $0 }
        .frame(minWidth: 1000, minHeight: 640)
        .tint(Color(red: 0.92, green: 0.3, blue: 0.3))
        .containerBackground(.ultraThinMaterial, for: .window)
        .navigationTitle(d.pdf == nil ? "Folio" : d.nombre + (d.cambios ? " — editado" : ""))
        .searchable(text: $d.busqueda, placement: .toolbar, prompt: "Buscar en el PDF")
        .onSubmit(of: .search) { d.resultados.isEmpty ? d.buscar() : d.siguienteResultado(1) }
        .onChange(of: d.busqueda) { _, _ in d.buscar() }
        .onAppear { d.deshacer = deshacer }
        .onChange(of: deshacer) { _, nuevo in d.deshacer = nuevo }
        .toolbar { Herramientas(d: d) }
        .sheet(isPresented: $d.pidiendoFirma) { HojaFirma().environmentObject(d) }
        .sheet(isPresented: $d.pidiendoSellos) { HojaSellos().environmentObject(d) }
    }
}

/// Botones y menús de la barra de arriba.
struct Herramientas: ToolbarContent {
    @ObservedObject var d: Documento

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { d.abrir() } label: { Label("Abrir", systemImage: "folder") }
            Button { d.elegirParaAnadir() } label: { Label("Añadir PDF o imágenes", systemImage: "doc.badge.plus") }
                .disabled(d.pdf == nil)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { d.pidiendoFirma = true } label: { Label("Firmar", systemImage: "signature") }
                .disabled(d.pdf == nil)
                .help("Poner tu firma")
            Menu {
                Button("Escribir texto…") { d.escribirTexto() }
                Button("Fecha de hoy (\(Documento.fechaDeHoy))") { d.empezarTexto(Documento.fechaDeHoy) }
                Divider()
                Button("✓  Marca de verificación") { d.empezarTexto("✓") }
                Button("✗  Cruz") { d.empezarTexto("✗") }
            } label: { Label("Texto", systemImage: "character.cursor.ibeam") }
                .disabled(d.pdf == nil)
                .help("Escribir texto, la fecha o una marca en la página")
            Menu {
                Button("Resaltar") { d.marcar(.highlight) }
                Button("Subrayar") { d.marcar(.underline) }
                Button("Tachar") { d.marcar(.strikeOut) }
                Divider()
                Button("Añadir nota") { d.elegir(nil); d.modo = .nota }
                Divider()
                Button("Tapar datos…") { d.elegir(nil); d.modo = .tapar }
            } label: { Label("Marcar", systemImage: "highlighter") }
                .disabled(d.pdf == nil)
                .help("Resaltar, subrayar o tachar el texto elegido, añadir notas o tapar datos")
            Menu {
                Button("Insertar página en blanco") { d.paginaEnBlanco() }
                Button("Recortar márgenes…") { d.elegir(nil); d.recortePendiente = nil; d.modo = .recortar }
                Button("Quitar recorte de las páginas elegidas") { d.quitarRecorte() }
                Divider()
                Button("Números de página y marca de agua…") { d.pidiendoSellos = true }
                Button("Reconocer texto (OCR)") { d.reconocerTexto() }
                Divider()
                Button("Exportar como imágenes JPG…") { d.exportarImagenes(png: false) }
                Button("Exportar como imágenes PNG…") { d.exportarImagenes(png: true) }
            } label: { Label("Páginas", systemImage: "doc.richtext") }
                .disabled(d.pdf == nil)
                .help("Páginas en blanco, recortar, numerar, reconocer texto y exportar")
            Menu {
                Button("Equilibrada (se ve bien, pesa menos)") { d.comprimir(maximo: false) }
                Button("Máxima (para enviar por correo o WhatsApp)") { d.comprimir(maximo: true) }
            } label: { Label("Comprimir", systemImage: "arrow.down.right.and.arrow.up.left") }
                .disabled(d.pdf == nil)
            Menu {
                Button("Guardar") { d.guardar() }
                Button("Guardar como…") { d.guardarComo() }
                Button("Guardar con contraseña…") { d.guardarConContrasena() }
            } label: { Label("Guardar", systemImage: "square.and.arrow.down") }
                .disabled(d.pdf == nil)
            BotonMarcaDesarrollador()
        }
    }
}

/// Barras de ayuda abajo, sobre la página, según lo que estés haciendo (abajo para no tapar el principio de la página).
struct Barras: View {
    @EnvironmentObject var d: Documento

    var body: some View {
        VStack(spacing: 8) {
            if let t = d.trabajando {
                barra { ProgressView().controlSize(.small); Text(t) }
            }
            switch d.modo {
            case .firma:
                barra(fuerte: true) {
                    Image(systemName: "signature")
                    Text("Haz clic donde quieras poner la firma")
                    Button("Cancelar") { d.modo = .normal }.buttonStyle(.glass)
                }
            case .texto:
                barra(fuerte: true) {
                    Image(systemName: "character.cursor.ibeam")
                    Text("Haz clic donde quieras poner «\(d.textoPendiente)»").lineLimit(1)
                    Button("Cancelar") { d.modo = .normal }.buttonStyle(.glass)
                }
            case .nota:
                barra(fuerte: true) {
                    Image(systemName: "note.text")
                    Text("Haz clic donde quieras poner la nota")
                    Button("Cancelar") { d.modo = .normal }.buttonStyle(.glass)
                }
            case .tapar:
                barra(fuerte: true) {
                    Image(systemName: "rectangle.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Arrastra sobre lo que quieras tapar")
                        Text("Al guardar, esas páginas se convierten en imagen: lo tapado no se podrá recuperar ni copiar.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Listo") { d.modo = .normal }.buttonStyle(.glass)
                }
            case .recortar:
                barra(fuerte: true) {
                    Image(systemName: "crop")
                    if d.recortePendiente == nil {
                        Text("Arrastra para marcar la parte que quieres conservar")
                    } else {
                        Button("Recortar esta página") { d.recortar(todas: false) }.buttonStyle(.glassProminent)
                        Button("Recortar todas") { d.recortar(todas: true) }.buttonStyle(.glass)
                    }
                    Button("Cancelar") { d.modo = .normal; d.recortePendiente = nil }.buttonStyle(.glass)
                }
            case .normal:
                if let a = d.elegida { BarraElegida(a: a) }
            }
            if !d.busqueda.isEmpty && d.busqueda.count >= 2 {
                barra {
                    Image(systemName: "magnifyingglass")
                    if d.resultados.isEmpty {
                        Text("No aparece «\(d.busqueda)»")
                    } else {
                        Text("\(d.resultadoActual + 1) de \(d.resultados.count)").monospacedDigit()
                        Button { d.siguienteResultado(-1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.glass)
                        Button { d.siguienteResultado(1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.glass)
                    }
                }
            }
        }
        .padding(12)
    }

    private func barra<C: View>(fuerte: Bool = false, @ViewBuilder _ contenido: () -> C) -> some View {
        HStack(spacing: 12) { contenido() }
            .font(fuerte ? .headline : .callout)
            .padding(.horizontal, 16).padding(.vertical, fuerte ? 10 : 8)
            .glassEffect(fuerte ? .regular.tint(.accentColor.opacity(0.25)) : .regular, in: Capsule())
    }
}

struct BarraElegida: View {
    let a: PDFAnnotation
    @EnvironmentObject var d: Documento

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icono)
            Text(texto).lineLimit(2)
            if a is AnotacionTexto || a.esNota {
                Button("Editar") { d.editarElegida() }.buttonStyle(.glass)
            }
            Button("Borrar", role: .destructive) { d.borrarElegida() }.buttonStyle(.glass)
            Button("Listo") { d.elegir(nil) }.buttonStyle(.glass)
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
        .frame(maxWidth: 720)
    }

    private var icono: String {
        if a.esNota { return "note.text" }
        if a.esMarca { return "highlighter" }
        return "hand.draw"
    }

    private var texto: String {
        if a.esNota { return "Nota: " + (a.contents ?? "") }
        if let p = a as? AnotacionPropia, p.movible {
            return "\(p.descripcion): arrástrala para moverla · tira del punto azul para cambiar el tamaño"
        }
        return a.nombreParaUsuario
    }
}

struct Miniaturas: View {
    @EnvironmentObject var d: Documento

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { lector in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 12)], spacing: 14) {
                        ForEach(0..<d.paginas, id: \.self) { i in
                            Miniatura(i: i)
                                .id(i)
                        }
                    }
                    .padding(14)
                }
                .onChange(of: d.actual) { _, i in withAnimation { lector.scrollTo(i) } }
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
                Image(nsImage: p.thumbnail(of: CGSize(width: 220, height: 280), for: .cropBox))
                    .resizable()
                    .scaledToFit()
                    .frame(height: 140)
                    .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: elegida ? 3 : 0))
                    .id(d.version)   // se vuelve a dibujar con cada cambio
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
            Button("Insertar página en blanco detrás") { d.actual = i; d.paginaEnBlanco() }
            Button("Quitar recorte") { d.seleccion = [i]; d.quitarRecorte() }
            Button("Extraer esta página…") { d.seleccion = [i]; d.extraer() }
            Divider()
            Button("Borrar", role: .destructive) { d.seleccion = [i]; d.borrar() }
        }
    }
}

/// Números de página y marca de agua.
struct HojaSellos: View {
    @EnvironmentObject var d: Documento
    @Environment(\.dismiss) private var dismiss
    @StateObject private var numeros = Caja(true)
    @StateObject private var formato = Caja(0)
    @StateObject private var posicion = Caja(0)
    @StateObject private var marca = Caja(false)
    @StateObject private var textoMarca = Caja("CONFIDENCIAL")
    @StateObject private var opacidad = Caja(0.25)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Números de página y marca de agua").font(.title2.bold())
            Form {
                Section {
                    Toggle("Números de página", isOn: $numeros.valor)
                    Picker("Formato", selection: $formato.valor) {
                        Text("1").tag(0)
                        Text("Página 1 de \(d.paginas)").tag(1)
                        Text("1 / \(d.paginas)").tag(2)
                    }
                    .disabled(!numeros.valor)
                    Picker("Dónde", selection: $posicion.valor) {
                        Text("Abajo, en el centro").tag(0)
                        Text("Abajo, a la derecha").tag(1)
                        Text("Arriba, a la derecha").tag(2)
                    }
                    .disabled(!numeros.valor)
                }
                Section {
                    Toggle("Marca de agua", isOn: $marca.valor)
                    TextField("Texto", text: $textoMarca.valor).disabled(!marca.valor)
                    HStack {
                        Text("Intensidad")
                        Slider(value: $opacidad.valor, in: 0.08...0.6)
                    }
                    .disabled(!marca.valor)
                }
            }
            .formStyle(.grouped)
            Text("Se ponen en todas las páginas. Si vuelves a aplicar, se cambian los de antes; para quitarlos, desmarca los dos y aplica.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                Button("Aplicar") {
                    d.ponerSellos(numeros: numeros.valor, formato: formato.valor, posicion: posicion.valor,
                                  marca: marca.valor, textoMarca: textoMarca.valor, opacidad: opacidad.valor)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 480)
    }
}
