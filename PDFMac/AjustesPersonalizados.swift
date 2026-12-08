import Foundation

/// Perfil «Personalizado»: resolución, calidad de imagen y color a elección.
///
/// A diferencia de los perfiles fijos, aquí los controles tienen que notarse
/// siempre, así que:
/// - el umbral de remuestreo es 1,0 (Ghostscript, por defecto, no toca una
///   imagen si no supera 1,5 veces la resolución pedida);
/// - con calidad JPEG se recomprimen también los JPEG que no se remuestrean
///   (por defecto los copia tal cual y la calidad elegida no hace nada).
struct AjustesPersonalizados: Codable, Equatable, Sendable, AjustesGhostscript {
    enum Calidad: String, Codable, CaseIterable, Identifiable, Sendable {
        case sinPerdida, maxima, alta, media, baja
        var id: Self { self }

        var nombre: String {
            switch self {
            case .sinPerdida: "Sin pérdida"
            case .maxima: "Máxima"
            case .alta: "Alta"
            case .media: "Media"
            case .baja: "Baja"
            }
        }

        /// QFactor de JPEG (más alto, más compresión) y submuestreo del color.
        var jpeg: (qfactor: String, muestreo: String)? {
            switch self {
            case .sinPerdida: nil
            case .maxima: ("0.15", "[1 1 1 1]")  // la de /prepress
            case .alta: ("0.4", "[1 1 1 1]")     // la de /printer
            case .media: ("0.76", "[2 1 1 2]")   // la de /ebook
            case .baja: ("1.3", "[2 1 1 2]")
            }
        }
    }

    enum Color: String, Codable, CaseIterable, Identifiable, Sendable {
        case sinCambiar, rgb, grises
        var id: Self { self }

        var nombre: String {
            switch self {
            case .sinCambiar: "Sin cambiar"
            case .rgb: "RGB (pantalla)"
            case .grises: "Escala de grises"
            }
        }
    }

    static let resoluciones = [72, 96, 120, 150, 200, 300, 400, 600]
    static let porDefecto = AjustesPersonalizados()

    var reducirResolucion = true
    /// Píxeles por pulgada. Siempre uno de `resoluciones`.
    var resolucion = 150 {
        didSet { resolucion = Self.ajustar(resolucion) }
    }
    var calidad = Calidad.alta
    var color = Color.sinCambiar

    private enum CodingKeys: String, CodingKey {
        case reducirResolucion, resolucion, calidad, color
    }

    init() {}

    /// Escrito a mano: al ser también `RawRepresentable` de texto, la versión
    /// automática usaría `rawValue`, que a su vez codifica: bucle infinito.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(reducirResolucion, forKey: .reducirResolucion)
        try c.encode(resolucion, forKey: .resolucion)
        try c.encode(calidad, forKey: .calidad)
        try c.encode(color, forKey: .color)
    }

    init(from decoder: Decoder) throws {
        // Se decodifica a mano para que un valor raro guardado en las
        // preferencias nunca llegue a Ghostscript: lo desconocido vuelve al valor por defecto.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reducirResolucion = (try? c.decode(Bool.self, forKey: .reducirResolucion)) ?? true
        resolucion = Self.ajustar((try? c.decode(Int.self, forKey: .resolucion)) ?? 150)
        calidad = (try? c.decode(Calidad.self, forKey: .calidad)) ?? .alta
        color = (try? c.decode(Color.self, forKey: .color)) ?? .sinCambiar
    }

    /// La resolución permitida más cercana.
    static func ajustar(_ valor: Int) -> Int {
        resoluciones.min { abs($0 - valor) < abs($1 - valor) } ?? 150
    }

    var argumentos: [String] {
        var a: [String] = []
        if reducirResolucion {
            let mono = max(300, resolucion * 2)
            a += [
                "-dDownsampleColorImages=true", "-dDownsampleGrayImages=true", "-dDownsampleMonoImages=true",
                "-dColorImageDownsampleType=/Bicubic", "-dGrayImageDownsampleType=/Bicubic",
                "-dMonoImageDownsampleType=/Subsample",
                "-dColorImageResolution=\(resolucion)", "-dGrayImageResolution=\(resolucion)",
                "-dMonoImageResolution=\(mono)",
                "-dColorImageDownsampleThreshold=1.0", "-dGrayImageDownsampleThreshold=1.0",
                "-dMonoImageDownsampleThreshold=1.0",
            ]
        } else {
            a += ["-dDownsampleColorImages=false", "-dDownsampleGrayImages=false", "-dDownsampleMonoImages=false"]
        }
        if calidad.jpeg == nil {
            a += [
                "-dAutoFilterColorImages=false", "-dAutoFilterGrayImages=false",
                "-dColorImageFilter=/FlateEncode", "-dGrayImageFilter=/FlateEncode",
                "-dPassThroughJPEGImages=true",
            ]
        } else {
            a += [
                "-dAutoFilterColorImages=false", "-dAutoFilterGrayImages=false",
                "-dColorImageFilter=/DCTEncode", "-dGrayImageFilter=/DCTEncode",
                "-dPassThroughJPEGImages=false",
            ]
        }
        switch color {
        case .sinCambiar: a.append("-dColorConversionStrategy=/LeaveColorUnchanged")
        case .rgb: a.append("-dColorConversionStrategy=/sRGB")
        case .grises: a += ["-dColorConversionStrategy=/Gray", "-dProcessColorModel=/DeviceGray"]
        }
        return a
    }

    var parametrosDistiller: String {
        guard let (q, m) = calidad.jpeg else { return "<< /NeverEmbed [ ] >> setdistillerparams" }
        let d = "<< /QFactor \(q) /Blend 1 /ColorTransform 1 /HSamples \(m) /VSamples \(m) >>"
        return "<< /NeverEmbed [ ] /ColorACSImageDict \(d) /GrayACSImageDict \(d) >> setdistillerparams"
    }

    /// Resumen en una línea, para la interfaz.
    var resumen: String {
        let res = reducirResolucion ? "imágenes a \(resolucion) ppp" : "sin cambiar la resolución"
        return "\(res), calidad \(calidad.nombre.lowercased()), color \(color.nombre.lowercased())."
    }
}

/// Para guardarlo en `@AppStorage` como texto JSON.
extension AjustesPersonalizados: RawRepresentable {
    init?(rawValue: String) {
        guard let datos = rawValue.data(using: .utf8),
              let valor = try? JSONDecoder().decode(Self.self, from: datos) else { return nil }
        self = valor
    }

    var rawValue: String {
        let codificador = JSONEncoder()
        // Sin orden fijo, el mismo valor puede dar textos distintos.
        codificador.outputFormatting = .sortedKeys
        return (try? codificador.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Por campos. Sin esto, Swift elige la igualdad de `RawRepresentable`,
    /// que compara el texto JSON.
    static func == (a: Self, b: Self) -> Bool {
        a.reducirResolucion == b.reducirResolucion && a.resolucion == b.resolucion
            && a.calidad == b.calidad && a.color == b.color
    }
}
