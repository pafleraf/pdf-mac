import SwiftUI

/// Extraer tablas: a la izquierda las que se han encontrado y a la derecha la
/// página con la elegida marcada y sus celdas, que se pueden corregir.
struct VistaTablas: View {
    private struct Clave: Equatable, Sendable {
        let url: URL
        let pagina: Int
        let marco: CGRect
    }

    /// Una tabla con lo que se guardaría de ella.
    private struct Lista: Identifiable {
        let tabla: TablaExtraida
        let nombre: String
        let paginas: String
        var contenido: ConversorValores.Resultado
        var anchos: [CGFloat]
        var id: UUID { tabla.id }
    }

    @State private var origen: URL?
    @State private var piezas: [PiezaTabla] = []
    @State private var listas: [Lista] = []
    /// Las que no se guardan.
    @State private var fuera: Set<UUID> = []
    @State private var elegida: UUID?
    /// Cuál de las páginas de la tabla elegida se ve.
    @State private var trozo = 0
    @State private var unir = true
    @State private var convertir = true
    @State private var decimales = ConversorValores.Decimales.automatico
    @State private var formato = GuardarTablas.Formato.hojas
    /// Las celdas como estaban al abrir o al guardar por última vez.
    @State private var guardadas: [[[String]]] = []
    @State private var memoria = ConversorValores.Memoria()
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control
    @State private var estado = EstadoTarea.listo
    @State private var avance: String?
    @State private var tarea: Task<Void, Never>?

    private var textos: [[[String]]] { piezas.map(\.celdas) }
    private var sePuedeGuardar: Bool { !paraGuardar.isEmpty && !trabajando }
    /// Las piezas de las tablas marcadas.
    private var piezasParaGuardar: Set<Int> { Set(paraGuardar.flatMap(\.tabla.piezas)) }
    private var quedanFuera: Bool {
        let dentro = piezasParaGuardar
        return piezas.indices.contains { !dentro.contains($0) && guardadas.indices.contains($0) && piezas[$0].celdas != guardadas[$0] }
    }

    /// Mientras se guarda se puede seguir corrigiendo; mientras se buscan tablas, no.
    private var buscando: Bool { trabajando && avance != nil }
    private var trabajando: Bool { estado == .trabajando }
    private var lista: Lista? { listas.first { $0.id == elegida } }
    private var paraGuardar: [Lista] { listas.filter { !fuera.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            if let origen, !listas.isEmpty {
                HSplitView {
                    panel(origen).frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
                    if let lista {
                        VSplitView {
                            previa(origen, lista).frame(minHeight: 130, idealHeight: 320)
                            celdas(lista).frame(minHeight: 150)
                        }
                        .frame(minWidth: 420, maxWidth: .infinity)
                    } else {
                        ContentUnavailableView("Elige una tabla", systemImage: "tablecells").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .disabled(buscando)
            } else {
                ZonaSoltar(texto: "Elige el PDF con las tablas") { abrir(Dialogos.elegirPDF(varios: false).first) }
                    .disabled(trabajando)
            }
            BarraEstado {
                if trabajando {
                    ProgressView().controlSize(.small)
                    Text(avance ?? "Guardando…")
                } else {
                    AvisoTarea(estado: estado)
                }
            } acciones: {
                if avance != nil { Button("Cancelar") { tarea?.cancel() } }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .preguntaSinGuardar($pendiente, nota: quedanFuera ? "Hay correcciones en tablas sin marcar, que no se guardan." : "", guardable: sePuedeGuardar, sinGuardar: { textos != guardadas }, guardar: guardarCopia)
        .onChange(of: elegida) { trozo = 0 }
        .onChange(of: unir) { rehacer() }
        .onChange(of: convertir) { rehacer() }
        .onChange(of: decimales) { rehacer() }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Extraer tablas")
        .accionPrincipal(paraGuardar.count == 1 ? "Guardar 1 tabla" : "Guardar \(paraGuardar.count) tablas", atajo: KeyboardShortcut("s"), desactivada: !sePuedeGuardar) { tarea = Task { await control.guardar(guardarCopia) } }
    }

    // MARK: Lista de tablas

    private func panel(_ origen: URL) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(origen.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }.disabled(trabajando)
            }
            .padding(12)
            Divider()
            List(selection: $elegida) {
                ForEach(listas) { fila($0).tag($0.id) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Picker("Guardar como", selection: $formato) {
                    ForEach(GuardarTablas.Formato.allCases) { Text($0.rawValue).tag($0) }
                }
                if piezas.contains(where: \.sigue) {
                    Toggle("Unir las que siguen en otra página", isOn: $unir)
                }
                Toggle("Convertir números y fechas", isOn: $convertir)
                    .help("Los códigos con ceros delante, los teléfonos y las fechas dudosas se quedan como texto")
                Picker("Decimales", selection: $decimales) {
                    ForEach(ConversorValores.Decimales.allCases) { Text($0.rawValue).tag($0) }
                }
                .disabled(!convertir)
            }
            .padding(12)
        }
    }

    private func fila(_ l: Lista) -> some View {
        HStack {
            Toggle("Guardar \(l.nombre)", isOn: Binding { !fuera.contains(l.id) } set: { if $0 { fuera.remove(l.id) } else { fuera.insert(l.id) } })
                .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(l.nombre).fontWeight(.medium)
                Text("\(l.paginas) · \(l.tabla.filas.count) × \(l.contenido.valores.first?.count ?? 0)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            let n = dudosas(l)
            if n > 0 {
                Label("\(n)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .help(n == 1 ? "1 celda por revisar" : "\(n) celdas por revisar")
            }
        }
        .padding(.vertical, 2)
    }

    private func dudosas(_ l: Lista) -> Int {
        // Las de una cabecera repetida que se ha quitado no cuentan.
        l.tabla.piezas.reduce(0) { n, p in
            let primera = l.tabla.filas.first { $0.pieza == p }?.fila ?? 0
            return n + piezas[p].dudosas.count { $0.fila >= primera }
        }
    }

    // MARK: Página y celdas

    private func previa(_ origen: URL, _ l: Lista) -> some View {
        let numero = min(trozo, l.tabla.piezas.count - 1), pieza = piezas[l.tabla.piezas[numero]]
        return VStack(spacing: 0) {
            PreviaPagina(clave: Clave(url: origen, pagina: pieza.pagina, marco: pieza.marco)) {
                try Self.pagina(origen, pieza)
            }
            if l.tabla.piezas.count > 1 {
                HStack {
                    Button("Página anterior", systemImage: "chevron.left") { trozo = numero - 1 }.disabled(numero == 0)
                    Text("Página \(pieza.pagina + 1)").monospacedDigit()
                    Button("Página siguiente", systemImage: "chevron.right") { trozo = numero + 1 }.disabled(numero + 1 == l.tabla.piezas.count)
                }
                .labelStyle(.iconOnly)
                .padding(6)
            }
        }
    }

    /// La página, derecha, con la tabla marcada.
    nonisolated private static func pagina(_ url: URL, _ pieza: PiezaTabla) throws -> CGImage {
        let indice = pieza.pagina, marco = pieza.marco
        let documento = try OperacionesPDF.abrir(url)
        guard let p = documento.page(at: indice) else { throw ErrorPDF.paginaFueraDeRango(indice + 1, total: documento.pageCount) }
        p.rotation += pieza.giro
        let imagen = try Conversiones.renderizar(p, numero: indice + 1, ppp: 110)
        let (w, h) = (CGFloat(imagen.width), CGFloat(imagen.height))
        guard let ctx = CGContext(data: nil, width: imagen.width, height: imagen.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return imagen }
        ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: w, height: h))
        let zona = CGRect(x: marco.minX * w, y: marco.minY * h, width: marco.width * w, height: marco.height * h).insetBy(dx: -5, dy: -5)
        ctx.setFillColor(red: 0, green: 0.45, blue: 1, alpha: 0.08)
        ctx.fill(zona)
        ctx.setStrokeColor(red: 0, green: 0.45, blue: 1, alpha: 0.9)
        ctx.stroke(zona, width: 3)
        return ctx.makeImage() ?? imagen
    }

    private func celdas(_ l: Lista) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(avisos(l), id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                Text("Haz clic en una celda para corregirla. A la derecha, lo que se guarda como número o fecha.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            ScrollViewReader { lector in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(l.tabla.filas.indices, id: \.self) { f in
                            HStack(spacing: 0) {
                                Text("\(f + 1)").font(.caption).monospacedDigit().foregroundStyle(.tertiary).frame(width: 36)
                                ForEach(l.anchos.indices, id: \.self) { celda(l, f, $0) }
                            }
                            .id(f)
                        }
                    }
                    .frame(width: 36 + l.anchos.reduce(0, +), alignment: .leading)
                    .padding(8)
                }
                .defaultScrollAnchor(.topLeading)
                // Al pasar de página, las celdas van a su primera fila.
                .onChange(of: trozo) {
                    guard l.tabla.piezas.indices.contains(trozo),
                          let f = l.tabla.filas.firstIndex(where: { $0.pieza == l.tabla.piezas[trozo] }) else { return }
                    lector.scrollTo(f, anchor: .topLeading)
                }
            }
        }
    }

    private func celda(_ l: Lista, _ f: Int, _ c: Int) -> some View {
        let sitio = l.tabla.filas[f], valor = l.contenido.valores[f][c]
        let dudosa = piezas[sitio.pieza].dudosas.contains(CeldaMD(fila: sitio.fila, columna: c))
        return TextField("Fila \(f + 1), columna \(c + 1)", text: Binding {
            piezas.indices.contains(sitio.pieza) ? piezas[sitio.pieza].celdas[sitio.fila][c] : ""
        } set: { corregir(sitio, c, $0) }, prompt: Text(dudosa ? "¿?" : ""))
            .textFieldStyle(.plain)
            .labelsHidden()
            .fontWeight(f == 0 && l.contenido.cabecera ? .semibold : .regular)
            .multilineTextAlignment(valor == .vacio || valor.esTexto ? .leading : .trailing)
            .padding(.horizontal, 6)
            .frame(width: l.anchos[c], height: 24)
            .background(dudosa ? Color.orange.opacity(0.25) : .clear)
            .border(.separator, width: 0.5)
    }

    private func avisos(_ l: Lista) -> [String] {
        var salida: [String] = []
        if l.tabla.piezas.contains(where: { piezas[$0].reconocida }) {
            let n = dudosas(l)
            salida.append("Texto leído de un escaneo: revisa las cifras."
                + (n == 0 ? "" : n == 1 ? " En naranja, la celda que más ha costado leer." : " En naranja, las \(n) celdas que más han costado."))
        }
        if l.contenido.ambiguas > 0 {
            let ejemplo = zip(l.tabla.filas, l.contenido.valores).lazy.flatMap { sitio, valores in
                zip(piezas[sitio.pieza].celdas[sitio.fila], valores)
            }.first { texto, valor in Cifra(texto)?.ambigua == true && !valor.esTexto }
            if let ejemplo, case let .numero(n, _) = ejemplo.1 {
                let claro = n.formatted(.number.locale(Locale(identifier: "es_ES")).grouping(.never).precision(.fractionLength(0...15)))
                salida.append("«\(ejemplo.0)» se puede leer de dos formas: se guarda como \(claro). Si no es así, cambia «Decimales».")
            }
        }
        if l.contenido.fechasDudosas > 0 {
            salida.append(l.contenido.fechasDudosas == 1 ? "Una fecha se queda como texto, porque no se sabe si va antes el día o el mes."
                : "\(l.contenido.fechasDudosas) fechas se quedan como texto, porque no se sabe si va antes el día o el mes.")
        }
        return salida
    }

    // MARK: Cambios

    private func contenido(_ t: TablaExtraida) -> ConversorValores.Resultado {
        ConversorValores.convertir(t.filas.map { piezas[$0.pieza].celdas[$0.fila] }, decimales: decimales, activo: convertir, memoria: memoria)
    }

    private func rehacer() {
        listas = ExtractorTablas.tablas(piezas, unir: unir).enumerated().map { n, t in
            let paginas = t.piezas.map { piezas[$0].pagina + 1 }
            let textos = t.filas.map { piezas[$0.pieza].celdas[$0.fila] }
            let anchos = (0..<(textos.first?.count ?? 0)).map { c in
                CGFloat(min(260, max(64, (textos.map { $0[c].count }.max() ?? 0) * 8 + 18)))
            }
            return Lista(tabla: t, nombre: "Tabla \(n + 1)", paginas: paginas.count == 1 ? "pág. \(paginas[0])" : "págs. \(paginas[0])-\(paginas.last!)",
                         contenido: contenido(t), anchos: anchos)
        }
        if lista == nil { elegida = listas.first?.id }
        trozo = 0
        if !trabajando { estado = .listo }
    }

    private func corregir(_ sitio: TablaExtraida.Fila, _ c: Int, _ texto: String) {
        guard piezas[sitio.pieza].celdas[sitio.fila][c] != texto else { return }
        piezas[sitio.pieza].celdas[sitio.fila][c] = texto
        piezas[sitio.pieza].dudosas.remove(CeldaMD(fila: sitio.fila, columna: c))
        if let i = listas.firstIndex(where: { $0.tabla.piezas.contains(sitio.pieza) }) { listas[i].contenido = contenido(listas[i].tabla) }
        if !trabajando { estado = .listo }
    }

    // MARK: Trabajo

    private func abrir(_ url: URL?) {
        guard let url, !trabajando else { return }
        if textos != guardadas { pendiente = Salida { buscar(url) } } else { buscar(url) }
    }

    private func buscar(_ url: URL) {
        estado = .trabajando
        avance = "Buscando tablas…"
        tarea = Task {
            defer { avance = nil }
            do {
                let nuevas = try await ExtractorTablas.extraer(url) { hechas, total in
                    Task { @MainActor in
                        if avance != nil { avance = "Buscando tablas: página \(hechas) de \(total)" }
                    }
                }
                (origen, piezas, fuera, elegida) = (url, nuevas, [], nil)
                guardadas = nuevas.map(\.celdas)
                memoria = ConversorValores.Memoria()
                estado = .listo
                rehacer()
            } catch is CancellationError {
                estado = .listo
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let origen, sePuedeGuardar else { return false }
        let tablas = paraGuardar.map { TablaParaGuardar(nombre: $0.nombre, paginas: $0.paginas, contenido: $0.contenido) }
        let formato = formato, puestos = textos, dentro = piezasParaGuardar
        estado = .trabajando
        do {
            let hechos = try await enSegundoPlano { try GuardarTablas.guardar(tablas, formato: formato, junto: origen) }
            // Lo corregido en una tabla sin marcar sigue sin guardar.
            for i in dentro { guardadas[i] = puestos[i] }
            estado = .hecho(mensaje: hechos.count == 1 ? "Guardado «\(hechos[0].lastPathComponent)»" : "Guardados \(hechos.count) archivos CSV", archivos: hechos)
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }
}
