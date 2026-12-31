import SwiftUI
@preconcurrency import Translation

/// Traducir PDF: se eligen idiomas y páginas y, al terminar, se ven el original
/// y la traducción a la vez, con los textos a la izquierda para corregirlos.
struct VistaTraducir: View {
    private struct Clave: Equatable, Sendable {
        var url: URL
        var pagina: Int
        var elegido: CGRect?
        var textos: [[TrozoTexto]] = []
    }

    /// De qué idioma a cuál.
    private struct Par: Equatable {
        var origen: String
        var destino: String
    }

    @State private var origen: URL?
    @State private var total = 0
    @State private var paginasEscritas = ""
    @State private var idiomas: [Locale.Language] = []
    @State private var par = Par(origen: "", destino: "es")
    @State private var modo = ModoTraduccion.rapido
    @State private var instalados: [ModoTraduccion: LanguageAvailability.Status] = [:]
    /// Al cambiarla, macOS pregunta si se descargan los idiomas.
    @State private var descarga: TranslationSession.Configuration?

    @State private var documento: DocumentoTraducible?
    @State private var paginas: [Int] = []
    /// Las traducciones, por número de bloque. Las que faltan se ven sin traducir.
    @State private var sesion = SesionEdicion<[Int: [TrozoTexto]]>([:])
    @State private var guardado: [Int: [TrozoTexto]] = [:]
    @State private var desbordan: Set<Int> = []
    @State private var pagina = 0
    @State private var elegido: Int?

    @State private var estado = EstadoTarea.listo
    @State private var avance: String?
    @State private var tarea: Task<Void, Never>?
    @State private var pendiente: Salida?
    @Environment(ControlSalida.self) private var control

    private var trabajando: Bool { estado == .trabajando }
    private var textos: [Int: [TrozoTexto]] { sesion.actual }
    private var sinGuardar: Bool { textos != guardado }
    private var sePuedeGuardar: Bool { documento != nil && !textos.isEmpty && !trabajando }
    private var faltan: Int { documento?.bloques.count { $0.traducible && textos[$0.id] == nil } ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                if let documento {
                    HSplitView {
                        panel(documento).frame(minWidth: 280, idealWidth: 330, maxWidth: 460)
                        previas(documento).frame(minWidth: 400, maxWidth: .infinity)
                    }
                } else {
                    ajustes(origen).disabled(trabajando)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres traducir") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            BarraEstado {
                if let avance {
                    ProgressView().controlSize(.small)
                    Text(avance).monospacedDigit()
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
        .preguntaSinGuardar($pendiente, guardable: sePuedeGuardar, sinGuardar: { sinGuardar }, guardar: guardarCopia)
        .task {
            idiomas = await Idiomas.disponibles()
            ajustarOrigen()
        }
        .task(id: par) { await mirarIdiomas() }
        .translationTask(descarga) { sesion in await descargar(sesion) }
        .onDisappear {
            tarea?.cancel()
            borrarCopia()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in borrarCopia() }
        .navigationTitle("Traducir PDF")
        .accionPrincipal(documento == nil ? "Traducir" : "Guardar copia", atajo: documento == nil ? .defaultAction : KeyboardShortcut("s"),
                         desactivada: documento == nil ? !sePuedeTraducir : !sePuedeGuardar) {
            if documento == nil { traducir() } else { tarea = Task { await control.guardar(guardarCopia) } }
        }
        .toolbar {
            ToolbarItemGroup {
                if documento != nil {
                    BotonesHistorial(sesion: sesion, activos: !trabajando) { sesion.deshacer(); medirTodo() } rehacer: { sesion.rehacer(); medirTodo() }
                }
            }
        }
    }

    // MARK: Ajustes

    private var elegidas: Result<[Int], Rangos.Error> {
        paginasEscritas.trimmingCharacters(in: .whitespaces).isEmpty ? .success(Array(0..<total))
            : Result { () throws(Rangos.Error) in Set(try Rangos.interpretar(paginasEscritas, total: total).flatMap { Array($0) }.map { $0 - 1 }).sorted() }
    }

    private var sePuedeTraducir: Bool {
        guard origen != nil, !trabajando, case .success = elegidas else { return false }
        return !par.origen.isEmpty && par.origen != par.destino && instalados[modo] != nil && instalados[modo] != .unsupported
    }

    private func ajustes(_ origen: URL) -> some View {
        Form {
            Section {
                LabeledContent("Archivo") {
                    HStack {
                        Text("\(origen.lastPathComponent) · \(total == 1 ? "1 página" : "\(total) páginas")").lineLimit(1).truncationMode(.middle)
                        Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                    }
                }
                TextField("Páginas", text: $paginasEscritas, prompt: Text("Todas, o por ejemplo 1-3, 5"))
                if case let .failure(error) = elegidas { Text(error.localizedDescription).font(.callout).foregroundStyle(.orange) }
            }
            Section {
                Picker("Del", selection: $par.origen) {
                    if par.origen.isEmpty { Text("Elige el idioma").tag("") }
                    ForEach(idiomas, id: \.minimalIdentifier) { Text(Idiomas.nombre($0)).tag($0.minimalIdentifier) }
                }
                Picker("Al", selection: $par.destino) {
                    ForEach(idiomas, id: \.minimalIdentifier) { Text(Idiomas.nombre($0)).tag($0.minimalIdentifier) }
                }
                Picker("Modo", selection: $modo) {
                    ForEach(ModoTraduccion.allCases) { Text($0.nombre).tag($0) }
                }
                .pickerStyle(.segmented)
                if let nota = notaIdiomas { Text(nota).font(.callout).foregroundStyle(.secondary) }
            } footer: {
                Text("Traduce el propio Mac: el texto del PDF no se envía a ningún sitio. Revisa siempre el resultado antes de usarlo.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var notaIdiomas: String? {
        if par.origen.isEmpty { return "No se ha reconocido el idioma del PDF, o no es uno de los que traduce Apple." }
        if par.origen == par.destino { return ErrorTraduccion.mismoIdioma.localizedDescription }
        switch instalados[modo] {
        case .supported: return "Los idiomas de este modo no están descargados. Al traducir, macOS te preguntará si los descarga."
        case .unsupported: return "El traductor de Apple no tiene esta combinación."
        default: return modo == .fiel ? "Más cuidado y más lento: un documento largo puede tardar bastante." : nil
        }
    }

    private func mirarIdiomas() async {
        guard !par.origen.isEmpty, par.origen != par.destino else { return instalados = [:] }
        let (a, b) = (Locale.Language(identifier: par.origen), Locale.Language(identifier: par.destino))
        var nuevos: [ModoTraduccion: LanguageAvailability.Status] = [:]
        for m in ModoTraduccion.allCases { nuevos[m] = await Idiomas.estado(de: a, a: b, modo: m) }
        guard !Task.isCancelled else { return }
        let primera = instalados.isEmpty
        instalados = nuevos
        // De entrada, el modo que ya se puede usar.
        if primera, nuevos[.rapido] != .installed, nuevos[.fiel] == .installed { modo = .fiel }
    }

    /// El idioma del PDF, si es uno de los que hay.
    private func ajustarOrigen() {
        guard let origen, !idiomas.isEmpty else { return }
        Task {
            let detectado = try? await enSegundoPlano { Traduccion.idioma(deTexto: Self.muestra(origen)) }
            guard self.origen == origen else { return }
            let suyo = idiomas.first { $0.minimalIdentifier == detectado?.minimalIdentifier }
                ?? idiomas.first { $0.languageCode == detectado?.languageCode && $0.languageCode != nil }
            par.origen = suyo?.minimalIdentifier ?? ""
            if par.origen == par.destino { par.destino = par.origen == "es" ? "en" : "es" }
        }
    }

    nonisolated private static func muestra(_ url: URL) -> String {
        guard let d = try? OperacionesPDF.abrir(url) else { return "" }
        var texto = ""
        for i in 0..<min(d.pageCount, 20) where texto.count < 4000 { texto += (d.page(at: i)?.string ?? "") + "\n" }
        return texto
    }

    // MARK: Textos

    private func suyos(_ d: DocumentoTraducible) -> [BloqueTexto] {
        d.bloques.filter { $0.pagina == pagina }.map { b in
            var b = b
            b.texto = textos[b.id] ?? b.original
            return b
        }
    }

    private func panel(_ d: DocumentoTraducible) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(d.origen.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Ajustes") { if sinGuardar { pendiente = Salida { volverAjustes() } } else { volverAjustes() } }
                    .help("Volver a elegir idiomas y páginas")
                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            .padding(12)
            .disabled(trabajando)
            Divider()
            avisos(d)
            ScrollViewReader { lector in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(suyos(d).filter(\.traducible)) { fila($0).id($0.id) }
                    }
                }
                // Al cambiar de página, otra vez desde arriba.
                .id(pagina)
                .overlay {
                    if !d.bloques.contains(where: { $0.pagina == pagina && $0.traducible }) {
                        ContentUnavailableView("Nada que traducir en esta página", systemImage: "text.page.slash")
                    }
                }
                .onChange(of: elegido) { if let elegido { withAnimation { lector.scrollTo(elegido) } } }
            }
        }
    }

    @ViewBuilder
    private func avisos(_ d: DocumentoTraducible) -> some View {
        let lista = mensajes(d)
        if !lista.isEmpty || (faltan > 0 && !trabajando) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lista, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if faltan > 0, !trabajando {
                    HStack {
                        Text(faltan == 1 ? "Queda 1 texto sin traducir." : "Quedan \(faltan) textos sin traducir.")
                        Button("Seguir traduciendo") { seguir() }
                    }
                }
            }
            .font(.callout)
            .padding(12)
            Divider()
        }
    }

    private func mensajes(_ d: DocumentoTraducible) -> [String] {
        var salida = MotivoIntacta.allCases.compactMap { motivo -> String? in
            let suyas = d.intactas.filter { $0.value == motivo }.keys.sorted().map { $0 + 1 }
            return suyas.isEmpty ? nil : motivo.explicacion(suyas.map(String.init).formatted(.list(type: .and).locale(Locale(identifier: "es"))), varias: suyas.count > 1)
        }
        if !desbordan.isEmpty {
            let donde = Set(d.bloques.filter { desbordan.contains($0.id) }.map { $0.pagina + 1 }).sorted().map(String.init).joined(separator: ", ")
            salida.append((desbordan.count == 1 ? "1 texto no cabe en su sitio" : "\(desbordan.count) textos no caben en su sitio") + " (pág. \(donde)). Acórtalos.")
        }
        return salida
    }

    private func fila(_ b: BloqueTexto) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(BloqueTexto.plano(b.original)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer(minLength: 0)
                if desbordan.contains(b.id) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("No cabe en su sitio, ni con la letra más pequeña") }
            }
            TextField("Traducción de «\(BloqueTexto.plano(b.original))»", text: Binding { BloqueTexto.plano(b.texto) } set: { corregir(b, $0) },
                      prompt: Text("Vacío: no se escribe nada"), axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .disabled(trabajando || textos[b.id] == nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(elegido == b.id ? Color.accentColor.opacity(0.12) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { elegido = b.id }
    }

    private func corregir(_ b: BloqueTexto, _ nuevo: String) {
        guard textos[b.id] != nil else { return }
        let trozos = b.corregido(nuevo)
        guard trozos != b.texto else { return }
        elegido = b.id
        sesion.cambiar(b.id) { $0[b.id] = trozos }
        medir([b.id])
        if !trabajando { estado = .listo }
    }

    private func medir(_ ids: [Int]) {
        guard let documento else { return }
        for i in ids where documento.bloques.indices.contains(i) {
            var b = documento.bloques[i]
            b.texto = textos[i] ?? b.original
            if textos[i] != nil, Escritura.componer(b).desborda { desbordan.insert(i) } else { desbordan.remove(i) }
        }
    }

    private func medirTodo() { medir(Array(textos.keys)) }

    // MARK: Páginas

    private func previas(_ d: DocumentoTraducible) -> some View {
        let bloques = suyos(d), marco = bloques.first { $0.id == elegido }?.marco, indice = pagina
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                hoja("Original", bloques, d) {
                    PreviaPagina(clave: Clave(url: d.origen, pagina: indice, elegido: marco)) { try Self.dibujar(d.origen, indice, marco, []) }
                }
                Divider()
                hoja("Traducción", bloques, d) {
                    PreviaPagina(clave: Clave(url: d.sinTexto, pagina: indice, elegido: marco, textos: bloques.map(\.texto))) { try Self.dibujar(d.sinTexto, indice, marco, bloques) }
                }
            }
            if paginas.count > 1 {
                let n = paginas.firstIndex(of: pagina) ?? 0
                HStack {
                    Button("Página anterior", systemImage: "chevron.left") { ir(paginas[n - 1]) }.disabled(n == 0)
                    Text("Página \(pagina + 1) de \(total)").monospacedDigit()
                    Button("Página siguiente", systemImage: "chevron.right") { ir(paginas[n + 1]) }.disabled(n + 1 == paginas.count)
                }
                .labelStyle(.iconOnly)
                .padding(6)
            }
        }
    }

    private func ir(_ p: Int) { (pagina, elegido) = (p, nil) }

    private func hoja(_ titulo: String, _ bloques: [BloqueTexto], _ d: DocumentoTraducible, @ViewBuilder previa: () -> some View) -> some View {
        VStack(spacing: 0) {
            Text(titulo).font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
            previa().overlay {
                GeometryReader { g in
                    Color.clear.contentShape(Rectangle()).onTapGesture { p in tocar(p, g.size, bloques, d) }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(titulo)
    }

    /// Elige el texto que hay donde se hace clic.
    private func tocar(_ p: CGPoint, _ caja: CGSize, _ bloques: [BloqueTexto], _ d: DocumentoTraducible) {
        guard let hoja = (try? OperacionesPDF.abrir(d.origen))?.page(at: pagina) else { return }
        let limites = hoja.bounds(for: .cropBox).applying(hoja.transform(for: .cropBox)).standardized
        // El mismo margen que deja PreviaPagina.
        let util = CGSize(width: caja.width - 32, height: caja.height - 32), escala = min(util.width / limites.width, util.height / limites.height)
        guard escala > 0 else { return }
        let punto = CGPoint(x: (p.x - (caja.width - limites.width * escala) / 2) / escala, y: limites.height - (p.y - (caja.height - limites.height * escala) / 2) / escala)
        elegido = bloques.filter { $0.traducible && $0.marco.insetBy(dx: -3, dy: -2).contains(punto) }.min { $0.marco.height < $1.marco.height }?.id
    }

    nonisolated private static func dibujar(_ url: URL, _ indice: Int, _ marco: CGRect?, _ bloques: [BloqueTexto]) throws -> CGImage {
        let d = try DocumentoConCapas(url)
        Escritura.preparar(d, bloques: bloques)
        guard let p = d.pagina(indice) else { throw ErrorPDF.paginaFueraDeRango(indice + 1, total: d.numeroDePaginas) }
        return try Conversiones.renderizar(p, numero: indice + 1, ppp: 110) { ctx in
            guard let marco else { return }
            let zona = marco.insetBy(dx: -3, dy: -2)
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0.45, blue: 1, alpha: 0.1))
            ctx.fill(zona)
            ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0.45, blue: 1, alpha: 0.9))
            ctx.stroke(zona, width: 1.5)
        }
    }

    // MARK: Trabajo

    private func abrir(_ url: URL?) {
        guard let url, !trabajando else { return }
        if sinGuardar { pendiente = Salida { cargar(url) } } else { cargar(url) }
    }

    private func borrarCopia() {
        if let documento { try? FileManager.default.removeItem(at: documento.sinTexto) }
    }

    /// Deja el PDF elegido, sin lo traducido.
    private func volverAjustes() {
        borrarCopia()
        (documento, elegido, desbordan, guardado) = (nil, nil, [], [:])
        sesion = SesionEdicion([:])
        estado = .listo
    }

    private func cargar(_ url: URL) {
        do {
            total = try OperacionesPDF.abrir(url).pageCount
            volverAjustes()
            (origen, paginasEscritas) = (url, "")
            ajustarOrigen()
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func traducir() {
        guard sePuedeTraducir else { return }
        if instalados[modo] == .supported { return pedirDescarga() }
        lanzar()
    }

    private func pedirDescarga() {
        let nueva = TranslationSession.Configuration(source: .init(identifier: par.origen), target: .init(identifier: par.destino), preferredStrategy: modo.estrategia)
        if descarga == nil { descarga = nueva } else if descarga?.source == nueva.source, descarga?.target == nueva.target, descarga?.preferredStrategy == nueva.preferredStrategy { descarga?.invalidate() } else { descarga = nueva }
    }

    /// La descarga la pide y la hace macOS.
    private func descargar(_ sesion: TranslationSession) async {
        do {
            try await sesion.prepareTranslation()
            await mirarIdiomas()
            if instalados[modo] == .installed { lanzar() } else { estado = .fallo(ErrorTraduccion.faltaDescargar.localizedDescription) }
        } catch {
            guard !Task.isCancelled else { return }
            await mirarIdiomas()
            estado = .fallo(ErrorTraduccion.faltaDescargar.localizedDescription)
        }
    }

    private func lanzar() {
        guard let origen, !trabajando, case let .success(cuales) = elegidas else { return }
        estado = .trabajando
        avance = "Leyendo el PDF…"
        tarea = Task {
            do {
                let d = try await Traduccion.preparar(origen, paginas: cuales, en: FileManager.default.temporaryDirectory) { hechas, total in
                    Task { @MainActor in if documento == nil, avance != nil { avance = "Leyendo: página \(hechas) de \(total)" } }
                }
                // Se ha salido de la herramienta mientras se leía.
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: d.sinTexto)
                    throw CancellationError()
                }
                (documento, paginas, pagina) = (d, cuales, d.bloques.first(where: \.traducible)?.pagina ?? cuales[0])
                await traducirPendientes(d)
            } catch is CancellationError {
                (estado, avance) = (.listo, nil)
            } catch {
                (estado, avance) = (.fallo(error.localizedDescription), nil)
            }
        }
    }

    private func seguir() {
        guard let documento, !trabajando else { return }
        estado = .trabajando
        tarea = Task { await traducirPendientes(documento) }
    }

    private func traducirPendientes(_ d: DocumentoTraducible) async {
        let pendientes = d.bloques.filter { $0.traducible && textos[$0.id] == nil }
        // Lo que llega no se puede deshacer: el historial empieza después.
        sesion = SesionEdicion(textos)
        var hechos = 0
        avance = "Traduciendo: 0 de \(pendientes.count) textos"
        defer {
            avance = nil
            sesion = SesionEdicion(textos)
        }
        do {
            let traductor = TraductorApple(origen: .init(identifier: par.origen), destino: .init(identifier: par.destino), modo: modo)
            try await Traduccion.traducir(pendientes, con: traductor) { ids, texto in
                for i in ids { sesion.actual[i] = texto }
                medir(ids)
                hechos += ids.count
                avance = "Traduciendo: \(hechos) de \(pendientes.count) textos"
            }
            estado = .listo
        } catch is CancellationError {
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    /// Devuelve si se ha guardado.
    private func guardarCopia() async -> Bool {
        guard let documento, sePuedeGuardar else { return false }
        let puestos = textos, codigo = Idiomas.codigo(.init(identifier: par.destino)), quedan = faltan, noCaben = desbordan.count
        let bloques = documento.bloques.map { b in
            var b = b
            b.texto = puestos[b.id] ?? b.original
            return b
        }
        estado = .trabajando
        do {
            let hecho = try await enSegundoPlano {
                let destino = Conversiones.libre(en: documento.origen.deletingLastPathComponent(), base: documento.origen.nombreSinExtension + "-" + codigo, extension: "pdf")
                try Escritura.guardar(documento, bloques: bloques, en: destino)
                return destino
            }
            guardado = puestos
            sesion.cortar()
            let notas = [quedan > 0 ? (quedan == 1 ? "1 texto va sin traducir" : "\(quedan) textos van sin traducir") : nil,
                         noCaben > 0 ? (noCaben == 1 ? "1 no cabe en su sitio" : "\(noCaben) no caben en su sitio") : nil].compactMap { $0 }
            let mensaje = "Guardado «\(hecho.lastPathComponent)»"
            estado = notas.isEmpty ? .hecho(mensaje: mensaje, archivos: [hecho]) : .hechoConAviso(mensaje: mensaje + ": " + notas.joined(separator: " y ") + ".", archivos: [hecho])
            return true
        } catch {
            estado = .fallo(error.localizedDescription)
            return false
        }
    }
}
