import SwiftUI
import AppKit

/// Elegir una firma guardada, o dibujar o escribir una nueva (también iniciales).
struct HojaFirma: View {
    @EnvironmentObject var d: Documento
    @Environment(\.dismiss) private var dismiss
    @StateObject private var modo = Caja(-1)
    @StateObject private var trazos = Caja<[[CGPoint]]>([])
    @StateObject private var dibujando = Caja(false)
    @StateObject private var texto = Caja("")

    private let lienzo = CGSize(width: 520, height: 200)

    var body: some View {
        VStack(spacing: 16) {
            Text("Tu firma").font(.title2.bold())
            Picker("", selection: $modo.valor) {
                if !d.firmas.isEmpty { Text("Guardadas").tag(2) }
                Text("Dibujar").tag(0)
                Text("Escribir").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 360)

            if modo.valor == 2 {
                guardadas
            } else {
                nueva
            }

            HStack {
                if modo.valor == 0 { Button("Borrar") { trazos.valor = [] }.buttonStyle(.glass) }
                if modo.valor != 2 {
                    Text("Se guarda para la próxima vez. Puedes guardar varias, por ejemplo tu firma y tus iniciales.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                if modo.valor != 2 {
                    Button("Colocar firma") { aceptar() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                        .disabled(modo.valor == 0 ? trazos.valor.isEmpty : texto.valor.isEmpty)
                }
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 580)
        .onAppear { if modo.valor == -1 { modo.valor = d.firmas.isEmpty ? 0 : 2 } }
    }

    private var guardadas: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                ForEach(d.firmas, id: \.self) { u in
                    if let img = NSImage(contentsOf: u) {
                        Button {
                            d.usarFirma(img)
                            dismiss()
                        } label: {
                            Image(nsImage: img).resizable().scaledToFit()
                                .padding(10)
                                .frame(width: 160, height: 80)
                                .background(RoundedRectangle(cornerRadius: 10).fill(.white))
                        }
                        .buttonStyle(.plain)
                        .help("Usar esta firma")
                        .overlay(alignment: .topTrailing) {
                            Button {
                                if confirmar("¿Borrar esta firma guardada?", "No se quita de los PDF que ya firmaste.", boton: "Borrar", peligroso: true) {
                                    d.borrarFirmaGuardada(u)
                                    if d.firmas.isEmpty { modo.valor = 0 }
                                }
                            } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.gray) }
                                .buttonStyle(.plain)
                                .padding(4)
                                .help("Borrar esta firma guardada")
                        }
                    }
                }
            }
            .padding(4)
        }
        .frame(width: lienzo.width, height: lienzo.height)
    }

    private var nueva: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(.white)
            RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.3))
            if modo.valor == 0 {
                TrazoFirma(trazos: trazos.valor)
                if trazos.valor.isEmpty {
                    Text("Firma aquí con el ratón o el trackpad").foregroundStyle(.gray)
                }
            } else {
                TextField("Escribe tu nombre", text: $texto.valor)
                    .textFieldStyle(.plain)
                    .font(.custom("Snell Roundhand", size: 52))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                    .padding()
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
    }

    private func aceptar() {
        let vista: AnyView
        if modo.valor == 0 {
            vista = AnyView(TrazoFirma(trazos: trazos.valor).frame(width: lienzo.width, height: lienzo.height))
        } else {
            vista = AnyView(Text(texto.valor).font(.custom("Snell Roundhand", size: 72)).foregroundStyle(.black)
                .fixedSize().padding(8))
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
