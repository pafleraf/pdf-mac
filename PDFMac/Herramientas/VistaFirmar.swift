import PDFKit
import SwiftUI

/// Firmar: dibujar la firma una vez, elegir página y colocarla arrastrando.
struct VistaFirmar: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var opciones = OpcionesFirma()
    @State private var firma = AlmacenFirma.predeterminado.cargar()
    @State private var dibujando = false
    @State private var confirmarBorrado = false
    @State private var estado = EstadoTarea.listo

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                HSplitView {
                    ajustes(origen)
                        .frame(minWidth: 320, idealWidth: 360)
                    PaginaParaColocar(url: origen, proporcion: firma?.proporcion, opciones: $opciones) { tamano in
                        firma.map { [($0.camino(en: CGRect(origin: .zero, size: tamano)), opciones.color.cg)] } ?? []
                    }
                        .frame(minWidth: 280)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres firmar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado {
                AvisoTarea(estado: estado)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            abrir(soloPDF(urls).first)
            return true
        }
        .sheet(isPresented: $dibujando) {
            LienzoFirma { nueva in
                do {
                    try AlmacenFirma.predeterminado.guardar(nueva)
                    firma = nueva
                } catch {
                    estado = .fallo(error.localizedDescription)
                }
            }
        }
        .confirmationDialog("¿Borrar la firma guardada en este Mac?", isPresented: $confirmarBorrado) {
            Button("Borrar firma", role: .destructive, action: borrarFirma)
        } message: {
            Text("Para firmar otra vez tendrás que dibujarla de nuevo.")
        }
        .navigationTitle("Firmar")
        .accionPrincipal("Firmar", desactivada: origen == nil || firma == nil || estado == .trabajando, accion: guardar)
    }

    private func ajustes(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(paginas(total))").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                    }
                }
            }
            Section("Tu firma") {
                if let firma {
                    MiniaturaFirma(firma: firma, color: opciones.color)
                        .frame(height: 70)
                    HStack {
                        Button("Dibujar otra…") { dibujando = true }
                        Button("Borrar firma…", role: .destructive) { confirmarBorrado = true }
                    }
                } else {
                    Text("Aún no has dibujado tu firma.").foregroundStyle(.secondary)
                    Button("Dibujar firma…") { dibujando = true }
                }
            }
            Section("Colocación") {
                Stepper("Página \(opciones.pagina + 1) de \(max(1, total))", value: $opciones.pagina, in: 0...max(0, total - 1))
                LabeledContent("Tamaño") {
                    Slider(value: $opciones.ancho, in: OpcionesFirma.anchos)
                }
                Picker("Color", selection: $opciones.color) {
                    ForEach(OpcionesFirma.Color.allCases) { Text($0.nombre).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Arrastra la firma en la página, o haz clic donde quieras ponerla.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Text("Es una firma dibujada, sin certificado digital (para eso está «Firmar con certificado»). Se guarda solo en este Mac. Si el PDF ya tenía una firma digital, la copia firmada la pierde.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            total = try OperacionesPDF.numeroDePaginas(url)
            origen = url
            opciones.pagina = min(opciones.pagina, max(0, total - 1))
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func borrarFirma() {
        do {
            try AlmacenFirma.predeterminado.borrar()
            firma = nil
        } catch {
            estado = .fallo("No se ha podido borrar la firma.")
        }
    }

    private func guardar() {
        guard let origen, let firma else { return }
        let actuales = opciones
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-firmado")
        estado = .trabajando
        Task {
            do {
                try await enSegundoPlano { try Firmar.firmar(origen, firma: firma, opciones: actuales, en: destino) }
                estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)»", archivos: [destino])
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}

// MARK: - Página con la firma encima

/// La página se dibuja una vez por cambio de página; la firma va encima en
/// SwiftUI con los mismos caminos que irán al PDF, así que arrastrar es inmediato.
struct PaginaParaColocar: View {
    let url: URL
    /// Alto entre ancho de lo que se coloca; nil si no hay nada que colocar.
    let proporcion: CGFloat?
    @Binding var opciones: OpcionesFirma
    /// El dibujo en el tamaño que tendrá en la página, desde la esquina superior izquierda.
    let caminos: (CGSize) -> [(camino: CGPath, color: CGColor)]
    @State private var imagen: CGImage?
    @State private var visible = CGSize(width: 1, height: 1)
    @State private var error: String?

    private struct Clave: Equatable { let url: URL; let pagina: Int }

    var body: some View {
        Group {
            if let imagen {
                Image(decorative: imagen, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .overlay { capa }
                    .shadow(radius: 2)
            } else if let error {
                Text(error).foregroundStyle(.orange).multilineTextAlignment(.center)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(.background.secondary)
        .task(id: Clave(url: url, pagina: opciones.pagina)) {
            let url = url, indice = opciones.pagina
            do {
                let (nueva, tamano) = try await enSegundoPlano {
                    guard let pagina = PDFDocument(url: url)?.page(at: indice) else { throw ErrorPDF.sinPaginas }
                    let caja = pagina.bounds(for: .cropBox)
                    let tamano = pagina.rotation % 180 == 0 ? caja.size : CGSize(width: caja.height, height: caja.width)
                    return (try Conversiones.renderizar(pagina, numero: indice + 1, ppp: 100), tamano)
                }
                guard !Task.isCancelled else { return }
                imagen = nueva
                visible = tamano
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                imagen = nil
                self.error = error.localizedDescription
            }
        }
    }

    /// Ocupa justo la imagen ajustada, así que sus coordenadas son las de la página.
    private var capa: some View {
        GeometryReader { geo in
            let escala = geo.size.width / visible.width
            if let proporcion {
                let marco = Firmar.marco(proporcion: proporcion, opciones: opciones, en: visible)
                let enVista = CGRect(x: marco.minX * escala, y: marco.minY * escala,
                                     width: marco.width * escala, height: marco.height * escala)
                ZStack(alignment: .topLeading) {
                    let alSitio = CGAffineTransform(translationX: enVista.minX, y: enVista.minY).scaledBy(x: escala, y: escala)
                    ForEach(Array(caminos(marco.size).enumerated()), id: \.offset) { _, trazo in
                        Path(trazo.camino).applying(alSitio).fill(Color(cgColor: trazo.color))
                    }
                    Path(enVista.insetBy(dx: -4, dy: -4))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { valor in
                    opciones.centro = CGPoint(x: min(max(valor.location.x / geo.size.width, 0), 1),
                                              y: min(max(valor.location.y / geo.size.height, 0), 1))
                })
            }
        }
    }
}

/// La firma guardada, en pequeño.
private struct MiniaturaFirma: View {
    let firma: Firma
    let color: OpcionesFirma.Color

    var body: some View {
        Canvas { contexto, tamano in
            var ancho = tamano.width
            ancho = min(ancho, tamano.height / firma.proporcion)
            let alto = ancho * firma.proporcion
            let marco = CGRect(x: (tamano.width - ancho) / 2, y: (tamano.height - alto) / 2, width: ancho, height: alto)
            contexto.fill(Path(firma.camino(en: marco)), with: .color(Color(cgColor: color.cg)))
        }
    }
}

// MARK: - Lienzo para dibujar

struct LienzoFirma: View {
    let alGuardar: (Firma) -> Void
    @Environment(\.dismiss) private var cerrar
    @State private var trazos: [[CGPoint]] = []
    @State private var actual: [CGPoint] = []

    private var firma: Firma? { Firma(dibujo: trazos) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dibuja tu firma").font(.headline)
            Text("Con el ratón, o en el trackpad manteniéndolo pulsado mientras mueves el dedo.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Canvas { contexto, tamano in
                // Línea de apoyo.
                var linea = Path()
                linea.move(to: CGPoint(x: 24, y: tamano.height * 0.72))
                linea.addLine(to: CGPoint(x: tamano.width - 24, y: tamano.height * 0.72))
                contexto.stroke(linea, with: .color(.gray.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                for trazo in trazos + [actual] where !trazo.isEmpty {
                    var camino = Path()
                    camino.move(to: trazo[0])
                    if trazo.count == 1 {
                        camino.addEllipse(in: CGRect(x: trazo[0].x - 1.5, y: trazo[0].y - 1.5, width: 3, height: 3))
                    } else {
                        for punto in trazo.dropFirst() { camino.addLine(to: punto) }
                    }
                    contexto.stroke(camino, with: .color(.black),
                                    style: StrokeStyle(lineWidth: Firma.grosorLienzo, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: 560, height: 220)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { valor in
                    let p = valor.location
                    guard p.x >= 0, p.y >= 0, p.x <= 560, p.y <= 220 else { return }
                    actual.append(p)
                }
                .onEnded { _ in
                    if !actual.isEmpty { trazos.append(actual) }
                    actual = []
                })
            HStack {
                Button("Borrar") { trazos = []; actual = [] }
                    .disabled(trazos.isEmpty)
                Spacer()
                Button("Cancelar") { cerrar() }
                    .keyboardShortcut(.cancelAction)
                Button("Guardar firma") {
                    guard let firma else { return }
                    alGuardar(firma)
                    cerrar()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(firma == nil)
            }
        }
        .padding(20)
    }
}
