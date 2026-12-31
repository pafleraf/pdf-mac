import AppKit
import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import PDF_Mac

private func conCarpeta(_ cuerpo: (URL) async throws -> Void) async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdfmac-crear-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try await cuerpo(url)
}

private struct Hoja {
    var giro = 0
    var corte: String?
    var contenido = "BT /F1 14 Tf 60 700 Td (Cuestionario ficticio) Tj ET"
}

/// Cómo viene el PDF de partida: el índice en tabla o como objeto, y las listas
/// de campos y anotaciones escritas dentro o aparte.
private struct Forma: CustomTestStringConvertible {
    var objeto = false, campos = false, aparte = false
    var testDescription: String { "índice \(objeto ? "objeto" : "tabla"), \(campos ? "con campos" : "sin campos")\(aparte ? " aparte" : "")" }
    static let todas = [false, true].flatMap { o in [Forma(objeto: o), Forma(objeto: o, campos: true), Forma(objeto: o, campos: true, aparte: true)] }
}

private func crear(_ nombre: String, en carpeta: URL, hojas: [Hoja] = [Hoja()], forma: Forma = Forma(), catalogo: String = "", mas: [String] = []) async throws -> URL {
    let base = 9, n = hojas.count
    let formulario = "<</Fields " + (forma.aparte ? "7 0 R" : "[4 0 R]") + "/DA(/Helv 0 Tf 0 g)/DR<</Font<</Helv 8 0 R>>>>>>"
    var objetos = [
        "<</Type/Catalog/Pages 2 0 R\(catalogo)" + (forma.campos ? "/AcroForm " + (forma.aparte ? "6 0 R" : formulario) : "") + ">>",
        "<</Type/Pages/Kids[\((0..<n).map { "\(base + $0 * 2) 0 R" }.joined(separator: " "))]/Count \(n)/MediaBox[0 0 595 842]/Resources<</Font<</F1 3 0 R>>>>>>",
        "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
        "<</Type/Annot/Subtype/Widget/FT/Tx/T(Nombre)/V(Valor)/F 4/Rect[60 600 200 620]/P 9 0 R/DA(/Helv 12 Tf 0 g)>>",
        "[4 0 R]", formulario, "[4 0 R]",
        // Una «Helv» que no es la de siempre: no se puede pisar.
        "<</Type/Font/Subtype/Type1/BaseFont/Courier>>",
    ]
    for (i, h) in hojas.enumerated() {
        let marcas = i == 0 && forma.campos ? "/Annots " + (forma.aparte ? "5 0 R" : "[4 0 R]") : ""
        objetos.append("<</Type/Page/Parent 2 0 R/Contents \(base + i * 2 + 1) 0 R/Rotate \(h.giro)" + (h.corte.map { "/CropBox[\($0)]" } ?? "") + marcas + ">>")
        let datos = h.contenido.data(using: .windowsCP1252)!
        objetos.append("<</Length \(datos.count)>>\nstream\n\(h.contenido)\nendstream")
    }
    objetos += mas
    var salida = Data("%PDF-1.7\n".utf8), sitios: [Int] = []
    for (i, o) in objetos.enumerated() {
        sitios.append(salida.count)
        salida.append("\(i + 1) 0 obj\n\(o)\nendobj\n".data(using: .windowsCP1252)!)
    }
    let xref = salida.count
    salida.append(Data(("xref\n0 \(objetos.count + 1)\n0000000000 65535 f \n" + sitios.map { String(format: "%010d 00000 n \n", $0) }.joined()
        + "trailer\n<</Size \(objetos.count + 1)/Root 1 0 R>>\nstartxref\n\(xref)\n%%EOF\n").utf8))
    let url = carpeta.appendingPathComponent(nombre)
    guard forma.objeto else { try salida.write(to: url); return url }
    let tabla = carpeta.appendingPathComponent("tabla-\(nombre)")
    try salida.write(to: tabla)
    let r = try await #require(MotorQpdf.localizar()).ejecutar(argumentos: [tabla.path, "--object-streams=generate", url.path])
    try #require(r.codigo == 0)
    return url
}

/// Uno de cada clase, y tres opciones de las que se elige una.
private func muestra(pagina: Int = 0, x: CGFloat = 40, y: CGFloat = 200) -> [CampoNuevo] {
    func m(_ dx: CGFloat, _ dy: CGFloat, _ an: CGFloat, _ al: CGFloat) -> CGRect { CGRect(x: x + dx, y: y + dy, width: an, height: al) }
    let p = pagina == 0 ? "" : " p\(pagina + 1)"
    var lista = [
        CampoNuevo(clase: .texto, pagina: pagina, marco: m(0, 0, 200, 20), nombre: "Apellidos\(p)", ayuda: "Los dos apellidos", obligatorio: true, limite: 40),
        CampoNuevo(clase: .parrafo, pagina: pagina, marco: m(0, 40, 200, 60), nombre: "Observaciones\(p)", tamano: 10),
        CampoNuevo(clase: .casilla, pagina: pagina, marco: m(0, 120, 14, 14), nombre: "Acepto\(p)"),
        CampoNuevo(clase: .lista, pagina: pagina, marco: m(0, 180, 150, 20), nombre: "Provincia\(p)", elementos: ["Ávila", "Cáceres", "A Coruña"]),
    ]
    let grupo = UUID()
    for (i, t) in ["Mañana", "Tarde", "Mañana y tarde"].enumerated() {
        lista.append(CampoNuevo(grupo: grupo, clase: .opcion, pagina: pagina, marco: m(CGFloat(i) * 40, 150, 14, 14), nombre: "Turno\(p)", opcion: t))
    }
    return lista
}

private func entero(_ url: URL) async throws {
    let r = try await #require(MotorQpdf.localizar()).ejecutar(argumentos: ["--check", url.path])
    #expect(r.codigo == 0, "\(r.salida)")
}

/// Los objetos del archivo, leídos con qpdf: ni con PDFKit ni con el lector de la app.
private func objetos(_ url: URL) async throws -> Objetos {
    try await Limpieza.objetos(de: url, motor: #require(MotorQpdf.localizar()))
}

@Suite("Crear formularios")
struct PruebasCrearFormularios {
    @Test("Escribe cada clase de campo como manda el PDF", arguments: Forma.todas)
    fileprivate func clases(forma: Forma) async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c, forma: forma), destino = c.appendingPathComponent("salida.pdf")
            try await CreadorFormularios.guardar(origen, campos: muestra(), en: destino)
            try await entero(destino)
            // Lo que había sigue estando, byte a byte.
            #expect(try Data(contentsOf: destino).starts(with: Data(contentsOf: origen)))
            let o = try await objetos(destino)
            let formulario = try #require(o.diccionario(o.catalogo?["/AcroForm"]))
            let campos = (o.lista(formulario["/Fields"]) ?? []).compactMap { o.diccionario($0) }
            let porNombre = Dictionary(campos.map { (o.texto($0["/T"]) ?? "", $0) }, uniquingKeysWith: { a, _ in a })
            #expect(Set(porNombre.keys) == Set(["Apellidos", "Observaciones", "Acepto", "Provincia", "Turno"] + (forma.campos ? ["Nombre"] : [])))
            #expect(campos.count == porNombre.count)
            #expect(formulario["/NeedAppearances"] == nil)

            let apellidos = try #require(porNombre["Apellidos"])
            #expect(apellidos["/FT"] as? String == "/Tx" && apellidos["/Ff"] as? Int == 2 && apellidos["/MaxLen"] as? Int == 40)
            #expect(o.texto(apellidos["/TU"]) == "Los dos apellidos")
            #expect(porNombre["Observaciones"]?["/Ff"] as? Int == 4096)
            let provincia = try #require(porNombre["Provincia"])
            #expect(provincia["/FT"] as? String == "/Ch" && provincia["/Ff"] as? Int == 131072)
            #expect(o.lista(provincia["/Opt"])?.compactMap { o.texto($0) } == ["Ávila", "Cáceres", "A Coruña"])
            let acepto = try #require(porNombre["Acepto"])
            #expect(acepto["/AS"] as? String == "/Off" && acepto["/V"] as? String == "/Off")
            #expect(Set(o.diccionario(o.diccionario(acepto["/AP"])?["/N"])?.keys.map { $0 } ?? []) == ["/Si", "/Off"])

            let turno = try #require(porNombre["Turno"]), botones = (o.lista(turno["/Kids"]) ?? []).compactMap { o.diccionario($0) }
            #expect(turno["/Ff"] as? Int == 49152 && turno["/Rect"] == nil)
            #expect(botones.count == 3 && botones.allSatisfy { $0["/T"] == nil && $0["/Parent"] != nil })
            #expect(botones.compactMap { o.diccionario(o.diccionario($0["/AP"])?["/N"])?.keys.first { $0 != "/Off" } } == ["/Manana", "/Tarde", "/Manana_y_tarde"])

            // La letra de cada texto existe y tiene eñes. La «Helv» ajena sigue siendo la suya.
            let letras = try #require(o.diccionario(o.diccionario(formulario["/DR"])?["/Font"]))
            let usada = try #require(o.texto(apellidos["/DA"])?.split(separator: " ").first.map(String.init))
            #expect(o.diccionario(letras[usada])?["/Encoding"] as? String == "/WinAnsiEncoding")
            if forma.campos {
                #expect(o.diccionario(letras["/Helv"])?["/BaseFont"] as? String == "/Courier")
                #expect(o.texto(porNombre["Nombre"]?["/V"]) == "Valor")
            }
            // Todos cuelgan de la página: el que había y los siete nuevos.
            #expect(o.lista(o.diccionarioPropio(o.paginas()[0])?["/Annots"])?.count == (forma.campos ? 8 : 7))
        }
    }

    @Test("En páginas giradas y recortadas quedan en su sitio")
    func paginas() async throws {
        try await conCarpeta { c in
            let hojas = [Hoja(), Hoja(giro: 90), Hoja(giro: 180), Hoja(giro: 270), Hoja(corte: "50 60 500 700"), Hoja(giro: 90, corte: "50 60 500 700")]
            let origen = try await crear("hojas.pdf", en: c, hojas: hojas), destino = c.appendingPathComponent("salida.pdf")
            let campos = hojas.indices.flatMap { muestra(pagina: $0, y: 120) }
            try await CreadorFormularios.guardar(origen, campos: campos, en: destino)
            try await entero(destino)
            let documento = try #require(PDFDocument(url: destino))
            for i in hojas.indices {
                let hoja = try #require(documento.page(at: i))
                let imagen = NSBitmapImageRep(cgImage: try Conversiones.renderizar(hoja, numero: i + 1, ppp: 144))
                // El borde de «Apellidos» se ve donde se puso, y dentro no hay nada.
                func oscuro(_ x: CGFloat, _ y: CGFloat) -> Bool {
                    (-1...1).contains { d in (imagen.colorAt(x: Int(x * 2) + d, y: Int(y * 2))?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.8 }
                }
                #expect(oscuro(40.5, 130), "página \(i + 1): borde izquierdo")
                #expect(oscuro(239.5, 130), "página \(i + 1): borde derecho")
                #expect(!oscuro(140, 130), "página \(i + 1): dentro")
            }
        }
    }

    // MARK: Buscar huecos

    /// Un cuestionario ficticio con todo lo que se busca y lo que no hay que confundir.
    private static let cuestionario = """
    BT /F1 11 Tf 60 760 Td (Nombre y apellidos: ______________________________) Tj ET
    BT /F1 11 Tf 60 730 Td (1. D.N.I.:) Tj ET 0.7 w 120 728 m 230 728 l S
    BT /F1 11 Tf 250 730 Td (Fecha:) Tj ET 290 728 120 0.6 re f
    BT /F1 11 Tf 60 700 Td (Correo: ..............................) Tj ET
    BT /F1 11 Tf 60 670 Td (Mayor de edad) Tj ET 45 669 10 10 re S
    BT /F1 11 Tf 200 670 Td (Acepto) Tj ET 185 669 m 195 669 l S 185 679 m 195 679 l S 185 669 m 185 679 l S 195 669 m 195 679 l S
    BT /F1 11 Tf 60 640 Td (Observaciones:) Tj ET 60 612 m 500 612 l S 60 590 m 500 590 l S 60 568 m 500 568 l S
    BT /F1 11 Tf 60 540 Td (Comentario final) Tj ET 60 470 300 60 re S
    BT /F1 11 Tf 60 440 Td (Esto va subrayado) Tj ET 60 438 m 150 438 l S
    30 400 m 565 400 l S
    60 340 200 40 re S 60 360 m 260 360 l S 160 340 m 160 380 l S BT /F1 9 Tf 65 365 Td (Tabla) Tj ET
    BT /F1 11 Tf 60 300 Td (Firma:) Tj ET 100 298 m 250 298 l S
    300 298 m 450 298 l S BT /F1 9 Tf 330 286 Td (Lugar y fecha) Tj ET
    """

    @Test("Encuentra los huecos para escribir y no confunde los adornos", arguments: [0, 90, 180, 270], [nil, "20 30 580 800"])
    func huecos(giro: Int, corte: String?) async throws {
        try await conCarpeta { c in
            // Girado por dentro para que, con el giro de la página, se lea derecho.
            let matriz = [0: "", 90: "0 1 -1 0 595 0 cm ", 180: "-1 0 0 -1 595 842 cm ", 270: "0 -1 1 0 0 842 cm "][giro]!
            let hoja = Hoja(giro: giro, corte: corte, contenido: "q " + matriz + (giro % 180 == 0 ? "" : "1 0 0 1 0 -250 cm ") + Self.cuestionario + " Q")
            let url = try await crear("cuestionario.pdf", en: c, hojas: [hoja])
            // Lo que se recorta por la izquierda y por arriba de la página tal como se ve.
            let quitado: (x: CGFloat, y: CGFloat) = corte == nil ? (0, 0) : [0: (20, 42), 90: (30, 20), 180: (15, 30), 270: (42, 15)][giro]!
            let r = try BuscadorHuecos.buscar(url)
            let porNombre = Dictionary(r.campos.map { ($0.nombre, $0) }, uniquingKeysWith: { a, _ in a })
            var esperado: [String: CampoNuevo.Clase] = [
                "Nombre y apellidos": .texto, "DNI": .texto, "Fecha": .texto, "Correo": .texto, "Mayor de edad": .casilla, "Acepto": .casilla,
                "Observaciones": .parrafo, "Comentario final": .parrafo, "Lugar y fecha": .texto,
            ]
            // Tumbada, la hoja no llega hasta abajo.
            if giro % 180 != 0 { esperado["Lugar y fecha"] = porNombre["Lugar y fecha"]?.clase }
            #expect(porNombre.mapValues(\.clase) == esperado, "giro \(giro)")
            #expect(r.campos.count == porNombre.count && r.sinTexto.isEmpty)
            let dni = try #require(porNombre["DNI"]), base: CGFloat = giro % 180 == 0 ? 842 - 728 : 595 - (728 - 250)
            #expect(abs(dni.marco.minX + quitado.x - 120) < 1 && abs(dni.marco.width - 110) < 1.5 && abs(dni.marco.maxY + quitado.y - base) < 1.5, "\(dni.marco)")
            // Lo que ya tiene un campo no se propone otra vez.
            let otra = try BuscadorHuecos.buscar(url, ocupados: [0: r.campos.map(\.marco)])
            #expect(otra.campos.isEmpty, "\(otra.campos.map(\.nombre))")
        }
    }

    @Test("En una página sin texto no busca, y lo dice")
    func escaneo() async throws {
        try await conCarpeta { c in
            let url = try await crear("escaneo.pdf", en: c, hojas: [Hoja(contenido: "60 700 m 300 700 l S"), Hoja()])
            #expect(try BuscadorHuecos.buscar(url) == .init(campos: [], sinTexto: [0]))
        }
    }

    // MARK: Rellenar y corregir

    private static let escrito = ["Apellidos": "Muñoz Álvarez", "Observaciones": "Primera línea\nSegunda, con ñ", "Provincia": "Cáceres"]

    /// Rellena como lo hace la pantalla de «Rellenar formularios».
    private func rellenar(_ url: URL, aplanar: Bool, en destino: URL) async throws {
        var campos = try Formularios.leer(url).campos
        for i in campos.indices {
            if let v = Self.escrito[campos[i].nombre] { campos[i].valor = v }
            if campos[i].nombre == "Acepto" { campos[i].marcado = true }
        }
        // La segunda opción del grupo, por su sitio.
        let turnos = campos.indices.filter { campos[$0].nombre == "Turno" }.sorted { campos[$0].marco.minX < campos[$1].marco.minX }
        try #require(turnos.count == 3)
        campos[turnos[1]].marcado = true
        try await Formularios.guardar(url, campos: campos, aplanar: aplanar, en: destino)
    }

    @Test("La propia app rellena lo que crea, editable y aplanado")
    func rellenarConLaApp() async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c), formulario = c.appendingPathComponent("f.pdf")
            try await CreadorFormularios.guardar(origen, campos: muestra(), en: formulario)
            let editable = c.appendingPathComponent("editable.pdf"), plano = c.appendingPathComponent("plano.pdf")
            try await rellenar(formulario, aplanar: false, en: editable)
            try await rellenar(formulario, aplanar: true, en: plano)
            try await entero(editable)
            try await entero(plano)
            let campos = try Formularios.leer(editable).campos
            #expect(campos.count == 7)
            for (nombre, valor) in Self.escrito {
                let leido = campos.first { $0.nombre == nombre }?.valor.replacingOccurrences(of: "\r", with: "\n")
                #expect(leido == valor, "\(nombre)")
            }
            #expect(campos.first { $0.nombre == "Acepto" }?.marcado == true)
            #expect(campos.filter { $0.nombre == "Turno" }.sorted { $0.marco.minX < $1.marco.minX }.map(\.marcado) == [false, true, false])
            let hoja = try #require(PDFDocument(url: plano)?.page(at: 0))
            #expect(!hoja.annotations.contains { $0.type == "Widget" })
            let texto = hoja.string ?? ""
            #expect(texto.contains("Muñoz Álvarez") && texto.contains("Segunda, con ñ") && texto.contains("Cáceres"), "\(texto)")
        }
    }

    @Test("Se reabre, se corrige y se quita sin tocar lo demás", arguments: Forma.todas)
    fileprivate func corregir(forma: Forma) async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c, forma: forma), uno = c.appendingPathComponent("uno.pdf"), dos = c.appendingPathComponent("dos.pdf")
            try await CreadorFormularios.guardar(origen, campos: muestra(), en: uno)
            let leido = try await CreadorFormularios.leer(uno)
            #expect(leido.propios.count == 7 && leido.ajenos.map(\.nombre) == (forma.campos ? ["Nombre"] : []) && !leido.firmado)
            let turno = leido.propios.filter { $0.clase == .opcion }
            #expect(Set(turno.map(\.grupo)).count == 1 && turno.map(\.opcion) == ["Mañana", "Tarde", "Mañana y tarde"])
            #expect(leido.propios.first { $0.nombre == "Provincia" }?.elementos == ["Ávila", "Cáceres", "A Coruña"])
            await #expect(throws: ErrorCrearFormulario.sinCambios) { try await CreadorFormularios.guardar(uno, campos: leido.propios, en: dos) }

            var campos = leido.propios.filter { $0.nombre != "Acepto" }
            let i = try #require(campos.firstIndex { $0.nombre == "Apellidos" })
            campos[i].marco.origin.y += 300
            campos[i].limite = nil
            campos.removeAll { $0.opcion == "Tarde" }
            try await CreadorFormularios.guardar(uno, campos: campos, en: dos)
            try await entero(dos)
            let otra = try await CreadorFormularios.leer(dos)
            #expect(otra.propios.count == 5 && otra.ajenos == leido.ajenos)
            let apellidos = try #require(otra.propios.first { $0.nombre == "Apellidos" })
            #expect(abs(apellidos.marco.minY - 500) < 0.1 && apellidos.limite == nil && apellidos.ayuda == "Los dos apellidos" && apellidos.obligatorio)
            #expect(otra.propios.filter { $0.clase == .opcion }.map(\.opcion) == ["Mañana", "Mañana y tarde"])
            // Y PDFKit ve lo mismo: no quedan restos.
            #expect(try Formularios.leer(dos).campos.count == 5 + (forma.campos ? 1 : 0))
        }
    }

    @Test("Un formulario ya rellenado se puede corregir, y lo no tocado conserva lo escrito")
    func corregirRellenado() async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c), formulario = c.appendingPathComponent("f.pdf"), relleno = c.appendingPathComponent("r.pdf")
            try await CreadorFormularios.guardar(origen, campos: muestra(), en: formulario)
            // Al rellenar, PDFKit reescribe el archivo entero.
            try await rellenar(formulario, aplanar: false, en: relleno)
            let leido = try await CreadorFormularios.leer(relleno)
            #expect(leido.propios.count == 7 && leido.ajenos.isEmpty)
            #expect(leido.propios.first { $0.nombre == "Apellidos" }?.escrito == true)
            var campos = leido.propios
            for i in campos.indices where campos[i].nombre == "Provincia" { campos[i].marco.origin.x += 50 }
            let destino = c.appendingPathComponent("d.pdf")
            try await CreadorFormularios.guardar(relleno, campos: campos, en: destino)
            try await entero(destino)
            let final = try Formularios.leer(destino).campos
            #expect(final.first { $0.nombre == "Apellidos" }?.valor == "Muñoz Álvarez")
            #expect(final.first { $0.nombre == "Provincia" }?.valor == "")
            #expect(final.filter { $0.nombre == "Turno" }.count { $0.marcado } == 1)
        }
    }

    @Test("Dos nombres iguales se guardan distintos, sin inventarse una ayuda")
    func nombresIguales() async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c), destino = c.appendingPathComponent("f.pdf")
            let campos = [100, 200, 300].map { CampoNuevo(clase: .texto, pagina: 0, marco: CGRect(x: 60, y: $0, width: 100, height: 20), nombre: $0 == 300 ? "D.N.I." : "Fecha") }
            try await CreadorFormularios.guardar(origen, campos: campos, en: destino)
            let leido = try await CreadorFormularios.leer(destino).propios
            #expect(leido.map(\.nombre) == ["Fecha", "Fecha 2", "DNI"] && leido.allSatisfy { $0.ayuda.isEmpty })
        }
    }

    @Test("Un campo repetido en varias páginas es uno solo")
    func repetido() async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c, hojas: [Hoja(), Hoja(giro: 90), Hoja()]), destino = c.appendingPathComponent("f.pdf")
            let campo = CampoNuevo(clase: .texto, pagina: 0, marco: CGRect(x: 400, y: 780, width: 150, height: 20), nombre: "Expediente")
            let medidas = [CGSize(width: 595, height: 842), CGSize(width: 842, height: 595), CGSize(width: 595, height: 842)]
            let mas = EdicionCampos.repetir(campo, [campo], paginas: medidas)
            #expect(mas.map(\.pagina) == [1, 2] && mas.allSatisfy { $0.grupo == campo.grupo })
            // En la apaisada no cabe tan abajo: se mete dentro.
            #expect(mas[0].marco.maxY <= 595)
            #expect(EdicionCampos.repetir(campo, [campo] + mas, paginas: medidas).isEmpty)
            try await CreadorFormularios.guardar(origen, campos: [campo] + mas, en: destino)
            try await entero(destino)
            let o = try await objetos(destino)
            let campos = (o.lista(o.diccionario(o.catalogo?["/AcroForm"])?["/Fields"]) ?? []).compactMap { o.diccionario($0) }
            #expect(campos.count == 1 && o.lista(campos[0]["/Kids"])?.count == 3)
            let leido = try await CreadorFormularios.leer(destino).propios
            #expect(leido.count == 3 && Set(leido.map(\.grupo)).count == 1)

            // Lo escrito en la primera sale en las tres, editable y aplanado.
            for aplanar in [false, true] {
                var valores = try Formularios.leer(destino).campos
                try #require(valores.count == 3)
                for i in valores.indices { valores[i].valor = "Año 2026" }
                let relleno = c.appendingPathComponent("relleno-\(aplanar).pdf")
                try await Formularios.guardar(destino, campos: valores, aplanar: aplanar, en: relleno)
                try await entero(relleno)
                if aplanar {
                    let d = try #require(PDFDocument(url: relleno))
                    #expect([0, 1, 2].allSatisfy { d.page(at: $0)?.string?.contains("Año 2026") == true })
                } else {
                    #expect(try Formularios.leer(relleno).campos.map(\.valor) == Array(repeating: "Año 2026", count: 3))
                    let corregible = try await CreadorFormularios.leer(relleno).propios
                    #expect(corregible.count == 3 && Set(corregible.map(\.grupo)).count == 1)
                }
            }
        }
    }

    @Test("XFA, protegidos, dañados y certificados: se explica y no se guarda nada")
    func rechazados() async throws {
        try await conCarpeta { c in
            let destino = c.appendingPathComponent("no.pdf"), origen = try await crear("impreso.pdf", en: c)
            let xfa = try await crear("xfa.pdf", en: c, catalogo: "/AcroForm<</Fields[]/XFA(<xdp/>)>>")
            await #expect(throws: ErrorCrearFormulario.xfa) { _ = try await CreadorFormularios.leer(xfa) }
            await #expect(throws: ErrorCrearFormulario.xfa) { try await CreadorFormularios.guardar(xfa, campos: muestra(), en: destino) }
            let certificado = try await crear("certificado.pdf", en: c, catalogo: "/Perms<</DocMDP 11 0 R>>", mas: ["<</Type/Sig>>"])
            await #expect(throws: ErrorCrearFormulario.certificado) { try await CreadorFormularios.guardar(certificado, campos: muestra(), en: destino) }
            let protegido = c.appendingPathComponent("protegido.pdf"), motor = try #require(MotorQpdf.localizar())
            _ = try await motor.ejecutar(argumentos: ["--encrypt", "", "clave", "256", "--modify=none", "--", origen.path, protegido.path])
            await #expect(throws: ErrorCrearFormulario.protegido("protegido.pdf")) { try await CreadorFormularios.guardar(protegido, campos: muestra(), en: destino) }
            let roto = c.appendingPathComponent("roto.pdf")
            let texto = String(decoding: try Data(contentsOf: origen), as: UTF8.self).replacing(/startxref\n\d+/, with: "startxref\n77")
            try Data(texto.utf8).write(to: roto)
            await #expect(throws: ErrorCrearFormulario.danado("roto.pdf")) { try await CreadorFormularios.guardar(roto, campos: muestra(), en: destino) }
            await #expect(throws: ErrorCrearFormulario.paginaFueraDeRango(4, total: 1)) { try await CreadorFormularios.guardar(origen, campos: muestra(pagina: 3), en: destino) }
            await #expect(throws: (any Error).self) { try await CreadorFormularios.guardar(origen, campos: muestra(), en: origen) }
            #expect(!FileManager.default.fileExists(atPath: destino.path))
        }
    }

    @Test("La app rellena también en páginas giradas y recortadas", arguments: [0, 90, 180, 270], [nil, "100 100 560 760"])
    func rellenarGiradas(giro: Int, corte: String?) async throws {
        try await conCarpeta { c in
            func formulario(_ nombre: String, _ hoja: Hoja, sinGiro: Bool = false) async throws -> URL {
                let origen = try await crear("impreso-\(nombre)", en: c, hojas: [hoja]), url = c.appendingPathComponent(nombre)
                try await CreadorFormularios.guardar(origen, campos: muestra(y: 60), en: url)
                // Como los de otros programas, que no dicen el giro del campo.
                if sinGiro {
                    let texto = try String(data: Data(contentsOf: url), encoding: .isoLatin1)!.replacing(/\/R \d+/) { String(repeating: " ", count: $0.output.count) }
                    try texto.data(using: .isoLatin1)!.write(to: url)
                }
                return url
            }
            let derecho = try await formulario("derecho.pdf", Hoja(contenido: ""))
            let girado = try await formulario("girado.pdf", Hoja(giro: giro, corte: corte, contenido: ""))
            let sinGiro = try await formulario("singiro.pdf", Hoja(giro: giro, corte: corte, contenido: ""), sinGiro: true)
            let marcos = try Formularios.leer(girado).campos.map(\.marco)
            for aplanar in [false, true] {
                // Lo que se ve tiene que ser igual que en una página sin girar.
                let modelo = c.appendingPathComponent("modelo-\(aplanar).pdf"), relleno = c.appendingPathComponent("relleno-\(aplanar).pdf")
                try await rellenar(derecho, aplanar: aplanar, en: modelo)
                let esperado = try await tinta(modelo)
                try #require(esperado.filter { $0 }.count > 1500)
                func comprobar(_ url: URL, _ que: String) async throws {
                    try await entero(url)
                    let visto = try await tinta(url)
                    try #require(visto.count == esperado.count)
                    let distintos = zip(visto, esperado).filter { $0 != $1 }.count
                    #expect(Double(distintos) < 0.05 * Double(esperado.filter { $0 }.count), "\(que), aplanar \(aplanar): \(distintos) puntos distintos")
                }
                try await rellenar(girado, aplanar: aplanar, en: relleno)
                try await comprobar(relleno, "recién rellenado")
                let otro = c.appendingPathComponent("otro-\(aplanar).pdf")
                try await rellenar(sinGiro, aplanar: aplanar, en: otro)
                try await comprobar(otro, "sin /R")
                if aplanar {
                    let hoja = try #require(PDFDocument(url: relleno)?.page(at: 0)), texto = hoja.string ?? ""
                    #expect(hoja.annotations.isEmpty)
                    #expect(texto.contains("Muñoz Álvarez") && texto.contains("Segunda, con ñ") && texto.contains("Cáceres"), "\(texto)")
                } else {
                    let campos = try Formularios.leer(relleno).campos
                    #expect(campos.count == marcos.count && zip(campos.map(\.marco), marcos).allSatisfy { a, b in
                        abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) < 0.1
                    })
                    // Y se puede volver a rellenar.
                    let segunda = c.appendingPathComponent("segunda.pdf"), plana = c.appendingPathComponent("plana.pdf")
                    try await rellenar(relleno, aplanar: false, en: segunda)
                    try await comprobar(segunda, "rellenado dos veces")
                    try await rellenar(relleno, aplanar: true, en: plana)
                    try await comprobar(plana, "aplanado después")
                }
            }
            let nombres = try FileManager.default.contentsOfDirectory(atPath: c.path)
            #expect(!nombres.contains { $0.hasPrefix(".") }, "Quedan temporales: \(nombres)")
        }
    }

    /// Qué puntos se ven oscuros en la zona de los campos, dibujada con Ghostscript.
    private func tinta(_ url: URL) async throws -> [Bool] {
        let imagen = url.deletingPathExtension().appendingPathExtension("png"), escala = 3
        _ = try await #require(MotorGhostscript.localizar()).ejecutar([
            "-q", "-dBATCH", "-dNOPAUSE", "-dSAFER", "-dUseCropBox", "-sDEVICE=pnggray", "-dTextAlphaBits=4", "-dGraphicsAlphaBits=4",
            "-r\(72 * escala)", "-sOutputFile=\(imagen.path)", url.path,
        ])
        let mapa = try #require(NSBitmapImageRep(data: Data(contentsOf: imagen)))
        // Los campos de `muestra(y: 60)`, con un poco de margen.
        let puntos = try #require(mapa.bitmapData)
        try #require(mapa.bitsPerPixel == 8 && mapa.pixelsHigh >= 270 * escala && mapa.pixelsWide >= 250 * escala)
        return (50 * escala..<270 * escala).flatMap { y in
            (30 * escala..<250 * escala).map { x in puntos[y * mapa.bytesPerRow + x] < 128 }
        }
    }

    @Test("En páginas giradas también valen los campos de otros programas", arguments: [90, 180, 270], Forma.todas.filter(\.campos))
    fileprivate func ajenoGirado(giro: Int, forma: Forma) async throws {
        try await conCarpeta { c in
            // «Nombre» trae valor, pero ni dibujo ni aspecto (`/MK`).
            let origen = try await crear("ajeno.pdf", en: c, hojas: [Hoja(giro: giro)], forma: forma)
            var campos = try Formularios.leer(origen).campos
            try #require(campos.count == 1 && campos[0].valor == "Valor")
            campos[0].valor = "Muñoz"
            let editable = c.appendingPathComponent("editable.pdf"), plano = c.appendingPathComponent("plano.pdf")
            try await Formularios.guardar(origen, campos: campos, aplanar: false, en: editable)
            try await Formularios.guardar(origen, campos: campos, aplanar: true, en: plano)
            try await entero(editable)
            try await entero(plano)
            let o = try await objetos(editable)
            let campo = try #require(o.diccionario(o.lista(o.diccionario(o.catalogo?["/AcroForm"])?["/Fields"])?.first))
            #expect(o.texto(campo["/V"]) == "Muñoz")
            #expect((o.lista(campo["/Rect"]) ?? []).compactMap { ($0 as? NSNumber)?.doubleValue } == [60, 600, 200, 620])
            // En 90 y 270 queda alto y estrecho: derecho se cortaría, y sigue a las etiquetas.
            #expect(o.diccionario(campo["/MK"])?["/R"] as? Int == (giro == 180 ? 180 : nil))
            let hoja = try #require(PDFDocument(url: plano)?.page(at: 0))
            #expect(hoja.annotations.isEmpty && hoja.string?.contains("Muñoz") == true)
        }
    }

    @Test("Un campo alto y estrecho que sí dice su giro se endereza")
    func estrechoConGiro() async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c, hojas: [Hoja(giro: 90)]), formulario = c.appendingPathComponent("f.pdf")
            let campo = CampoNuevo(clase: .parrafo, pagina: 0, marco: CGRect(x: 100, y: 100, width: 60, height: 150), nombre: "Notas")
            try await CreadorFormularios.guardar(origen, campos: [campo], en: formulario)
            var campos = try Formularios.leer(formulario).campos
            campos[0].valor = "Uno"
            let documento = try #require(PDFDocument(url: formulario))
            #expect(Formularios.hayTextosGirados(campos, en: documento))
        }
    }

    @Test("Sin qpdf no guarda textos tumbados: lo explica")
    func giradasSinQpdf() async throws {
        try await conCarpeta { c in
            let origen = try await crear("impreso.pdf", en: c, hojas: [Hoja(giro: 90)]), formulario = c.appendingPathComponent("f.pdf")
            let destino = c.appendingPathComponent("no.pdf")
            try await CreadorFormularios.guardar(origen, campos: muestra(y: 60), en: formulario)
            var campos = try Formularios.leer(formulario).campos
            // Vacío no hay nada que enderezar.
            try await Formularios.guardar(formulario, campos: campos, aplanar: false, en: c.appendingPathComponent("vacio.pdf"), qpdf: nil)
            let i = try #require(campos.firstIndex { $0.nombre == "Apellidos" })
            campos[i].valor = "Muñoz"
            for aplanar in [false, true] {
                await #expect(throws: ErrorFormulario.giradasSinQpdf) {
                    try await Formularios.guardar(formulario, campos: campos, aplanar: aplanar, en: destino, qpdf: nil)
                }
            }
            #expect(!FileManager.default.fileExists(atPath: destino.path))
        }
    }

    // MARK: Edición en la pantalla

    @Test("Alinear, igualar y repartir")
    func alinear() {
        let marcos = [CGRect(x: 10, y: 10, width: 100, height: 20), CGRect(x: 30, y: 50, width: 60, height: 30), CGRect(x: 20, y: 140, width: 80, height: 20)]
        let campos = marcos.map { CampoNuevo(clase: .texto, pagina: 0, marco: $0) } + [CampoNuevo(clase: .casilla, pagina: 0, marco: CGRect(x: 300, y: 300, width: 12, height: 12))]
        let tres = Set(campos.prefix(3).map(\.id))
        func hacer(_ a: EdicionCampos.Alineacion, _ ids: Set<UUID>? = nil) -> [CGRect] { EdicionCampos.alinear(campos, ids ?? tres, a).map(\.marco) }
        #expect(hacer(.izquierda).map(\.minX) == [10, 10, 10, 300])
        #expect(hacer(.derecha).map(\.maxX) == [110, 110, 110, 312])
        #expect(hacer(.arriba).map(\.minY) == [10, 10, 10, 300])
        #expect(hacer(.abajo).map(\.maxY) == [160, 160, 160, 312])
        #expect(hacer(.mismoTamano, Set(campos.map(\.id))).map(\.size) == [marcos[0].size, marcos[0].size, marcos[0].size, CGSize(width: 12, height: 12)])
        // Quedan 80 puntos libres: 40 entre cada dos.
        #expect(hacer(.repartirVertical).map(\.minY) == [10, 70, 140, 300])
        #expect(hacer(.repartirVertical, Set(campos.prefix(2).map(\.id))) == campos.map(\.marco))
    }

    @Test("Duplicar un campo da otro; una opción suelta sigue en su grupo")
    func duplicar() {
        let campos = muestra(), hoja = CGSize(width: 595, height: 842)
        let texto = EdicionCampos.duplicar(campos, [campos[0].id], en: hoja)
        #expect(texto.map(\.nombre) == ["Apellidos 2"] && texto[0].grupo != campos[0].grupo)
        #expect(EdicionCampos.duplicar(campos + texto, [texto[0].id], en: hoja).map(\.nombre) == ["Apellidos 3"])
        let suelta = EdicionCampos.duplicar(campos, [campos[4].id], en: hoja)
        #expect(suelta.map(\.opcion) == ["Mañana 2"] && suelta[0].grupo == campos[4].grupo)
        let grupo = EdicionCampos.duplicar(campos, Set(campos.suffix(3).map(\.id)), en: hoja)
        #expect(Set(grupo.map(\.grupo)).count == 1 && grupo[0].grupo != campos[4].grupo)
        #expect(grupo.map(\.opcion) == campos.suffix(3).map(\.opcion) && grupo.allSatisfy { $0.nombre == "Turno 2" })
    }

    @Test("Mover varios a la vez no deja salir a ninguno")
    func mover() {
        let a = UUID(), b = UUID()
        let r = EdicionCampos.mover([a: CGRect(x: 5, y: 5, width: 10, height: 10), b: CGRect(x: 50, y: 50, width: 40, height: 10)], CGSize(width: 30, height: -30), en: CGSize(width: 100, height: 100))
        #expect(r[a]?.origin == CGPoint(x: 15, y: 0) && r[b]?.origin == CGPoint(x: 60, y: 45))
    }

    @Test("Avisa de listas vacías, grupos de una opción y campos ya rellenados")
    func avisos() {
        var campos = muestra()
        #expect(EdicionCampos.avisos(campos).isEmpty)
        campos[3].elementos = []
        campos.removeLast(2)
        campos[0].escrito = true
        #expect(EdicionCampos.avisos(campos).count == 3)
        #expect(EdicionCampos.avisos(campos, giradas: [0]).count == 4)
        #expect(EdicionCampos.avisos(muestra(), giradas: [1]).isEmpty)
    }
}
