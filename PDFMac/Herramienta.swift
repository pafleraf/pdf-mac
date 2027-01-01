import Foundation

/// Categorías de la barra lateral. «Todos» no es una de
/// ellas: muestra todas las herramientas. Cada herramienta tiene que estar
/// en una categoría.
enum Categoria: String, CaseIterable, Identifiable, Sendable {
    case ordenar, optimizar, convertir, seguridad, editar, revisar

    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .ordenar: "Ordenar PDF"
        case .optimizar: "Optimizar PDF"
        case .convertir: "Convertir PDF"
        case .seguridad: "Seguridad PDF"
        case .editar: "Editar PDF"
        case .revisar: "Revisar PDF"
        }
    }

    /// Nombre de un símbolo de SF Symbols.
    var simbolo: String {
        switch self {
        case .ordenar: "square.grid.2x2"
        case .optimizar: "gauge.with.dots.needle.67percent"
        case .convertir: "arrow.triangle.2.circlepath"
        case .seguridad: "lock.shield"
        case .editar: "pencil"
        case .revisar: "doc.text.magnifyingglass"
        }
    }
}

/// Herramientas previstas, en el orden en que aparecen en la ventana principal.
/// `fase` indica en qué fase del plan se implementa cada una.
enum Herramienta: String, CaseIterable, Identifiable, Sendable {
    case comprimir
    case reparar
    case mejorarEscaneos
    case unir
    case dividir
    case rotar
    case organizar
    case insertar
    case hojas
    case pdfAImagen
    case extraerImagenes
    case imagenAPDF
    case officeAPDF
    case htmlAPDF
    case pdfAMarkdown
    case tablas
    case pdfAWord
    case traducir
    case ocr
    case lotes
    case marcaDeAgua
    case numerar
    case recortar
    case tamano
    case marcadores
    case rellenar
    case crearFormulario
    case editarTexto
    case anadirTexto
    case proteger
    case firmar
    case certificado
    case censurar
    case limpiar
    case pdfA
    case comparar
    case anotar

    var id: String { rawValue }

    var nombre: String {
        switch self {
        case .comprimir: "Comprimir PDF"
        case .reparar: "Reparar PDF"
        case .mejorarEscaneos: "Mejorar escaneos"
        case .unir: "Unir PDF"
        case .dividir: "Dividir PDF"
        case .rotar: "Rotar páginas"
        case .organizar: "Organizar páginas"
        case .insertar: "Insertar páginas"
        case .hojas: "Varias páginas por hoja"
        case .pdfAImagen: "PDF a imagen"
        case .extraerImagenes: "Extraer imágenes"
        case .imagenAPDF: "Imagen a PDF"
        case .officeAPDF: "Office a PDF"
        case .htmlAPDF: "HTML a PDF"
        case .pdfAMarkdown: "PDF a Markdown"
        case .tablas: "Extraer tablas"
        case .pdfAWord: "PDF a Word"
        case .traducir: "Traducir PDF"
        case .ocr: "Reconocer texto (OCR)"
        case .lotes: "Procesar varios PDF"
        case .marcaDeAgua: "Marca de agua"
        case .numerar: "Numerar páginas"
        case .recortar: "Recortar PDF"
        case .tamano: "Cambiar tamaño de página"
        case .marcadores: "Editar marcadores"
        case .rellenar: "Rellenar formularios"
        case .crearFormulario: "Crear formularios"
        case .editarTexto: "Editar texto"
        case .anadirTexto: "Añadir texto"
        case .proteger: "Proteger con contraseña"
        case .firmar: "Firmar"
        case .certificado: "Firmar con certificado"
        case .censurar: "Censurar PDF"
        case .limpiar: "Limpiar datos ocultos"
        case .pdfA: "Convertir a PDF/A"
        case .comparar: "Comparar PDF"
        case .anotar: "Subrayar y comentar"
        }
    }

    var descripcion: String {
        switch self {
        case .comprimir: "Reduce el tamaño según se vaya a ver en pantalla o a imprimir."
        case .reparar: "Recupera lo que se pueda de un PDF dañado o que no se abre."
        case .mejorarEscaneos: "Endereza las páginas torcidas, quita el borde negro y blanquea el papel."
        case .unir: "Junta varios PDF en uno, en el orden que elijas."
        case .dividir: "Separa páginas o rangos en archivos distintos."
        case .rotar: "Gira una página o el documento entero."
        case .organizar: "Reordena y borra páginas."
        case .insertar: "Mete páginas en blanco o de otro PDF, o intercala anversos y reversos."
        case .hojas: "Junta 2, 4 o más páginas en cada hoja, o monta un folleto para doblar."
        case .pdfAImagen: "Exporta cada página como JPG o PNG."
        case .extraerImagenes: "Saca las fotos y gráficos que lleva el PDF, con su calidad original."
        case .imagenAPDF: "Convierte fotos o escaneos en un PDF."
        case .officeAPDF: "Convierte documentos de Word, Excel y PowerPoint en PDF."
        case .htmlAPDF: "Guarda una página web o un archivo HTML como PDF."
        case .pdfAMarkdown: "Texto limpio en .md con títulos, tablas, listas y enlaces."
        case .tablas: "Pasa las tablas del PDF a Excel o CSV, también las escaneadas."
        case .pdfAWord: "Un .docx para editar, con títulos, listas, tablas e imágenes."
        case .traducir: "Pasa el texto a otro idioma en el propio Mac, cada cosa en su sitio."
        case .ocr: "Hace buscable y copiable el texto de un escaneo."
        case .lotes: "Comprime, reconoce texto, limpia o pasa a PDF/A carpetas enteras."
        case .marcaDeAgua: "Pone un texto como «CONFIDENCIAL» en todas las páginas."
        case .numerar: "Añade el número de página donde elijas."
        case .recortar: "Quita márgenes o deja solo la zona que elijas."
        case .tamano: "Lleva todas las páginas a A4, Carta u otro papel sin deformarlas."
        case .marcadores: "Crea o cambia el índice que sale en la barra lateral."
        case .rellenar: "Escribe en los campos de un impreso PDF y guarda una copia."
        case .crearFormulario: "Pone campos, casillas y listas en un PDF para que otros lo rellenen."
        case .editarTexto: "Corrige o borra el texto que ya trae el PDF, sin tocar lo demás."
        case .anadirTexto: "Escribe, marca casillas o pon imágenes y flechas en cualquier sitio."
        case .proteger: "Pide contraseña para abrir el PDF, o se la quita."
        case .firmar: "Dibuja tu firma y colócala en una página."
        case .certificado: "Firma digital con tu certificado, y comprueba las que ya trae un PDF."
        case .censurar: "Tapa nombres, DNI y otros datos sin que quede nada debajo."
        case .limpiar: "Quita autor, fechas, comentarios, adjuntos y otros datos que no se ven."
        case .pdfA: "Formato de archivo para guardar a largo plazo."
        case .comparar: "Marca las diferencias de texto entre dos versiones."
        case .anotar: "Resalta, subraya o tacha texto y pon notas que se pueden cambiar después."
        }
    }

    /// Nombre de un símbolo de SF Symbols.
    var simbolo: String {
        switch self {
        case .comprimir: "arrow.down.right.and.arrow.up.left"
        case .reparar: "bandage"
        case .mejorarEscaneos: "wand.and.rays"
        case .unir: "doc.on.doc"
        case .dividir: "scissors"
        case .rotar: "rotate.right"
        case .organizar: "square.grid.3x3"
        case .insertar: "rectangle.stack.badge.plus"
        case .hojas: "rectangle.grid.2x2"
        case .pdfAImagen: "photo"
        case .extraerImagenes: "photo.stack"
        case .imagenAPDF: "photo.on.rectangle"
        case .officeAPDF: "doc.text"
        case .htmlAPDF: "globe"
        case .pdfAMarkdown: "number.square"
        case .tablas: "tablecells"
        case .pdfAWord: "doc.richtext"
        case .traducir: "translate"
        case .ocr: "text.viewfinder"
        case .lotes: "square.stack.3d.up"
        case .marcaDeAgua: "drop.halffull"
        case .numerar: "number"
        case .recortar: "crop"
        case .tamano: "arrow.up.left.and.arrow.down.right"
        case .marcadores: "list.bullet.indent"
        case .rellenar: "pencil.and.list.clipboard"
        case .crearFormulario: "square.and.pencil"
        case .editarTexto: "character.cursor.ibeam"
        case .anadirTexto: "character.textbox"
        case .proteger: "lock"
        case .firmar: "signature"
        case .certificado: "checkmark.seal"
        case .censurar: "text.redaction"
        case .limpiar: "eye.slash"
        case .pdfA: "archivebox"
        case .comparar: "rectangle.split.2x1"
        case .anotar: "highlighter"
        }
    }

    /// Exactamente una: no hay herramientas solo en «Todos».
    var categoria: Categoria {
        switch self {
        case .unir, .dividir, .rotar, .organizar, .insertar, .hojas: .ordenar
        case .comprimir, .reparar, .mejorarEscaneos, .ocr, .lotes: .optimizar
        case .pdfAImagen, .extraerImagenes, .imagenAPDF, .officeAPDF, .htmlAPDF, .pdfAMarkdown, .tablas, .pdfAWord, .traducir, .pdfA: .convertir
        case .proteger, .firmar, .certificado, .censurar, .limpiar: .seguridad
        case .marcaDeAgua, .numerar, .recortar, .tamano, .marcadores, .rellenar, .crearFormulario, .editarTexto, .anadirTexto: .editar
        case .comparar, .anotar: .revisar
        }
    }

    /// Las de una categoría, o todas si es `nil` («Todos»), en el orden de siempre.
    static func lista(_ categoria: Categoria?) -> [Herramienta] {
        guard let categoria else { return allCases }
        return allCases.filter { $0.categoria == categoria }
    }

    /// Las que tienen todas las palabras escritas en el nombre, la descripción o
    /// la categoría, sin mirar mayúsculas ni tildes. Primero, las del nombre.
    static func buscar(_ texto: String) -> [Herramienta] {
        func llano(_ t: String) -> String {
            t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
        }
        // Sin la «s» final, para que «números» encuentre «número».
        let palabras = llano(texto).split(whereSeparator: \.isWhitespace)
            .map { $0.count > 3 && $0.hasSuffix("s") ? $0.dropLast() : $0 }
        guard !palabras.isEmpty else { return allCases }
        func contiene(_ t: String) -> Bool { palabras.allSatisfy(llano(t).contains) }
        let porNombre = allCases.filter { contiene($0.nombre) }
        let resto = allCases.filter {
            !porNombre.contains($0) && contiene([$0.nombre, $0.descripcion, $0.categoria.nombre].joined(separator: " "))
        }
        return porNombre + resto
    }

    var fase: Int {
        switch self {
        case .unir, .dividir, .rotar, .organizar: 1
        case .comprimir: 2
        case .pdfAImagen, .imagenAPDF, .officeAPDF, .ocr, .pdfAMarkdown: 3
        case .marcaDeAgua, .numerar, .recortar, .comparar, .proteger, .firmar, .censurar, .reparar, .htmlAPDF, .pdfA, .extraerImagenes, .rellenar, .anadirTexto, .limpiar, .hojas, .tamano, .marcadores, .tablas, .pdfAWord, .lotes, .anotar, .certificado, .crearFormulario, .traducir, .editarTexto, .mejorarEscaneos, .insertar: 4
        }
    }

    /// Todas están hechas. Se deja por si llega alguna que aún no lo esté.
    var disponible: Bool { true }
}
