import CoreGraphics
import Foundation

/// Un trozo de texto con el mismo estilo. «\n» es un salto de línea.
struct TrozoWord: Equatable, Sendable {
    var texto: String
    var negrita = false
    var cursiva = false
    var enlace: String?
    /// En puntos, solo si no es la del estilo del párrafo.
    var tamano: CGFloat?
}

struct ParrafoWord: Equatable, Sendable {
    enum Estilo: Equatable, Sendable {
        case normal
        case titulo(Int)
        /// Número de la lista en `DocumentoWord.listas`.
        case lista(Int)
        /// Elemento con la marca escrita como texto («1.2»), con sangría.
        case marcado
    }

    enum Alineacion: String, Sendable { case izquierda = "left", centro = "center", derecha = "right" }

    var estilo = Estilo.normal
    var trozos: [TrozoWord]
    var alineacion = Alineacion.izquierda
    var texto: String { trozos.map(\.texto).joined() }
}

struct CeldaWord: Equatable, Sendable {
    enum Vertical: Equatable, Sendable { case no, empieza, sigue }

    var trozos: [TrozoWord] = []
    /// Columnas que ocupa.
    var columnas = 1
    var vertical = Vertical.no
    var alineacion = ParrafoWord.Alineacion.izquierda
    var texto: String { trozos.map(\.texto).joined() }
}

struct TablaWord: Equatable, Sendable {
    var filas: [[CeldaWord]]
    /// En puntos, uno por columna.
    var anchos: [CGFloat]
    /// La primera fila son los títulos: se repite si la tabla pasa de hoja.
    var cabecera = false
}

struct ListaWord: Equatable, Sendable {
    /// «bullet», «decimal», «lowerLetter» o «upperLetter».
    var formato: String
    /// «%1.», «(%1)» o la viñeta.
    var texto: String
    var inicio = 1

    static let vinetas = ListaWord(formato: "bullet", texto: "•")
}

enum BloqueWord: Equatable, Sendable {
    case parrafo(ParrafoWord)
    case tabla(TablaWord)
    /// La imagen con el tamaño que tendrá en el documento, y lo que se lee en voz alta.
    case imagen(ImagenWord, tamano: CGSize, alineacion: ParrafoWord.Alineacion, descripcion: String)
    /// Lo que sigue empieza en una hoja nueva.
    case salto
}

/// Páginas seguidas con el mismo papel. Medidas en puntos.
struct SeccionWord: Equatable, Sendable {
    var papel: CGSize
    var arriba: CGFloat = 72, abajo: CGFloat = 72, izquierda: CGFloat = 72, derecha: CGFloat = 72
    var bloques: [BloqueWord] = []
    var hueco: CGSize { CGSize(width: papel.width - izquierda - derecha, height: papel.height - arriba - abajo) }
}

struct DocumentoWord: Equatable, Sendable {
    struct Titulo: Equatable, Sendable {
        var tamano: CGFloat
        var negrita = true
    }

    var titulo: String
    var tamano: CGFloat = 11
    var fuente = "Arial"
    /// Los estilos «Título 1», «Título 2» y «Título 3».
    var titulos = [Titulo(tamano: 18), Titulo(tamano: 14), Titulo(tamano: 12)]
    var listas: [ListaWord] = []
    var secciones: [SeccionWord]
}

/// Escribe y vuelve a leer documentos .docx. Word es más estricto que los demás
/// programas: los elementos van en el orden que marca el formato.
enum ArchivoWord {
    static func escribir(_ d: DocumentoWord, en url: URL) throws {
        try paquete(d).write(to: url, options: .atomic)
        try comprobar(d, en: url)
    }

    // MARK: Escribir

    static func paquete(_ d: DocumentoWord) throws -> Data {
        var estado = Estado(documento: d)
        let cuerpo = d.secciones.enumerated().map { estado.seccion($1, ultima: $0 == d.secciones.count - 1) }.joined()
        guard estado.medios.reduce(0, { $0 + $1.datos.count }) < 2_000_000_000 else { throw ErrorWord.demasiadoGrande }
        let cabecera = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
        let relaciones = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let paquetes = "http://schemas.openxmlformats.org/package/2006"
        func texto(_ nombre: String, _ xml: String) -> (nombre: String, datos: Data) { (nombre, Data((cabecera + xml).utf8)) }

        let documento = #"<w:document xmlns:w="\#(w)" xmlns:r="\#(relaciones)" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>"# + cuerpo + "</w:body></w:document>"
        var enlaces = ["styles", "settings", "numbering"].enumerated().map { n, tipo in
            #"<Relationship Id="rId\#(n + 1)" Type="\#(relaciones)/\#(tipo)" Target="\#(tipo).xml"/>"#
        }
        for (n, m) in estado.medios.enumerated() { enlaces.append(#"<Relationship Id="img\#(n + 1)" Type="\#(relaciones)/image" Target="media/imagen\#(n + 1).\#(m.ext)"/>"#) }
        for (n, e) in estado.enlaces.enumerated() { enlaces.append(#"<Relationship Id="enl\#(n + 1)" Type="\#(relaciones)/hyperlink" Target="\#(LibroExcel.escapado(e))" TargetMode="External"/>"#) }

        let tipo = "application/vnd.openxmlformats-officedocument.wordprocessingml."
        let partes = [("document", "document.main"), ("styles", "styles"), ("settings", "settings"), ("numbering", "numbering")]
            .map { #"<Override PartName="/word/\#($0).xml" ContentType="\#(tipo)\#($1)+xml"/>"# }.joined()
        var archivos = [
            texto("[Content_Types].xml", #"<Types xmlns="\#(paquetes)/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="png" ContentType="image/png"/>\#(partes)<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/></Types>"#),
            texto("_rels/.rels", #"<Relationships xmlns="\#(paquetes)/relationships"><Relationship Id="rId1" Type="\#(relaciones)/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="\#(paquetes)/relationships/metadata/core-properties" Target="docProps/core.xml"/></Relationships>"#),
            texto("docProps/core.xml", #"<cp:coreProperties xmlns:cp="\#(paquetes)/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>\#(escapado(d.titulo))</dc:title></cp:coreProperties>"#),
            texto("word/document.xml", documento),
            texto("word/_rels/document.xml.rels", #"<Relationships xmlns="\#(paquetes)/relationships">\#(enlaces.joined())</Relationships>"#),
            texto("word/styles.xml", estilos(d)),
            texto("word/settings.xml", #"<w:settings xmlns:w="\#(w)"><w:defaultTabStop w:val="708"/><w:characterSpacingControl w:val="doNotCompress"/><w:compat><w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat></w:settings>"#),
            texto("word/numbering.xml", numeracion(d.listas)),
        ]
        for (n, m) in estado.medios.enumerated() { archivos.append(("word/media/imagen\(n + 1).\(m.ext)", m.datos)) }
        return Zip.crear(archivos)
    }

    private static let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

    static func escapado(_ t: String) -> String { LibroExcel.escapado(LibroExcel.permitido(t)) }

    private static func medios(_ puntos: CGFloat) -> Int { max(2, Int((puntos * 2).rounded())) }
    private static func veinteavos(_ puntos: CGFloat) -> Int { max(0, Int((puntos * 20).rounded())) }

    private static func estilos(_ d: DocumentoWord) -> String {
        let normal = medios(d.tamano)
        var s = #"<w:styles xmlns:w="\#(w)"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="\#(d.fuente)" w:eastAsia="\#(d.fuente)" w:hAnsi="\#(d.fuente)" w:cs="\#(d.fuente)"/><w:sz w:val="\#(normal)"/><w:szCs w:val="\#(normal)"/><w:lang w:val="es-ES" w:eastAsia="es-ES" w:bidi="ar-SA"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>"#
        s += #"<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>"#
        for (n, t) in d.titulos.enumerated() {
            let negrita = t.negrita ? "<w:b/><w:bCs/>" : ""
            s += #"<w:style w:type="paragraph" w:styleId="Heading\#(n + 1)"><w:name w:val="heading \#(n + 1)"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="\#(240 - n * 40)" w:after="120"/><w:outlineLvl w:val="\#(n)"/></w:pPr><w:rPr>\#(negrita)<w:sz w:val="\#(medios(t.tamano))"/><w:szCs w:val="\#(medios(t.tamano))"/></w:rPr></w:style>"#
        }
        s += #"<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:uiPriority w:val="34"/><w:qFormat/><w:pPr><w:spacing w:after="60"/><w:ind w:left="720"/></w:pPr></w:style>"#
        s += #"<w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"><w:name w:val="Default Paragraph Font"/><w:uiPriority w:val="1"/><w:semiHidden/></w:style>"#
        s += #"<w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:uiPriority w:val="99"/><w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr></w:style>"#
        s += #"<w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:uiPriority w:val="99"/><w:semiHidden/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>"#
        s += #"<w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/><w:uiPriority w:val="39"/><w:pPr><w:spacing w:before="20" w:after="20" w:line="240" w:lineRule="auto"/></w:pPr><w:tblPr><w:tblBorders>\#(bordes)</w:tblBorders></w:tblPr></w:style>"#
        return s + "</w:styles>"
    }

    /// También van en cada tabla: TextEdit y Vista Rápida no miran las del estilo.
    private static let bordes = ["top", "left", "bottom", "right", "insideH", "insideV"].map { #"<w:\#($0) w:val="single" w:sz="4" w:space="0" w:color="808080"/>"# }.joined()

    /// Cada lista lleva su propia numeración: si no, la segunda seguiría contando.
    private static func numeracion(_ listas: [ListaWord]) -> String {
        var s = #"<w:numbering xmlns:w="\#(w)">"#
        for (n, l) in listas.enumerated() {
            s += #"<w:abstractNum w:abstractNumId="\#(n)"><w:multiLevelType w:val="singleLevel"/><w:lvl w:ilvl="0"><w:start w:val="\#(l.inicio)"/><w:numFmt w:val="\#(l.formato)"/><w:lvlText w:val="\#(escapado(l.texto))"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum>"#
        }
        for n in listas.indices { s += #"<w:num w:numId="\#(n + 1)"><w:abstractNumId w:val="\#(n)"/></w:num>"# }
        return s + "</w:numbering>"
    }

    /// Lo que se va reuniendo mientras se escribe el cuerpo.
    private struct Estado {
        var documento: DocumentoWord
        var medios: [ImagenWord] = []
        var huellas: [Data: Int] = [:]
        var enlaces: [String] = []
        var porEnlace: [String: Int] = [:]
        var dibujos = 0

        mutating func seccion(_ s: SeccionWord, ultima: Bool) -> String {
            var xml = "", saltar = false, trasTabla = false
            for b in s.bloques {
                switch b {
                case .salto:
                    saltar = true
                    continue
                case let .parrafo(p): xml += parrafo(p, saltar: saltar, separar: trasTabla)
                case let .imagen(i, tamano, alineacion, descripcion):
                    xml += "<w:p>" + propiedades(estilo: "", saltar: saltar, alineacion: alineacion) + imagen(i, tamano, descripcion) + "</w:p>"
                case let .tabla(t):
                    // Dos tablas pegadas Word las juntaría en una.
                    if saltar || trasTabla { xml += vacio(saltar: saltar) }
                    xml += tabla(t)
                }
                saltar = false
                if case .tabla = b { trasTabla = true } else { trasTabla = false }
            }
            let apaisado = s.papel.width > s.papel.height ? #" w:orient="landscape""# : ""
            let final = #"<w:sectPr><w:type w:val="nextPage"/><w:pgSz w:w="\#(veinteavos(s.papel.width))" w:h="\#(veinteavos(s.papel.height))"\#(apaisado)/><w:pgMar w:top="\#(veinteavos(s.arriba))" w:right="\#(veinteavos(s.derecha))" w:bottom="\#(veinteavos(s.abajo))" w:left="\#(veinteavos(s.izquierda))" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>"#
            // Detrás de una tabla tiene que haber un párrafo.
            if ultima { return xml + (trasTabla || s.bloques.isEmpty ? vacio(saltar: false) : "") + final }
            return xml + #"<w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="20" w:lineRule="exact"/>"# + final + "</w:pPr></w:p>"
        }

        private func vacio(saltar: Bool) -> String {
            "<w:p><w:pPr>" + (saltar ? "<w:pageBreakBefore/>" : "") + #"<w:spacing w:before="0" w:after="0" w:line="120" w:lineRule="exact"/></w:pPr></w:p>"#
        }

        private func propiedades(estilo: String, saltar: Bool, extra: String = "", alineacion: ParrafoWord.Alineacion, sangria: String = "") -> String {
            // En este orden: estilo, salto, numeración, sangría y alineación.
            let dentro = estilo + (saltar ? "<w:pageBreakBefore/>" : "") + extra + sangria
                + (alineacion == .izquierda ? "" : #"<w:jc w:val="\#(alineacion.rawValue)"/>"#)
            return dentro.isEmpty ? "" : "<w:pPr>\(dentro)</w:pPr>"
        }

        private mutating func parrafo(_ p: ParrafoWord, saltar: Bool, separar: Bool) -> String {
            // El hueco de detrás de una tabla lo pone el párrafo que la sigue.
            var estilo = "", numero = "", sangria = separar ? #"<w:spacing w:before="160"/>"# : ""
            switch p.estilo {
            case .normal: break
            case let .titulo(n):
                estilo = #"<w:pStyle w:val="Heading\#(n)"/>"#
                sangria = ""
            case let .lista(n):
                estilo = #"<w:pStyle w:val="ListParagraph"/>"#
                numero = #"<w:numPr><w:ilvl w:val="0"/><w:numId w:val="\#(n + 1)"/></w:numPr>"#
            case .marcado:
                estilo = #"<w:pStyle w:val="ListParagraph"/>"#
                sangria += #"<w:ind w:left="720" w:hanging="500"/>"#
            }
            return "<w:p>" + propiedades(estilo: estilo, saltar: saltar, extra: numero, alineacion: p.alineacion, sangria: sangria) + trozos(p.trozos) + "</w:p>"
        }

        private mutating func trozos(_ trozos: [TrozoWord]) -> String {
            var xml = "", i = 0
            while i < trozos.count {
                guard let destino = trozos[i].enlace else {
                    xml += trozo(trozos[i])
                    i += 1
                    continue
                }
                var dentro = ""
                while i < trozos.count, trozos[i].enlace == destino {
                    dentro += trozo(trozos[i])
                    i += 1
                }
                let n = porEnlace[destino] ?? {
                    enlaces.append(destino)
                    porEnlace[destino] = enlaces.count
                    return enlaces.count
                }()
                xml += #"<w:hyperlink r:id="enl\#(n)" w:history="1">\#(dentro)</w:hyperlink>"#
            }
            return xml
        }

        private func trozo(_ t: TrozoWord) -> String {
            var estilo = t.enlace == nil ? "" : #"<w:rStyle w:val="Hyperlink"/>"#
            if t.negrita { estilo += "<w:b/><w:bCs/>" }
            if t.cursiva { estilo += "<w:i/><w:iCs/>" }
            if let tamano = t.tamano { estilo += #"<w:sz w:val="\#(ArchivoWord.medios(tamano))"/><w:szCs w:val="\#(ArchivoWord.medios(tamano))"/>"# }
            var dentro = "", acumulado = ""
            func cerrar() {
                if !acumulado.isEmpty { dentro += #"<w:t xml:space="preserve">\#(escapado(acumulado))</w:t>"# }
                acumulado = ""
            }
            for c in t.texto {
                if c == "\n" { cerrar(); dentro += "<w:br/>" } else if c == "\t" { cerrar(); dentro += "<w:tab/>" } else { acumulado.append(c) }
            }
            cerrar()
            return dentro.isEmpty ? "" : "<w:r>" + (estilo.isEmpty ? "" : "<w:rPr>\(estilo)</w:rPr>") + dentro + "</w:r>"
        }

        private mutating func imagen(_ i: ImagenWord, _ tamano: CGSize, _ descripcion: String) -> String {
            let huella = i.huella
            let n = huellas[huella] ?? {
                medios.append(i)
                huellas[huella] = medios.count
                return medios.count
            }()
            dibujos += 1
            let cx = max(1, Int(tamano.width * 12700)), cy = max(1, Int(tamano.height * 12700)), alt = escapado(descripcion)
            return #"<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\#(cx)" cy="\#(cy)"/><wp:docPr id="\#(dibujos)" name="Imagen \#(dibujos)" descr="\#(alt)"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\#(dibujos)" name="imagen\#(n).\#(i.ext)"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="img\#(n)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\#(cx)" cy="\#(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"#
        }

        private mutating func tabla(_ t: TablaWord) -> String {
            let anchos = t.anchos.map(ArchivoWord.veinteavos)
            var xml = #"<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/><w:tblW w:w="\#(anchos.reduce(0, +))" w:type="dxa"/><w:tblBorders>\#(ArchivoWord.bordes)</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblLook w:val="0020"/></w:tblPr><w:tblGrid>"#
            xml += anchos.map { #"<w:gridCol w:w="\#($0)"/>"# }.joined() + "</w:tblGrid>"
            for (f, fila) in t.filas.enumerated() {
                xml += "<w:tr><w:trPr><w:cantSplit/>" + (f == 0 && t.cabecera ? "<w:tblHeader/>" : "") + "</w:trPr>"
                var c = 0
                for celda in fila {
                    let ancho = anchos[c..<min(anchos.count, c + celda.columnas)].reduce(0, +)
                    c += celda.columnas
                    xml += #"<w:tc><w:tcPr><w:tcW w:w="\#(ancho)" w:type="dxa"/>"#
                    if celda.columnas > 1 { xml += #"<w:gridSpan w:val="\#(celda.columnas)"/>"# }
                    switch celda.vertical {
                    case .no: break
                    case .empieza: xml += #"<w:vMerge w:val="restart"/>"#
                    case .sigue: xml += "<w:vMerge/>"
                    }
                    xml += "</w:tcPr><w:p>" + propiedades(estilo: "", saltar: false, alineacion: celda.alineacion) + trozos(celda.trozos) + "</w:p></w:tc>"
                }
                xml += "</w:tr>"
            }
            return xml + "</w:tbl>"
        }
    }

    // MARK: Leer y comprobar

    struct Leido: Equatable {
        /// El texto de cada párrafo, también los de las tablas, sin los vacíos.
        var parrafos: [String] = []
        var titulos = 0
        var enListas = 0
        var tablas = 0
        var filas = 0
        var celdas = 0
        var imagenes = 0
        var enlaces = 0
    }

    static func leer(_ url: URL) throws -> Leido {
        let archivos: [String: Data]
        do { archivos = try Zip.leer(Data(contentsOf: url)) } catch { throw ErrorWord.noCoincide("el archivo") }
        func nodos(_ ruta: String) throws -> [NodoXML] {
            guard let datos = archivos[ruta], let n = NodoXML.leer(datos) else { throw ErrorWord.noCoincide("«\(ruta)»") }
            return n
        }
        for ruta in ["[Content_Types].xml", "_rels/.rels", "word/styles.xml", "word/settings.xml", "word/numbering.xml", "docProps/core.xml"] { _ = try nodos(ruta) }
        var destinos: [String: String] = [:]
        for r in try nodos("word/_rels/document.xml.rels") { if let id = r.atributos["Id"] { destinos[id] = r.atributos["Target"] } }
        var leido = Leido(), texto = ""
        func cerrar() {
            if !texto.isEmpty { leido.parrafos.append(texto) }
            texto = ""
        }
        for n in try nodos("word/document.xml") {
            switch n.nombre {
            case "w:p": cerrar()
            case "w:t": texto += n.texto
            case "w:br": texto += "\n"
            case "w:tab": texto += "\t"
            case "w:pStyle": if n.atributos["w:val"]?.hasPrefix("Heading") == true { leido.titulos += 1 }
            case "w:numPr": leido.enListas += 1
            case "w:tbl": leido.tablas += 1
            case "w:tr": leido.filas += 1
            case "w:tc": leido.celdas += 1
            case "a:blip":
                guard let id = n.atributos["r:embed"], let destino = destinos[id], archivos["word/" + destino]?.isEmpty == false else { throw ErrorWord.noCoincide("una imagen") }
                leido.imagenes += 1
            case "w:hyperlink":
                guard let id = n.atributos["r:id"], destinos[id] != nil else { throw ErrorWord.noCoincide("un enlace") }
                leido.enlaces += 1
            default: break
            }
        }
        cerrar()
        return leido
    }

    static func esperado(_ d: DocumentoWord) -> Leido {
        var e = Leido()
        func trozos(_ t: [TrozoWord]) {
            let texto = LibroExcel.permitido(t.map(\.texto).joined())
            if !texto.isEmpty { e.parrafos.append(texto) }
            for (i, x) in t.enumerated() where x.enlace != nil && (i == 0 || t[i - 1].enlace != x.enlace) { e.enlaces += 1 }
        }
        for b in d.secciones.flatMap(\.bloques) {
            switch b {
            case .salto: break
            case .imagen: e.imagenes += 1
            case let .parrafo(p):
                trozos(p.trozos)
                if case .titulo = p.estilo { e.titulos += 1 }
                if case .lista = p.estilo { e.enListas += 1 }
            case let .tabla(t):
                e.tablas += 1
                e.filas += t.filas.count
                e.celdas += t.filas.reduce(0) { $0 + $1.count }
                t.filas.forEach { $0.forEach { trozos($0.trozos) } }
            }
        }
        return e
    }

    private static func comprobar(_ d: DocumentoWord, en url: URL) throws {
        let leido = try leer(url), esperado = esperado(d)
        guard leido.parrafos == esperado.parrafos else { throw ErrorWord.noCoincide("el texto") }
        guard leido.tablas == esperado.tablas, leido.filas == esperado.filas, leido.celdas == esperado.celdas else { throw ErrorWord.noCoincide("una tabla") }
        guard leido.imagenes == esperado.imagenes else { throw ErrorWord.noCoincide("el número de imágenes") }
        guard leido == esperado else { throw ErrorWord.noCoincide("el formato") }
    }
}
