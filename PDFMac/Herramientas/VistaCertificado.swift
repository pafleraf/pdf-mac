import SwiftUI

/// Firmar con certificado: elegir uno del Llavero, decidir si se ve y dónde.
/// Si el PDF ya trae firmas, se comprueban al abrirlo.
struct VistaCertificado: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var firmas: [FirmaEncontrada] = []
    @State private var falloFirmas: String?
    @State private var comprobando = false
    @State private var firmantes: [Firmante]?
    @State private var elegido: Data?
    @State private var visible = true
    @State private var conDibujo = false
    @State private var sitio = OpcionesFirma(ancho: 0.42)
    @State private var motivo = ""
    @State private var lugar = ""
    @State private var fecha = Date.now
    @State private var estado = EstadoTarea.listo
    private let dibujada = AlmacenFirma.predeterminado.cargar()

    private var firmante: Firmante? { firmantes?.first { $0.id == elegido } }
    private var opciones: FirmaDigital.Opciones {
        .init(sitio: visible ? sitio : nil, dibujada: visible && conDibujo ? dibujada : nil,
              motivo: motivo.trimmingCharacters(in: .whitespacesAndNewlines), lugar: lugar.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                HSplitView {
                    ajustes(origen)
                        .frame(minWidth: 340, idealWidth: 400)
                    PaginaParaColocar(url: origen, proporcion: visible && firmante != nil ? RecuadroFirma.proporcion : nil, opciones: $sitio) { tamano in
                        firmante.map { FirmaDigital.recuadro($0.datos, opciones, fecha: fecha).caminos(en: tamano) } ?? []
                    }
                    .frame(minWidth: 280)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres firmar o comprobar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado {
                AvisoTarea(estado: estado)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            abrir(soloPDF(urls).first)
            return true
        }
        .task { await buscar() }
        .navigationTitle("Firmar con certificado")
        .accionPrincipal("Firmar", desactivada: origen == nil || firmante == nil || estado == .trabajando, accion: guardar)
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
            firmasQueTrae
            certificados
            Section("Recuadro") {
                Toggle("Enseñar la firma en una página", isOn: $visible)
                if visible {
                    Stepper("Página \(sitio.pagina + 1) de \(max(1, total))", value: $sitio.pagina, in: 0...max(0, total - 1))
                    LabeledContent("Tamaño") {
                        Slider(value: $sitio.ancho, in: 0.2...OpcionesFirma.anchos.upperBound)
                    }
                    Toggle("Añadir mi firma dibujada", isOn: $conDibujo)
                        .disabled(dibujada == nil)
                    if dibujada == nil {
                        nota("Aún no has dibujado tu firma. Se hace en «Firmar».")
                    } else if conDibujo {
                        Picker("Color", selection: $sitio.color) {
                            ForEach(OpcionesFirma.Color.allCases) { Text($0.nombre).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    nota("Arrastra el recuadro en la página, o haz clic donde quieras ponerlo.")
                } else {
                    nota("La firma vale igual. Quien reciba el PDF la verá en el panel de firmas de su lector.")
                }
            }
            Section("Datos opcionales") {
                TextField("Motivo", text: $motivo, prompt: Text("Conformidad"))
                TextField("Lugar", text: $lugar, prompt: Text("Ciudad"))
            }
            Section {
                nota("La firma se añade al final del archivo sin tocar lo que ya había, así que las firmas anteriores siguen valiendo. La hora es la de este Mac, sin sello de tiempo oficial. Nada sale a internet.")
            }
        }
        .formStyle(.grouped)
    }

    private func nota(_ texto: String) -> some View {
        Text(texto).font(.callout).foregroundStyle(.secondary)
    }

    // MARK: Firmas que ya trae

    @ViewBuilder private var firmasQueTrae: some View {
        if comprobando {
            Section("Firmas que ya tiene") { ProgressView("Comprobando…").controlSize(.small) }
        } else if let falloFirmas {
            Section("Firmas que ya tiene") { nota("No se han podido comprobar. \(falloFirmas)") }
        } else if !firmas.isEmpty {
            Section("Firmas que ya tiene") {
                ForEach(firmas) { FilaFirma(firma: $0) }
                nota("La fecha la pone el ordenador de quien firma. No se mira si el certificado está anulado, porque para eso hace falta internet.")
            }
        }
    }

    // MARK: Certificados

    @ViewBuilder private var certificados: some View {
        Section("Tu certificado") {
            if let firmantes {
                let sirven = firmantes.filter { $0.datos.problema(en: .now) == nil }, otros = firmantes.filter { $0.datos.problema(en: .now) != nil }
                if sirven.isEmpty {
                    nota("No hay ningún certificado que sirva para firmar en el Llavero de este Mac. Si lo tienes en un archivo .p12 o .pfx, ábrelo con doble clic para añadirlo.")
                }
                ForEach(sirven) { f in
                    Button { elegido = f.id } label: { FilaCertificado(datos: f.datos, elegido: f.id == elegido) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(f.id == elegido ? .isSelected : [])
                }
                if !otros.isEmpty {
                    DisclosureGroup("No sirven para firmar (\(otros.count))") {
                        ForEach(otros) { FilaCertificado(datos: $0.datos, elegido: false) }
                    }
                }
                Button("Buscar otra vez") { Task { await buscar() } }
                if let firmante {
                    nota(firmante.datos.llevaDocumento
                        ? "Tu certificado lleva dentro tu DNI o NIE. No se escribe en la página, pero quien reciba el PDF puede verlo al mirar los detalles de la firma."
                        : "El certificado va dentro del PDF: quien lo reciba puede ver todos sus datos.")
                }
            } else {
                ProgressView("Buscando en el Llavero…").controlSize(.small)
            }
        }
    }

    // MARK: Acciones

    private func buscar() async {
        let lista = await Task.detached { Firmante.delLlavero() }.value
        firmantes = lista
        let sirven = lista.filter { $0.datos.problema(en: .now) == nil }
        if !sirven.contains(where: { $0.id == elegido }) { elegido = sirven.count == 1 ? sirven[0].id : nil }
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            total = try OperacionesPDF.numeroDePaginas(url)
        } catch {
            estado = .fallo(error.localizedDescription)
            return
        }
        origen = url
        sitio.pagina = min(sitio.pagina, max(0, total - 1))
        fecha = .now
        estado = .listo
        firmas = []
        falloFirmas = nil
        comprobando = true
        Task {
            let resultado: Result<[FirmaEncontrada], any Error>
            do { resultado = .success(try await ComprobarFirmas.leer(url)) } catch { resultado = .failure(error) }
            // Mientras tanto se ha podido abrir otro.
            guard origen == url else { return }
            comprobando = false
            switch resultado {
            case let .success(lista):
                firmas = lista
                if !lista.isEmpty { sitio.centro = FirmaDigital.sitioLibre(url, sitio) }
            case let .failure(error): falloFirmas = error.localizedDescription
            }
        }
    }

    private func guardar() {
        guard let origen, let firmante else { return }
        let actuales = opciones
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-firmado-digital")
        estado = .trabajando
        Task {
            do {
                try await FirmaDigital.firmar(origen, con: firmante, opciones: actuales, en: destino)
                let mensaje = "Guardado «\(destino.lastPathComponent)»"
                if let sitio = actuales.sitio, FirmaDigital.recortada(origen, pagina: sitio.pagina) {
                    estado = .hechoConAviso(mensaje: "\(mensaje). La página está recortada y Vista Previa puede no enseñar el recuadro; la firma vale igual.", archivos: [destino])
                } else {
                    estado = .hecho(mensaje: mensaje, archivos: [destino])
                }
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}

private struct FilaCertificado: View {
    let datos: DatosCertificado
    let elegido: Bool

    var body: some View {
        let problema = datos.problema(en: .now)
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: problema != nil ? "nosign" : elegido ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(elegido ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(datos.nombre)
                Text("\(datos.emisor) · \(problema ?? "Caduca el \(datos.hasta.formatted(date: .long, time: .omitted))")")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(problema == nil ? .primary : .secondary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct FilaFirma: View {
    let firma: FirmaEncontrada

    var body: some View {
        let (icono, color) = aspecto
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: icono).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(firma.firmante?.nombre ?? "Firma sin identificar")
                if let fecha = firma.fecha { detalle(fecha.formatted(date: .long, time: .shortened)) }
                ForEach(firma.explicacion, id: \.self) { detalle($0) }
                if !firma.motivo.isEmpty { detalle("Motivo: \(firma.motivo)") }
                if !firma.lugar.isEmpty { detalle("Lugar: \(firma.lugar)") }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func detalle(_ texto: String) -> some View {
        Text(texto).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var aspecto: (String, Color) {
        switch firma.integridad {
        case .alterada: ("xmark.seal.fill", .red)
        case .noComprobable: ("questionmark.circle", .secondary)
        case .correcta: firma.confianza == .desconocida || !firma.llegaAlFinal ? ("exclamationmark.triangle.fill", .orange) : ("checkmark.seal.fill", .green)
        }
    }
}
