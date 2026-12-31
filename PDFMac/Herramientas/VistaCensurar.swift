import PDFKit
import SwiftUI

/// Censurar: marcar lo que se tapa (a mano, buscando o detectando datos),
/// revisarlo página a página y guardar una copia sin nada debajo.
struct VistaCensurar: View {
    @State private var origen: URL?
    @State private var documento: PDFDocument?
    @State private var textos: [TextoPagina]?
    @State private var leidas = 0
    @State private var sesion = SesionEdicion<[MarcaCensura]>([])
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control
    @FocusState private var enBusqueda: Bool
    @State private var pagina = 0
    @State private var busqueda = ""
    @State private var avisoBusqueda: String?
    @State private var tipos: Set<TipoDato> = [.dni, .telefono, .correo]
    @AppStorage("censuraQuitarMetadatos") private var quitarMetadatos = true
    @State private var estado = EstadoTarea.listo
    @State private var lectura: Task<Void, Never>?

    private var marcas: [MarcaCensura] { sesion.actual }
    /// Cada cambio hecho desde la lista o la página es un paso.
    private var marcasEditables: Binding<[MarcaCensura]> {
        Binding { sesion.actual } set: { nuevas in sesion.cambiar { $0 = nuevas } }
    }

    private var sePuedeGuardar: Bool { origen != nil && activas > 0 && estado != .trabajando }
    private var total: Int { documento?.pageCount ?? 0 }
    private var activas: Int { marcas.filter { $0.activa && !$0.rects.isEmpty }.count }

    var body: some View {
        VStack(spacing: 0) {
            if let origen, let documento {
                HSplitView {
                    ajustes(origen)
                        .frame(minWidth: 330, idealWidth: 370, maxWidth: 480)
                    VStack(spacing: 0) {
                        PaginaParaCensurar(url: origen, pagina: pagina, tamano: Censura.tamanoVisible(documento.page(at: pagina) ?? PDFPage()),
                                           marcas: marcasEditables)
                        Divider()
                        TiraMiniaturas(url: origen, total: total, marcas: marcas, pagina: $pagina)
                            .frame(height: 112)
                    }
                    .frame(minWidth: 360)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres censurar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado {
                if leyendo {
                    ProgressView().controlSize(.small)
                    Text("Leyendo el texto… página \(leidas) de \(total) (las escaneadas tardan más)")
                        .foregroundStyle(.secondary)
                } else {
                    AvisoTarea(estado: estado)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            abrir(soloPDF(urls).first)
            return true
        }
        .preguntaSinGuardar($pendiente, guardable: sePuedeGuardar, sinGuardar: { sesion.sinGuardar }, guardar: guardarCopia)
        .onDisappear { lectura?.cancel() }
        .navigationTitle("Censurar PDF")
        .accionPrincipal("Censurar y guardar", desactivada: !sePuedeGuardar) { Task { await control.guardar(guardarCopia) } }
        .toolbar {
            ToolbarItemGroup {
                // En el buscador, ⌘Z deshace lo tecleado.
                BotonesHistorial(sesion: sesion, activos: origen != nil && !enBusqueda) { sesion.deshacer() } rehacer: { sesion.rehacer() }
            }
        }
    }

    private var leyendo: Bool { documento != nil && textos == nil && lectura != nil }

    // MARK: Panel de la izquierda

    private func ajustes(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(paginas(total))").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }.disabled(estado == .trabajando)
                    }
                }
            }
            Section("Buscar texto") {
                HStack {
                    TextField("Nombre, número…", text: $busqueda)
                        .onSubmit(buscar)
                        .focused($enBusqueda)
                    Button("Marcar", action: buscar)
                        .disabled(textos == nil || busqueda.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let avisoBusqueda {
                    Text(avisoBusqueda).font(.callout).foregroundStyle(.secondary)
                }
                Text("Marca todas las veces que aparece, como palabra completa y sin distinguir mayúsculas ni tildes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Detectar datos") {
                ForEach(TipoDato.allCases) { tipo in
                    Toggle(isOn: Binding(
                        get: { tipos.contains(tipo) },
                        set: { if $0 { tipos.insert(tipo) } else { tipos.remove(tipo) } }
                    )) {
                        Text(tipo.nombre)
                        Text(tipo.ejemplo)
                    }
                }
                Button("Detectar", action: detectar)
                    .disabled(textos == nil || tipos.isEmpty)
                Text("Ayuda a encontrarlos, pero no garantiza que estén todos. Revisa cada página.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                if marcas.isEmpty {
                    Text("Aún no hay nada marcado. También puedes arrastrar sobre la página para tapar una zona a mano.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(marcasEditables) { $marca in
                        FilaMarca(marca: $marca, actual: marca.pagina == pagina,
                                  ir: { pagina = marca.pagina },
                                  quitar: { sesion.cambiar { $0.removeAll { $0.id == marca.id } } })
                    }
                }
            } header: {
                HStack {
                    Text(marcas.isEmpty ? "Marcas" : "Marcas · \(activas) de \(marcas.count) se taparán")
                    Spacer()
                    if !marcas.isEmpty {
                        Button("Quitar todas") { sesion.cambiar { $0 = [] } }
                            .buttonStyle(.link)
                            .font(.callout)
                    }
                }
            }
            Section {
                Toggle("Quitar título, autor y marcadores del documento", isOn: $quitarMetadatos)
                Text("Las páginas con marcas se guardan como imagen con el texto no tapado encima, así que siguen pudiéndose buscar y copiar. Las demás no cambian. Siempre se quitan los adjuntos, los formularios y las notas o enlaces que repitan lo tapado.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Acciones

    private func abrir(_ url: URL?) {
        guard let url, estado != .trabajando else { return }
        if sesion.sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func cargar(_ url: URL) {
        lectura?.cancel()
        do {
            let abierto = try OperacionesPDF.abrir(url)
            documento = abierto
            origen = url
            sesion = SesionEdicion([])
            pagina = 0
            textos = nil
            leidas = 0
            avisoBusqueda = nil
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
            return
        }
        lectura = Task {
            do {
                let leido = try await Censura.leer(url) { hechas, _ in
                    Task { @MainActor in leidas = hechas }
                }
                guard !Task.isCancelled, origen == url else { return }
                textos = leido
                let reconocidas = leido.filter(\.reconocida).count
                if reconocidas > 0 {
                    avisoBusqueda = "\(paginas(reconocidas).capitalizedFirst) sin texto se han leído reconociendo la imagen: puede haber errores."
                }
            } catch is CancellationError {
            } catch {
                guard origen == url else { return }
                estado = .fallo(error.localizedDescription)
            }
            lectura = nil
        }
    }

    private func buscar() {
        guard let textos, let documento else { return }
        let nuevas = Censura.buscar(busqueda, en: textos, documento: documento)
        let anadidas = anadir(nuevas)
        if nuevas.isEmpty {
            avisoBusqueda = "«\(busqueda.trimmingCharacters(in: .whitespaces))» no aparece en el documento."
        } else {
            avisoBusqueda = "\(veces(nuevas.count)) en \(paginas(Set(nuevas.map(\.pagina)).count))"
                + (anadidas < nuevas.count ? " (\(nuevas.count - anadidas) ya estaban marcadas)." : ".")
            busqueda = ""
            if let primera = nuevas.first?.pagina { pagina = primera }
        }
    }

    private func detectar() {
        guard let textos, let documento else { return }
        let nuevas = Censura.detectar(tipos, en: textos, documento: documento)
        let anadidas = anadir(nuevas)
        avisoBusqueda = nuevas.isEmpty
            ? "No se ha encontrado ningún dato de esos tipos."
            : "Detectados \(nuevas.count) datos; \(anadidas) nuevos. Desmarca los que no quieras tapar."
        if let primera = nuevas.first?.pagina, anadidas > 0 { pagina = primera }
    }

    /// Añade las que no estaban ya (mismo trozo de la misma página).
    private func anadir(_ nuevas: [MarcaCensura]) -> Int {
        var anadidas = 0, marcas = marcas
        for marca in nuevas {
            let repetida = marcas.contains { otra in
                otra.pagina == marca.pagina && otra.rango != nil && otra.rango == marca.rango
            }
            if !repetida {
                marcas.append(marca)
                anadidas += 1
            }
        }
        // Por página y, dentro de cada una, de arriba abajo.
        marcas.sort { ($0.pagina, -($0.rects.first?.maxY ?? 0)) < ($1.pagina, -($1.rects.first?.maxY ?? 0)) }
        sesion.cambiar { $0 = marcas }
        return anadidas
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let origen, sePuedeGuardar else { return false }
        let lista = marcas, limpiar = quitarMetadatos
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-censurado")
        estado = .trabajando
        do {
            let resultado = try await enSegundoPlano {
                try Censura.censurar(origen, marcas: lista, quitarMetadatos: limpiar, en: destino)
            }
            var mensaje = "Guardado «\(destino.lastPathComponent)» · \(paginas(resultado.paginas)) tapadas"
                .replacingOccurrences(of: "1 página tapadas", with: "1 página tapada")
            if resultado.notasQuitadas > 0 {
                mensaje += " · quitadas \(resultado.notasQuitadas) notas o enlaces con texto tapado"
            }
            sesion.seHaGuardado(lista)
            estado = .hecho(mensaje: mensaje, archivos: [destino])
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }

    private func veces(_ n: Int) -> String { n == 1 ? "Aparece 1 vez" : "Aparece \(n) veces" }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Fila de la lista de marcas

private struct FilaMarca: View {
    @Binding var marca: MarcaCensura
    let actual: Bool
    let ir: () -> Void
    let quitar: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: $marca.activa).labelsHidden()
            Button(action: ir) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(titulo).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(marca.activa ? .primary : .secondary)
                    Text(detalle).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: quitar) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Quitar esta marca")
        }
        .padding(.vertical, 1)
        .listRowBackground(actual ? Color.accentColor.opacity(0.08) : nil)
    }

    private var titulo: String {
        if marca.origen == .manual { return "Zona dibujada a mano" }
        return marca.texto
    }

    private var detalle: String {
        let donde = "Página \(marca.pagina + 1)"
        if marca.rects.isEmpty { return donde + " · no se sabe dónde está: no se puede tapar" }
        switch marca.origen {
        case .manual: return donde
        case .busqueda: return donde + " · búsqueda"
        case let .dato(tipo): return donde + " · " + tipo.nombre.lowercased()
        }
    }
}

// MARK: - Página con las marcas encima

private struct PaginaParaCensurar: View {
    let url: URL
    let pagina: Int
    let tamano: CGSize
    @Binding var marcas: [MarcaCensura]
    @State private var imagen: CGImage?
    @State private var error: String?
    @State private var arrastre: CGRect?

    private struct Clave: Equatable { let url: URL; let pagina: Int }

    var body: some View {
        VStack(spacing: 0) {
            Text("Arrastra sobre la página para tapar una zona. Pulsa una marca para dejarla sin tapar o volver a taparla.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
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
            .padding([.horizontal, .bottom], 16)
        }
        .background(.background.secondary)
        .task(id: Clave(url: url, pagina: pagina)) {
            let url = url, indice = pagina
            do {
                let nueva = try await enSegundoPlano {
                    guard let pagina = PDFDocument(url: url)?.page(at: indice) else { throw ErrorPDF.sinPaginas }
                    return try Conversiones.renderizar(pagina, numero: indice + 1, ppp: Censura.pppQueCabe(pagina, maximo: 110))
                }
                guard !Task.isCancelled else { return }
                imagen = nueva
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                imagen = nil
                self.error = error.localizedDescription
            }
        }
    }

    /// Ocupa justo la imagen ajustada. Las marcas van en puntos de la página
    /// con el origen abajo; la vista, con el origen arriba.
    private var capa: some View {
        GeometryReader { geo in
            let escala = geo.size.width / max(1, tamano.width)
            let enVista = { (r: CGRect) in
                CGRect(x: r.minX * escala, y: (tamano.height - r.maxY) * escala, width: r.width * escala, height: r.height * escala)
            }
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3)
                        .onChanged { valor in
                            arrastre = CGRect(x: min(valor.startLocation.x, valor.location.x),
                                              y: min(valor.startLocation.y, valor.location.y),
                                              width: abs(valor.location.x - valor.startLocation.x),
                                              height: abs(valor.location.y - valor.startLocation.y))
                                .intersection(CGRect(origin: .zero, size: geo.size))
                        }
                        .onEnded { _ in
                            defer { arrastre = nil }
                            guard let arrastre, arrastre.width >= 4, arrastre.height >= 4 else { return }
                            let rect = CGRect(x: arrastre.minX / escala, y: tamano.height - arrastre.maxY / escala,
                                              width: arrastre.width / escala, height: arrastre.height / escala)
                            marcas.append(MarcaCensura(pagina: pagina, rects: [rect], texto: "", origen: .manual))
                        })
                ForEach($marcas) { $marca in
                    if marca.pagina == pagina {
                        ForEach(Array(marca.rects.enumerated()), id: \.offset) { _, rect in
                            let r = enVista(rect)
                            Rectangle()
                                .fill(marca.activa ? Color.black.opacity(0.85) : Color.clear)
                                .overlay(Rectangle().stroke(marca.activa ? Color.red : Color.secondary,
                                                            style: StrokeStyle(lineWidth: 1, dash: marca.activa ? [] : [4, 3])))
                                .frame(width: max(r.width, 2), height: max(r.height, 2))
                                .offset(x: r.minX, y: r.minY)
                                .onTapGesture { marca.activa.toggle() }
                                .help(marca.origen == .manual ? "Zona dibujada a mano" : marca.texto)
                        }
                    }
                }
                if let arrastre {
                    Rectangle()
                        .fill(Color.black.opacity(0.5))
                        .overlay(Rectangle().stroke(Color.red, lineWidth: 1))
                        .frame(width: arrastre.width, height: arrastre.height)
                        .offset(x: arrastre.minX, y: arrastre.minY)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

// MARK: - Miniaturas

private struct TiraMiniaturas: View {
    let url: URL
    let total: Int
    let marcas: [MarcaCensura]
    @Binding var pagina: Int

    var body: some View {
        ScrollViewReader { lector in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(0..<total, id: \.self) { indice in
                        let cuantas = marcas.filter { $0.pagina == indice && $0.activa && !$0.rects.isEmpty }.count
                        Button { pagina = indice } label: {
                            VStack(spacing: 3) {
                                Miniatura(url: url, indice: indice)
                                    .frame(width: 60, height: 72)
                                    .overlay(alignment: .topTrailing) {
                                        if cuantas > 0 {
                                            Text("\(cuantas)")
                                                .font(.caption2.bold())
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(Capsule().fill(.red))
                                                .offset(x: 4, y: -4)
                                        }
                                    }
                                    .overlay(RoundedRectangle(cornerRadius: 2)
                                        .stroke(indice == pagina ? Color.accentColor : .clear, lineWidth: 2))
                                Text("\(indice + 1)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .id(indice)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: pagina) { _, nueva in
                withAnimation { lector.scrollTo(nueva, anchor: .center) }
            }
        }
    }
}

private struct Miniatura: View {
    let url: URL
    let indice: Int
    @State private var imagen: CGImage?

    var body: some View {
        Group {
            if let imagen {
                Image(decorative: imagen, scale: 1).resizable().scaledToFit().shadow(radius: 1)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: indice) {
            let url = url, indice = indice
            imagen = try? await enSegundoPlano {
                guard let pagina = PDFDocument(url: url)?.page(at: indice) else { throw ErrorPDF.sinPaginas }
                return try Conversiones.renderizar(pagina, numero: indice + 1, ppp: 14)
            }
        }
    }
}
